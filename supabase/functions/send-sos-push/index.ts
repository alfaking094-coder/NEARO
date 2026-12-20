// ==============================================================================
// SUPABASE EDGE FUNCTION: SEND HIGH-PRIORITY FCM SOS PUSH NOTIFICATION
// Target: Other family members when an SOS alert is inserted into `sos_alerts`
// ==============================================================================

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.42.0";

interface SOSRecord {
  id: string;
  user_id: string;
  family_id: string;
  lat: number;
  lng: number;
  active: boolean;
  created_at: string;
}

interface WebhookPayload {
  type: "INSERT" | "UPDATE";
  table: string;
  schema: string;
  record: SOSRecord;
}

// Function to generate Google OAuth2 Access Token for FCM HTTP v1 API
async function getGoogleAccessToken(serviceAccount: any): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const claim = {
    iss: serviceAccount.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    exp: now + 3600,
    iat: now,
  };

  const encodedHeader = btoa(JSON.stringify(header));
  const encodedClaim = btoa(JSON.stringify(claim));
  const unsignedToken = `${encodedHeader}.${encodedClaim}`;

  // Sign with RSA-SHA256
  const pem = serviceAccount.private_key
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s+/g, "");

  const binaryDer = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));

  const key = await crypto.subtle.importKey(
    "pkcs8",
    binaryDer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"]
  );

  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsignedToken)
  );

  const encodedSignature = btoa(String.fromCharCode(...new Uint8Array(signature)))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");

  const jwt = `${unsignedToken}.${encodedSignature}`;

  // Exchange JWT for access token
  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });

  const tokenData = await tokenResponse.json();
  return tokenData.access_token;
}

serve(async (req) => {
  try {
    const payload: WebhookPayload = await req.json();
    const record = payload.record;

    if (!record || !record.active) {
      return new Response(JSON.stringify({ status: "ignored_inactive" }), {
        headers: { "Content-Type": "application/json" },
      });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const serviceAccountJson = Deno.env.get("FIREBASE_SERVICE_ACCOUNT");

    if (!serviceAccountJson) {
      console.warn("FIREBASE_SERVICE_ACCOUNT secret is not configured in Supabase Edge Functions.");
      return new Response(JSON.stringify({ error: "Missing FIREBASE_SERVICE_ACCOUNT" }), {
        status: 500,
        headers: { "Content-Type": "application/json" },
      });
    }

    const serviceAccount = JSON.parse(serviceAccountJson);
    const supabase = createClient(supabaseUrl, supabaseServiceKey);

    // 1. Get sender profile
    const { data: senderProfile } = await supabase
      .from("profiles")
      .select("name, phone_model")
      .eq("id", record.user_id)
      .single();

    const senderName = senderProfile?.name || "A family member";

    // 2. Query other family members
    const { data: otherMembers } = await supabase
      .from("family_members")
      .select("user_id")
      .eq("family_id", record.family_id)
      .neq("user_id", record.user_id);

    if (!otherMembers || otherMembers.length === 0) {
      return new Response(JSON.stringify({ status: "no_peers_in_family" }), {
        headers: { "Content-Type": "application/json" },
      });
    }

    const otherUserIds = otherMembers.map((m) => m.user_id);

    // 3. Query push tokens for other members
    const { data: tokens } = await supabase
      .from("push_tokens")
      .select("token, user_id")
      .in("user_id", otherUserIds);

    if (!tokens || tokens.length === 0) {
      return new Response(JSON.stringify({ status: "no_fcm_tokens_found" }), {
        headers: { "Content-Type": "application/json" },
      });
    }

    // 4. Get Google OAuth2 access token for FCM v1
    const accessToken = await getGoogleAccessToken(serviceAccount);
    const projectId = serviceAccount.project_id;
    const fcmEndpoint = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

    // 5. Send High-Priority Emergency FCM Alert to each device
    const sendResults = await Promise.all(
      tokens.map(async (t) => {
        const message = {
          message: {
            token: t.token,
            notification: {
              title: "🚨 EMERGENCY SOS ALERT!",
              body: `${senderName} pressed the panic button and needs immediate assistance!`,
            },
            data: {
              type: "SOS_ALERT",
              alert_id: record.id,
              user_id: record.user_id,
              sender_name: senderName,
              lat: record.lat.toString(),
              lng: record.lng.toString(),
              created_at: record.created_at,
            },
            android: {
              priority: "high",
              notification: {
                channel_id: "emergency_sos_channel",
                priority: "max",
                visibility: "public",
                sound: "default",
                color: "#EF4444",
                default_sound: true,
                default_vibrate_timings: true,
              },
            },
          },
        };

        const res = await fetch(fcmEndpoint, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${accessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(message),
        });

        return { token: t.token, ok: res.ok, status: res.status };
      })
    );

    return new Response(JSON.stringify({ status: "success", dispatched: sendResults }), {
      headers: { "Content-Type": "application/json" },
    });
  } catch (err: any) {
    console.error("SOS push error:", err);
    return new Response(JSON.stringify({ error: err.message }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});

