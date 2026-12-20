# Supabase Edge Functions & FCM Setup Guide

## 1. `send-sos-push` Edge Function

Located at [`supabase/functions/send-sos-push/index.ts`](file:///c:/Users/infinix/OneDrive/Desktop/app/supabase/functions/send-sos-push/index.ts).

### Purpose
When an emergency is triggered by a family member, a row is inserted into `public.sos_alerts`. This Edge Function receives the webhook payload, queries the FCM device tokens of the other family members from `public.push_tokens`, and dispatches a **high-priority Android FCM notification** via the Google FCM HTTP v1 API.

Even if the app is backgrounded or killed by the OS, the high-priority Android notification triggers the emergency channel with maximum priority, wake lock, and alarm sound.

---

## 2. Deployment Instructions

### Step 1: Install Supabase CLI
```bash
npm install -g supabase
```

### Step 2: Link to Your Project
```bash
supabase login
supabase link --project-ref your-project-ref
```

### Step 3: Set Firebase Service Account Secret
Download your Firebase Service Account JSON file from:
**Firebase Console -> Project Settings -> Service accounts -> Generate new private key**.

Set the secret in Supabase:
```bash
supabase secrets set FIREBASE_SERVICE_ACCOUNT='{"type":"service_account","project_id":"your-firebase-project-id","private_key":"-----BEGIN PRIVATE KEY-----\n...","client_email":"firebase-adminsdk-...@your-project.iam.gserviceaccount.com"}'
```

### Step 4: Deploy the Function
```bash
supabase functions deploy send-sos-push
```

---

## 3. Database Webhook Configuration (SQL Trigger)

Run this SQL snippet in your Supabase SQL Editor to automatically invoke the Edge Function whenever a new SOS alert is created:

```sql
-- Enable pg_net extension if not enabled
CREATE EXTENSION IF NOT EXISTS pg_net;

-- Create function to trigger the edge function on sos_alerts insert
CREATE OR REPLACE FUNCTION public.handle_sos_alert_webhook()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_supabase_url TEXT := 'https://your-project-ref.supabase.co';
  v_anon_key TEXT := 'your-anon-key';
  v_payload JSONB;
BEGIN
  IF NEW.active = TRUE THEN
    v_payload := jsonb_build_object(
      'type', 'INSERT',
      'table', 'sos_alerts',
      'schema', 'public',
      'record', jsonb_build_object(
        'id', NEW.id,
        'user_id', NEW.user_id,
        'family_id', NEW.family_id,
        'lat', NEW.lat,
        'lng', NEW.lng,
        'active', NEW.active,
        'created_at', NEW.created_at
      )
    );

    PERFORM net.http_post(
      url := v_supabase_url || '/functions/v1/send-sos-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || v_anon_key
      ),
      body := v_payload
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sos_alert_inserted ON public.sos_alerts;
CREATE TRIGGER trg_sos_alert_inserted
  AFTER INSERT ON public.sos_alerts
  FOR EACH ROW EXECUTE FUNCTION public.handle_sos_alert_webhook();
```
*(Alternatively, configure the Webhook visually under **Supabase Dashboard -> Database -> Webhooks -> Create Webhook** targeting table `sos_alerts` on INSERT).*

