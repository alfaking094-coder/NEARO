-- ==============================================================================
-- PRIVATE FAMILY LOCATION-SHARING DATABASE SCHEMA (SUPABASE POSTGRES)
-- Target: Android 8+ Family App (Exactly 4 members max per family)
-- Architecture: Supabase Auth, Row Level Security (RLS), Realtime & pg_cron
-- ==============================================================================

-- 1. EXTENSIONS
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ==============================================================================
-- 2. CORE TABLES
-- ==============================================================================

-- 2.1 FAMILIES
CREATE TABLE IF NOT EXISTS public.families (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (char_length(trim(name)) >= 2 AND char_length(name) <= 60),
    invite_code VARCHAR(8) UNIQUE NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    created_by UUID REFERENCES auth.users(id) ON DELETE SET NULL
);

-- 2.2 FAMILY MEMBERS (Max 7 members constraint enforced at application and RPC level)
CREATE TABLE IF NOT EXISTS public.family_members (
    family_id UUID NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    role TEXT NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member')),
    nickname TEXT, -- Custom name in group (Admin can always view real name from profiles)
    name_change_requests INT NOT NULL DEFAULT 0,
    name_request_reason TEXT,
    last_name_request_at TIMESTAMPTZ,
    forced_name_reason TEXT,
    forced_name_updated_at TIMESTAMPTZ,
    forced_name_acknowledged_at TIMESTAMPTZ,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    PRIMARY KEY (family_id, user_id),
    -- Each user can strictly belong to only one family at a time in this architecture
    CONSTRAINT unique_user_single_family UNIQUE (user_id)
);

-- 2.3 PROFILES
CREATE TABLE IF NOT EXISTS public.profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    name TEXT NOT NULL DEFAULT 'Family Member' CHECK (char_length(trim(name)) > 0 AND char_length(name) <= 50),
    phone_model TEXT DEFAULT 'Android',
    avatar_url TEXT,
    status_label TEXT DEFAULT 'Available' CHECK (char_length(status_label) <= 30),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 2.4 LATEST LOCATION (One row per user, upserted for live map)
CREATE TABLE IF NOT EXISTS public.latest_location (
    user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    lat DOUBLE PRECISION NOT NULL CHECK (lat >= -90.0 AND lat <= 90.0),
    lng DOUBLE PRECISION NOT NULL CHECK (lng >= -180.0 AND lng <= 180.0),
    speed REAL DEFAULT 0.0 CHECK (speed >= 0.0),
    heading REAL DEFAULT 0.0 CHECK (heading >= 0.0 AND heading <= 360.0),
    accuracy REAL DEFAULT 0.0 CHECK (accuracy >= 0.0),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 2.5 LOCATION HISTORY (Append-only breadcrumb trail)
CREATE TABLE IF NOT EXISTS public.location_history (
    id BIGSERIAL PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    lat DOUBLE PRECISION NOT NULL CHECK (lat >= -90.0 AND lat <= 90.0),
    lng DOUBLE PRECISION NOT NULL CHECK (lng >= -180.0 AND lng <= 180.0),
    speed REAL DEFAULT 0.0,
    accuracy REAL DEFAULT 0.0,
    recorded_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- Index for fast user history queries & reverse chronologic lookups
CREATE INDEX IF NOT EXISTS idx_location_history_user_recorded 
ON public.location_history (user_id, recorded_at DESC);

-- 2.6 DEVICE STATUS (Battery, charging, connectivity, pause state)
CREATE TABLE IF NOT EXISTS public.device_status (
    user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    battery_level INT NOT NULL DEFAULT 100 CHECK (battery_level >= 0 AND battery_level <= 100),
    is_charging BOOLEAN NOT NULL DEFAULT FALSE,
    network_status TEXT NOT NULL DEFAULT 'online' CHECK (network_status IN ('online', 'wifi', 'cellular', 'offline', 'unknown')),
    sharing_paused BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

-- 2.7 SOS ALERTS (High priority emergency states)
CREATE TABLE IF NOT EXISTS public.sos_alerts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    family_id UUID NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
    lat DOUBLE PRECISION NOT NULL CHECK (lat >= -90.0 AND lat <= 90.0),
    lng DOUBLE PRECISION NOT NULL CHECK (lng >= -180.0 AND lng <= 180.0),
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    resolved_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_sos_alerts_family_active 
ON public.sos_alerts (family_id, active);

-- 2.8 PUSH TOKENS (FCM device registration tokens for background alerts)
CREATE TABLE IF NOT EXISTS public.push_tokens (
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    token TEXT NOT NULL,
    device_id TEXT DEFAULT 'android',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    PRIMARY KEY (user_id, token)
);

-- ==============================================================================
-- 3. AUTOMATIC PROFILE & DEVICE_STATUS INITIALIZATION TRIGGER
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Insert default profile row
  INSERT INTO public.profiles (id, name, phone_model, avatar_url, status_label)
  VALUES (
    NEW.id,
    COALESCE(
      NULLIF(TRIM(NEW.raw_user_meta_data->>'name'), ''),
      NULLIF(TRIM(NEW.raw_user_meta_data->>'full_name'), ''),
      split_part(NEW.email, '@', 1),
      'Family Member'
    ),
    COALESCE(NEW.raw_user_meta_data->>'phone_model', 'Android'),
    NEW.raw_user_meta_data->>'avatar_url',
    'Available'
  )
  ON CONFLICT (id) DO NOTHING;

  -- Insert default device_status row
  INSERT INTO public.device_status (user_id, battery_level, is_charging, network_status, sharing_paused)
  VALUES (
    NEW.id,
    100,
    FALSE,
    'online',
    FALSE
  )
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ==============================================================================
-- 4. SECURITY DEFINER HELPER FUNCTIONS (Prevent RLS Recursive Loops)
-- ==============================================================================

-- Check if target user belongs to caller's family (or is the caller themselves)
CREATE OR REPLACE FUNCTION public.is_family_member(target_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
    -- User can always read/write their own data
    WHEN target_user_id = auth.uid() THEN TRUE
    -- Outsiders blocked; family peers allowed
    ELSE EXISTS (
      SELECT 1
      FROM public.family_members m1
      JOIN public.family_members m2 ON m1.family_id = m2.family_id
      WHERE m1.user_id = auth.uid()
        AND m2.user_id = target_user_id
    )
  END;
$$;

-- Check if caller is a member of the specified family
CREATE OR REPLACE FUNCTION public.is_member_of_family(check_family_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.family_members
    WHERE family_id = check_family_id
      AND user_id = auth.uid()
  );
$$;

-- Check if caller is an admin of the specified family
CREATE OR REPLACE FUNCTION public.is_family_admin(check_family_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.family_members
    WHERE family_id = check_family_id
      AND user_id = auth.uid()
      AND role = 'admin'
  );
$$;

-- Retrieve the caller's current family ID
CREATE OR REPLACE FUNCTION public.get_my_family_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT family_id
  FROM public.family_members
  WHERE user_id = auth.uid()
  LIMIT 1;
$$;

-- ==============================================================================
-- 5. ROW LEVEL SECURITY (RLS) POLICIES
-- Strict Isolation: No public read, users write own rows, read only family members
-- ==============================================================================

-- Enable RLS across all tables
ALTER TABLE public.families ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.family_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.latest_location ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_status ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sos_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_tokens ENABLE ROW LEVEL SECURITY;

-- ------------------------------------------------------------------------------
-- 5.1 FAMILIES POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "families_select_members" ON public.families;
CREATE POLICY "families_select_members" ON public.families
  FOR SELECT TO authenticated
  USING (public.is_member_of_family(id));

DROP POLICY IF EXISTS "families_insert_auth" ON public.families;
CREATE POLICY "families_insert_auth" ON public.families
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = created_by);

DROP POLICY IF EXISTS "families_update_admin" ON public.families;
CREATE POLICY "families_update_admin" ON public.families
  FOR UPDATE TO authenticated
  USING (public.is_family_admin(id))
  WITH CHECK (public.is_family_admin(id));

DROP POLICY IF EXISTS "families_delete_admin" ON public.families;
CREATE POLICY "families_delete_admin" ON public.families
  FOR DELETE TO authenticated
  USING (public.is_family_admin(id));

-- ------------------------------------------------------------------------------
-- 5.2 FAMILY MEMBERS POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "family_members_select_peer" ON public.family_members;
CREATE POLICY "family_members_select_peer" ON public.family_members
  FOR SELECT TO authenticated
  USING (public.is_member_of_family(family_id) OR user_id = auth.uid());

DROP POLICY IF EXISTS "family_members_insert_self" ON public.family_members;
CREATE POLICY "family_members_insert_self" ON public.family_members
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "family_members_delete_self_or_admin" ON public.family_members;
CREATE POLICY "family_members_delete_self_or_admin" ON public.family_members
  FOR DELETE TO authenticated
  USING (user_id = auth.uid() OR public.is_family_admin(family_id));

-- ------------------------------------------------------------------------------
-- 5.3 PROFILES POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "profiles_select_family" ON public.profiles;
CREATE POLICY "profiles_select_family" ON public.profiles
  FOR SELECT TO authenticated
  USING (public.is_family_member(id));

DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;
CREATE POLICY "profiles_insert_own" ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
  FOR UPDATE TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

-- ------------------------------------------------------------------------------
-- 5.4 LATEST LOCATION POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "latest_location_select_family" ON public.latest_location;
CREATE POLICY "latest_location_select_family" ON public.latest_location
  FOR SELECT TO authenticated
  USING (public.is_family_member(user_id));

DROP POLICY IF EXISTS "latest_location_insert_own" ON public.latest_location;
CREATE POLICY "latest_location_insert_own" ON public.latest_location
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "latest_location_update_own" ON public.latest_location;
CREATE POLICY "latest_location_update_own" ON public.latest_location
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ------------------------------------------------------------------------------
-- 5.5 LOCATION HISTORY POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "location_history_select_family" ON public.location_history;
CREATE POLICY "location_history_select_family" ON public.location_history
  FOR SELECT TO authenticated
  USING (public.is_family_member(user_id));

DROP POLICY IF EXISTS "location_history_insert_own" ON public.location_history;
CREATE POLICY "location_history_insert_own" ON public.location_history
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

-- ------------------------------------------------------------------------------
-- 5.6 DEVICE STATUS POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "device_status_select_family" ON public.device_status;
CREATE POLICY "device_status_select_family" ON public.device_status
  FOR SELECT TO authenticated
  USING (public.is_family_member(user_id));

DROP POLICY IF EXISTS "device_status_insert_own" ON public.device_status;
CREATE POLICY "device_status_insert_own" ON public.device_status
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "device_status_update_own" ON public.device_status;
CREATE POLICY "device_status_update_own" ON public.device_status
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- ------------------------------------------------------------------------------
-- 5.7 SOS ALERTS POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "sos_alerts_select_family" ON public.sos_alerts;
CREATE POLICY "sos_alerts_select_family" ON public.sos_alerts
  FOR SELECT TO authenticated
  USING (public.is_member_of_family(family_id) OR auth.uid() = user_id);

DROP POLICY IF EXISTS "sos_alerts_insert_own" ON public.sos_alerts;
CREATE POLICY "sos_alerts_insert_own" ON public.sos_alerts
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id AND public.is_member_of_family(family_id));

DROP POLICY IF EXISTS "sos_alerts_update_family" ON public.sos_alerts;
CREATE POLICY "sos_alerts_update_family" ON public.sos_alerts
  FOR UPDATE TO authenticated
  USING (public.is_member_of_family(family_id) OR auth.uid() = user_id)
  WITH CHECK (public.is_member_of_family(family_id) OR auth.uid() = user_id);

-- ------------------------------------------------------------------------------
-- 5.8 PUSH TOKENS POLICIES
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "push_tokens_select_family" ON public.push_tokens;
CREATE POLICY "push_tokens_select_family" ON public.push_tokens
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id OR public.is_family_member(user_id));

DROP POLICY IF EXISTS "push_tokens_insert_own" ON public.push_tokens;
CREATE POLICY "push_tokens_insert_own" ON public.push_tokens
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "push_tokens_update_own" ON public.push_tokens;
CREATE POLICY "push_tokens_update_own" ON public.push_tokens
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "push_tokens_delete_own" ON public.push_tokens;
CREATE POLICY "push_tokens_delete_own" ON public.push_tokens
  FOR DELETE TO authenticated
  USING (auth.uid() = user_id);

-- ==============================================================================
-- 6. RPC FUNCTIONS (Family Creation, Join with Max 4 Members, SOS Resolve)
-- ==============================================================================

-- 6.1 RPC: CREATE FAMILY
-- Creates a new family and atomically adds the caller as admin
CREATE OR REPLACE FUNCTION public.create_family(family_name TEXT)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_family_id UUID;
  v_invite_code VARCHAR(8);
  v_existing_family_id UUID;
  v_charset TEXT := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; -- Clean alphanumeric (avoids 0, O, 1, I)
  v_i INT;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF family_name IS NULL OR char_length(trim(family_name)) < 2 THEN
    RAISE EXCEPTION 'Family name must be at least 2 characters long' USING ERRCODE = '22023';
  END IF;

  -- Verify user does not already belong to a family
  SELECT family_id INTO v_existing_family_id
  FROM public.family_members
  WHERE user_id = v_user_id;

  IF FOUND THEN
    RAISE EXCEPTION 'You already belong to a family. Leave your current family first.' USING ERRCODE = '23505';
  END IF;

  -- Generate unique 6-character invite code
  LOOP
    v_invite_code := '';
    FOR v_i IN 1..6 LOOP
      v_invite_code := v_invite_code || substr(v_charset, floor(random() * length(v_charset) + 1)::int, 1);
    END LOOP;

    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.families WHERE invite_code = v_invite_code);
  END LOOP;

  -- Insert family row
  INSERT INTO public.families (name, invite_code, created_by)
  VALUES (trim(family_name), v_invite_code, v_user_id)
  RETURNING id INTO v_family_id;

  -- Insert creator as admin member
  INSERT INTO public.family_members (family_id, user_id, role)
  VALUES (v_family_id, v_user_id, 'admin');

  RETURN jsonb_build_object(
    'status', 'success',
    'family_id', v_family_id,
    'family_name', trim(family_name),
    'invite_code', v_invite_code,
    'role', 'admin',
    'message', 'Family created successfully'
  );
END;
$$;

-- 6.2 RPC: JOIN FAMILY (Atomic with Strict Max 4 Member Enforcement)
CREATE OR REPLACE FUNCTION public.join_family(invite_code_input TEXT)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_family RECORD;
  v_member_count INT;
  v_existing_membership RECORD;
BEGIN
  -- Authenticated check
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF invite_code_input IS NULL OR trim(invite_code_input) = '' THEN
    RAISE EXCEPTION 'Invite code cannot be empty' USING ERRCODE = '22023';
  END IF;

  -- Find family by normalized uppercase code
  SELECT id, name, invite_code
  INTO v_family
  FROM public.families
  WHERE UPPER(TRIM(invite_code)) = UPPER(TRIM(invite_code_input));

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invalid invite code: no family found' USING ERRCODE = 'P0002';
  END IF;

  -- Check existing membership
  SELECT family_id, role
  INTO v_existing_membership
  FROM public.family_members
  WHERE user_id = v_user_id;

  IF FOUND THEN
    IF v_existing_membership.family_id = v_family.id THEN
      RETURN jsonb_build_object(
        'status', 'already_member',
        'family_id', v_family.id,
        'family_name', v_family.name,
        'message', 'You are already a member of this family'
      );
    ELSE
      RAISE EXCEPTION 'You are already a member of another family. Leave your current family first.'
        USING ERRCODE = '23505';
    END IF;
  END IF;

  -- Concurrency-safe lock: Lock family row before counting members
  PERFORM 1 FROM public.families WHERE id = v_family.id FOR UPDATE;

  SELECT COUNT(*)
  INTO v_member_count
  FROM public.family_members
  WHERE family_id = v_family.id;

  -- Strict 7-member limit
  IF v_member_count >= 7 THEN
    RAISE EXCEPTION 'Family is full. Exactly 7 members maximum are allowed per family.'
      USING ERRCODE = '23514';
  END IF;

  -- Insert member
  INSERT INTO public.family_members (family_id, user_id, role, joined_at)
  VALUES (v_family.id, v_user_id, 'member', timezone('utc'::text, now()));

  RETURN jsonb_build_object(
    'status', 'success',
    'family_id', v_family.id,
    'family_name', v_family.name,
    'member_count', v_member_count + 1,
    'role', 'member',
    'message', 'Successfully joined ' || v_family.name
  );
END;
$$;

-- 6.3 RPC: LEAVE FAMILY
CREATE OR REPLACE FUNCTION public.leave_family()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_membership RECORD;
  v_remaining_members INT;
  v_next_admin UUID;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  SELECT family_id, role
  INTO v_membership
  FROM public.family_members
  WHERE user_id = v_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'You are not a member of any family' USING ERRCODE = 'P0002';
  END IF;

  -- Remove caller from family
  DELETE FROM public.family_members
  WHERE user_id = v_user_id AND family_id = v_membership.family_id;

  -- Count remaining
  SELECT COUNT(*)
  INTO v_remaining_members
  FROM public.family_members
  WHERE family_id = v_membership.family_id;

  IF v_remaining_members = 0 THEN
    -- Delete orphaned family
    DELETE FROM public.families WHERE id = v_membership.family_id;
  ELSIF v_membership.role = 'admin' THEN
    -- Promote the earliest joined member to admin if admin left
    SELECT user_id INTO v_next_admin
    FROM public.family_members
    WHERE family_id = v_membership.family_id
    ORDER BY joined_at ASC
    LIMIT 1;

    IF v_next_admin IS NOT NULL THEN
      UPDATE public.family_members
      SET role = 'admin'
      WHERE family_id = v_membership.family_id AND user_id = v_next_admin;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'status', 'success',
    'message', 'Successfully left family'
  );
END;
$$;

-- 6.4 RPC: RESOLVE SOS ALERT
CREATE OR REPLACE FUNCTION public.resolve_sos_alert(alert_id UUID)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_alert RECORD;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_alert
  FROM public.sos_alerts
  WHERE id = alert_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Alert not found' USING ERRCODE = 'P0002';
  END IF;

  -- Only sender or peer family member can resolve
  IF v_alert.user_id != v_user_id AND NOT public.is_member_of_family(v_alert.family_id) THEN
    RAISE EXCEPTION 'Access denied: not a member of this family' USING ERRCODE = '42501';
  END IF;

  UPDATE public.sos_alerts
  SET active = FALSE,
      resolved_at = timezone('utc'::text, now())
  WHERE family_id = v_alert.family_id
    AND active = TRUE;

  RETURN jsonb_build_object(
    'status', 'success',
    'alert_id', alert_id,
    'resolved_at', timezone('utc'::text, now())
  );
END;
$$;

-- ==============================================================================
-- 7. SUPABASE REALTIME CONFIGURATION
-- ==============================================================================

-- Ensure full replica identity for complete record payloads in change events
ALTER TABLE public.latest_location REPLICA IDENTITY FULL;
ALTER TABLE public.device_status REPLICA IDENTITY FULL;
ALTER TABLE public.sos_alerts REPLICA IDENTITY FULL;
ALTER TABLE public.profiles REPLICA IDENTITY FULL;

-- Idempotently add tables to supabase_realtime publication
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables 
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'latest_location'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.latest_location;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables 
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'device_status'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.device_status;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables 
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'sos_alerts'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.sos_alerts;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables 
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'profiles'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.profiles;
  END IF;
END $$;

-- ==============================================================================
-- 8. PG_CRON LOCATION HISTORY PURGE JOB (14 Days Retention)
-- ==============================================================================

-- Cleanup function
CREATE OR REPLACE FUNCTION public.purge_old_location_history()
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted_count INT;
BEGIN
  DELETE FROM public.location_history
  WHERE recorded_at < (timezone('utc'::text, now()) - INTERVAL '14 days');
  
  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
  RETURN v_deleted_count;
END;
$$;

-- Schedule daily cron execution at 03:00 UTC (if pg_cron extension is available)
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_extension WHERE extname = 'pg_cron'
  ) THEN
    -- Unschedule previous job if exists to avoid duplicates
    PERFORM cron.unschedule('purge-old-location-history') 
    WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'purge-old-location-history');

    PERFORM cron.schedule(
      'purge-old-location-history',
      '0 3 * * *',
      'SELECT public.purge_old_location_history();'
    );
  END IF;
END $$;

-- ==============================================================================
-- 9. 2-HOUR EPHEMERAL GROUP CHAT & ADMIN MODERATION / PRIVATE ALIASES
-- ==============================================================================

-- 9.1 Quick Group Chat Messages (auto-deleted 2 hours after sending)
CREATE TABLE IF NOT EXISTS public.family_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id UUID NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    sender_name TEXT NOT NULL DEFAULT 'Member' CHECK (char_length(trim(sender_name)) > 0 AND char_length(sender_name) <= 60),
    message TEXT NOT NULL CHECK (char_length(trim(message)) > 0 AND char_length(message) <= 500),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    expires_at TIMESTAMPTZ NOT NULL DEFAULT (timezone('utc'::text, now()) + INTERVAL '2 hours')
);

CREATE INDEX IF NOT EXISTS idx_family_messages_family_expires
ON public.family_messages (family_id, expires_at DESC);

ALTER TABLE public.family_messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "family_messages_select_family" ON public.family_messages;
CREATE POLICY "family_messages_select_family" ON public.family_messages
  FOR SELECT TO authenticated
  USING (
    public.is_member_of_family(family_id)
    AND expires_at > timezone('utc'::text, now())
  );

DROP POLICY IF EXISTS "family_messages_insert_own" ON public.family_messages;
CREATE POLICY "family_messages_insert_own" ON public.family_messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND public.is_member_of_family(family_id)
  );

DROP POLICY IF EXISTS "family_messages_delete_own_or_admin" ON public.family_messages;
CREATE POLICY "family_messages_delete_own_or_admin" ON public.family_messages
  FOR DELETE TO authenticated
  USING (
    auth.uid() = user_id
    OR EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = family_messages.family_id
        AND fm.user_id = auth.uid()
        AND fm.role = 'admin'
    )
  );

CREATE OR REPLACE FUNCTION public.purge_expired_family_messages()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM public.family_messages
  WHERE expires_at <= timezone('utc'::text, now());
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_purge_expired_family_messages ON public.family_messages;
CREATE TRIGGER trg_purge_expired_family_messages
  BEFORE INSERT ON public.family_messages
  FOR EACH STATEMENT
  EXECUTE FUNCTION public.purge_expired_family_messages();

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('purge-expired-family-messages')
    WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'purge-expired-family-messages');

    PERFORM cron.schedule(
      'purge-expired-family-messages',
      '*/15 * * * *',
      'DELETE FROM public.family_messages WHERE expires_at <= timezone(''utc''::text, now());'
    );
  END IF;
END $$;

-- 9.2 Admin Private Member Aliases (strictly visible ONLY to the admin who set them)
CREATE TABLE IF NOT EXISTS public.admin_member_aliases (
    family_id UUID NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
    admin_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    target_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    private_alias TEXT NOT NULL CHECK (char_length(trim(private_alias)) > 0 AND char_length(private_alias) <= 50),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    PRIMARY KEY (family_id, admin_user_id, target_user_id)
);

ALTER TABLE public.admin_member_aliases ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "admin_aliases_owner_only" ON public.admin_member_aliases;
CREATE POLICY "admin_aliases_owner_only" ON public.admin_member_aliases
  FOR ALL TO authenticated
  USING (auth.uid() = admin_user_id)
  WITH CHECK (auth.uid() = admin_user_id);

CREATE OR REPLACE FUNCTION public.set_admin_private_alias(
  target_family_id UUID,
  target_user_id UUID,
  alias TEXT
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_trimmed TEXT := trim(COALESCE(alias, ''));
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.family_members
    WHERE family_id = target_family_id AND user_id = v_caller_id AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'Only the family Admin can set private aliases' USING ERRCODE = '42501';
  END IF;

  IF v_trimmed = '' THEN
    DELETE FROM public.admin_member_aliases
    WHERE family_id = target_family_id
      AND admin_user_id = v_caller_id
      AND public.admin_member_aliases.target_user_id = set_admin_private_alias.target_user_id;
  ELSE
    INSERT INTO public.admin_member_aliases (family_id, admin_user_id, target_user_id, private_alias, updated_at)
    VALUES (target_family_id, v_caller_id, target_user_id, v_trimmed, timezone('utc'::text, now()))
    ON CONFLICT (family_id, admin_user_id, target_user_id)
    DO UPDATE SET private_alias = EXCLUDED.private_alias, updated_at = timezone('utc'::text, now());
  END IF;

  RETURN jsonb_build_object('status', 'success', 'private_alias', v_trimmed);
END;
$$;

CREATE OR REPLACE FUNCTION public.request_member_name_change(
  target_family_id UUID,
  target_user_id UUID,
  reason TEXT DEFAULT 'Inappropriate display name'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_current_count INT;
  v_new_count INT;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF target_user_id = v_caller_id THEN
    RAISE EXCEPTION 'Cannot send a name change request to yourself' USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.family_members
    WHERE family_id = target_family_id AND user_id = v_caller_id AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'Only the family Admin can request a name change' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(name_change_requests, 0)
  INTO v_current_count
  FROM public.family_members
  WHERE family_id = target_family_id AND user_id = target_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target member not found in family' USING ERRCODE = 'P0002';
  END IF;

  IF v_current_count >= 3 THEN
    RETURN jsonb_build_object(
      'status', 'limit_reached',
      'request_count', 3
    );
  END IF;

  UPDATE public.family_members
  SET name_change_requests = LEAST(COALESCE(name_change_requests, 0) + 1, 3),
      name_request_reason = COALESCE(NULLIF(trim(reason), ''), 'Inappropriate display name'),
      last_name_request_at = timezone('utc'::text, now()),
      forced_name_acknowledged_at = NULL
  WHERE family_id = target_family_id
    AND user_id = target_user_id
  RETURNING name_change_requests INTO v_new_count;

  RETURN jsonb_build_object('status', 'success', 'request_count', LEAST(v_new_count, 3));
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_force_member_name(
  target_family_id UUID,
  target_user_id UUID,
  new_name TEXT,
  reason TEXT DEFAULT 'Changed after 3 name change requests'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_req_count INT;
  v_clean_name TEXT := trim(COALESCE(new_name, ''));
  v_clean_reason TEXT := COALESCE(NULLIF(trim(reason), ''), 'Changed by Admin after name policy warnings');
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF char_length(v_clean_name) < 2 OR char_length(v_clean_name) > 50 THEN
    RAISE EXCEPTION 'New name must be between 2 and 50 characters' USING ERRCODE = '22023';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.family_members
    WHERE family_id = target_family_id AND user_id = v_caller_id AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'Only the family Admin can change another member''s global name' USING ERRCODE = '42501';
  END IF;

  SELECT name_change_requests INTO v_req_count
  FROM public.family_members
  WHERE family_id = target_family_id AND user_id = target_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target member not found in family' USING ERRCODE = 'P0002';
  END IF;

  IF COALESCE(v_req_count, 0) < 3 THEN
    RAISE EXCEPTION 'You must send at least 3 name-change requests before changing their global name (% of 3 sent).', COALESCE(v_req_count, 0) USING ERRCODE = '42501';
  END IF;

  UPDATE public.profiles
  SET name = v_clean_name,
      updated_at = timezone('utc'::text, now())
  WHERE id = target_user_id;

  UPDATE public.family_members
  SET nickname = NULL,
      name_change_requests = 0,
      name_request_reason = NULL,
      forced_name_reason = v_clean_reason,
      forced_name_updated_at = timezone('utc'::text, now()),
      forced_name_acknowledged_at = NULL
  WHERE family_id = target_family_id AND user_id = target_user_id;

  RETURN jsonb_build_object(
    'status', 'success',
    'new_name', v_clean_name,
    'reason', v_clean_reason
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.acknowledge_name_moderation(target_family_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.family_members
  SET forced_name_acknowledged_at = timezone('utc'::text, now())
  WHERE family_id = target_family_id AND user_id = auth.uid();
END;
$$;

DROP FUNCTION IF EXISTS public.update_member_nickname(UUID, TEXT);
CREATE OR REPLACE FUNCTION public.update_member_nickname(target_family_id UUID, new_nickname TEXT)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_trimmed TEXT := trim(COALESCE(new_nickname, ''));
  v_real_name TEXT;
  v_effective_name TEXT;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  SELECT name INTO v_real_name FROM public.profiles WHERE id = v_user_id;
  v_effective_name := COALESCE(NULLIF(v_trimmed, ''), NULLIF(trim(v_real_name), ''), 'Member');

  IF EXISTS (
    SELECT 1
    FROM public.family_members fm
    LEFT JOIN public.profiles p ON p.id = fm.user_id
    WHERE fm.family_id = target_family_id
      AND fm.user_id <> v_user_id
      AND lower(trim(COALESCE(NULLIF(fm.nickname, ''), p.name, 'Member'))) = lower(v_effective_name)
  ) THEN
    RAISE EXCEPTION 'Another member in this group is already using the name "%". Please choose a different name.', v_effective_name
      USING ERRCODE = '23505';
  END IF;

  UPDATE public.family_members
  SET nickname = NULLIF(v_trimmed, ''),
      name_change_requests = 0,
      name_request_reason = NULL,
      forced_name_acknowledged_at = timezone('utc'::text, now())
  WHERE family_id = target_family_id AND user_id = v_user_id;

  RETURN jsonb_build_object('status', 'success', 'nickname', v_trimmed);
END;
$$;

-- ==============================================================================
-- 10. DELETE FAMILY GROUP (ADMIN) & DELETE OWN PROFILE / ACCOUNT
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.delete_family_group(target_family_id UUID)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.family_members
    WHERE family_id = target_family_id
      AND user_id = v_user_id
      AND role = 'admin'
  ) THEN
    RAISE EXCEPTION 'Only the family Admin can delete this group' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.families WHERE id = target_family_id;

  RETURN jsonb_build_object('status', 'success', 'deleted_family_id', target_family_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_my_profile()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_membership RECORD;
  v_remaining_members INT;
  v_next_admin UUID;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  SELECT family_id, role
  INTO v_membership
  FROM public.family_members
  WHERE user_id = v_user_id;

  IF FOUND THEN
    DELETE FROM public.family_members
    WHERE user_id = v_user_id AND family_id = v_membership.family_id;

    SELECT COUNT(*)
    INTO v_remaining_members
    FROM public.family_members
    WHERE family_id = v_membership.family_id;

    IF v_remaining_members = 0 THEN
      DELETE FROM public.families WHERE id = v_membership.family_id;
    ELSIF v_membership.role = 'admin' THEN
      SELECT user_id INTO v_next_admin
      FROM public.family_members
      WHERE family_id = v_membership.family_id
      ORDER BY joined_at ASC
      LIMIT 1;

      IF v_next_admin IS NOT NULL THEN
        UPDATE public.family_members
        SET role = 'admin'
        WHERE family_id = v_membership.family_id AND user_id = v_next_admin;
      END IF;
    END IF;
  END IF;

  DELETE FROM public.latest_location WHERE user_id = v_user_id;
  DELETE FROM public.location_history WHERE user_id = v_user_id;
  DELETE FROM public.device_status WHERE user_id = v_user_id;
  DELETE FROM public.sos_alerts WHERE user_id = v_user_id;
  DELETE FROM public.push_tokens WHERE user_id = v_user_id;
  DELETE FROM public.family_messages WHERE user_id = v_user_id;
  DELETE FROM public.admin_member_aliases WHERE admin_user_id = v_user_id OR target_user_id = v_user_id;
  DELETE FROM public.family_members WHERE user_id = v_user_id;
  DELETE FROM public.profiles WHERE id = v_user_id;

  BEGIN
    DELETE FROM auth.users WHERE id = v_user_id;
  EXCEPTION
    WHEN OTHERS THEN
      NULL;
  END;

  RETURN jsonb_build_object('status', 'success', 'deleted_user_id', v_user_id);
END;
$$;

ALTER TABLE public.family_messages REPLICA IDENTITY FULL;
ALTER TABLE public.family_members REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'family_messages'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.family_messages;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'family_members'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.family_members;
  END IF;
END $$;

-- In-App Patch Auto-Update Registry (readable by all app clients)
CREATE TABLE IF NOT EXISTS public.app_releases (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  version TEXT NOT NULL,
  build_number INT NOT NULL UNIQUE,
  apk_url TEXT NOT NULL,
  release_notes TEXT NOT NULL DEFAULT '',
  is_mandatory BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.app_releases ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "app_releases_public_read" ON public.app_releases;
CREATE POLICY "app_releases_public_read"
  ON public.app_releases FOR SELECT
  TO anon, authenticated
  USING (true);

