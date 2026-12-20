-- ==============================================================================
-- MIGRATION UPDATE: EXTEND TO 7 MEMBERS, NICKNAMES & SOS EMERGENCY CONTACTS
-- Execute in your Mumbai Supabase SQL Editor:
-- https://supabase.com/dashboard/project/<your-mumbai-project-ref>/sql/new
-- ==============================================================================

-- 1. ADD NICKNAME COLUMN TO FAMILY MEMBERS
-- Allows users to set a custom group display name while preserving their real name for the Admin
ALTER TABLE public.family_members 
ADD COLUMN IF NOT EXISTS nickname TEXT;

-- 2. CREATE EMERGENCY CONTACTS TABLE (Up to 4 SOS Call Contacts per user)
CREATE TABLE IF NOT EXISTS public.emergency_contacts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    name TEXT NOT NULL CHECK (char_length(trim(name)) > 0 AND char_length(name) <= 60),
    phone_number TEXT NOT NULL CHECK (char_length(trim(phone_number)) >= 5 AND char_length(phone_number) <= 25),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_emergency_contacts_user ON public.emergency_contacts(user_id);

-- Enable RLS on emergency_contacts
ALTER TABLE public.emergency_contacts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "emergency_contacts_select_family" ON public.emergency_contacts;
CREATE POLICY "emergency_contacts_select_family" ON public.emergency_contacts
  FOR SELECT TO authenticated
  USING (public.is_family_member(user_id));

DROP POLICY IF EXISTS "emergency_contacts_insert_own" ON public.emergency_contacts;
CREATE POLICY "emergency_contacts_insert_own" ON public.emergency_contacts
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "emergency_contacts_update_own" ON public.emergency_contacts;
CREATE POLICY "emergency_contacts_update_own" ON public.emergency_contacts
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "emergency_contacts_delete_own" ON public.emergency_contacts;
CREATE POLICY "emergency_contacts_delete_own" ON public.emergency_contacts
  FOR DELETE TO authenticated
  USING (auth.uid() = user_id);

-- 3. UPDATE JOIN_FAMILY RPC TO SUPPORT UP TO 7 MEMBERS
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

  -- STRICT 7-MEMBER LIMIT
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

-- 4. RPC TO UPDATE NICKNAME IN FAMILY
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



-- 5. SAFE PLACES (GEOFENCED ZONES: HOME, SCHOOL, WORK)
CREATE TABLE IF NOT EXISTS public.safe_places (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id UUID NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
    name TEXT NOT NULL CHECK (char_length(trim(name)) > 0 AND char_length(name) <= 60),
    icon TEXT NOT NULL DEFAULT 'home' CHECK (icon IN ('home', 'school', 'work', 'gym', 'custom')),
    latitude DOUBLE PRECISION NOT NULL CHECK (latitude >= -90.0 AND latitude <= 90.0),
    longitude DOUBLE PRECISION NOT NULL CHECK (longitude >= -180.0 AND longitude <= 180.0),
    radius_meters DOUBLE PRECISION NOT NULL DEFAULT 150.0 CHECK (radius_meters >= 50.0 AND radius_meters <= 2000.0),
    created_by UUID REFERENCES auth.users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_safe_places_family ON public.safe_places(family_id);

-- Enable RLS on safe_places
ALTER TABLE public.safe_places ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "safe_places_select_family" ON public.safe_places;
CREATE POLICY "safe_places_select_family" ON public.safe_places
  FOR SELECT TO authenticated
  USING (public.is_member_of_family(family_id));

DROP POLICY IF EXISTS "safe_places_insert_family" ON public.safe_places;
CREATE POLICY "safe_places_insert_family" ON public.safe_places
  FOR INSERT TO authenticated
  WITH CHECK (public.is_member_of_family(family_id));

DROP POLICY IF EXISTS "safe_places_update_family" ON public.safe_places;
CREATE POLICY "safe_places_update_family" ON public.safe_places
  FOR UPDATE TO authenticated
  USING (public.is_member_of_family(family_id))
  WITH CHECK (public.is_member_of_family(family_id));

DROP POLICY IF EXISTS "safe_places_delete_family" ON public.safe_places;
CREATE POLICY "safe_places_delete_family" ON public.safe_places
  FOR DELETE TO authenticated
  USING (public.is_member_of_family(family_id));

-- Realtime publication for safe_places (idempotent)
ALTER TABLE public.safe_places REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'safe_places'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.safe_places;
  END IF;
END $$;


-- 6. CO-ADMIN ROLE & MEMBER REMOVAL (ADMIN & CO-ADMIN ONLY)
ALTER TABLE public.family_members 
DROP CONSTRAINT IF EXISTS family_members_role_check;

ALTER TABLE public.family_members 
ADD CONSTRAINT family_members_role_check 
CHECK (role IN ('admin', 'co_admin', 'member'));

-- RPC to remove a member (Only Admin and Co-Admin can remove people)
CREATE OR REPLACE FUNCTION public.remove_family_member(target_user_id UUID)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_caller_membership RECORD;
  v_target_membership RECORD;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  -- Get caller's membership
  SELECT family_id, role
  INTO v_caller_membership
  FROM public.family_members
  WHERE user_id = v_caller_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'You are not a member of any family' USING ERRCODE = 'P0002';
  END IF;

  -- Caller must be admin or co_admin
  IF v_caller_membership.role NOT IN ('admin', 'co_admin') THEN
    RAISE EXCEPTION 'Only Admin and Co-Admin can remove members' USING ERRCODE = '42501';
  END IF;

  -- Get target's membership in the same family
  SELECT family_id, role
  INTO v_target_membership
  FROM public.family_members
  WHERE user_id = target_user_id AND family_id = v_caller_membership.family_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target user is not a member of your family' USING ERRCODE = 'P0002';
  END IF;

  -- Cannot remove self via this RPC
  IF target_user_id = v_caller_id THEN
    RAISE EXCEPTION 'Cannot remove yourself with this action. Use Leave Family instead.' USING ERRCODE = '22023';
  END IF;

  -- Co-admin cannot remove the Admin or other Co-Admins
  IF v_caller_membership.role = 'co_admin' AND v_target_membership.role IN ('admin', 'co_admin') THEN
    RAISE EXCEPTION 'Co-Admins can only remove regular members' USING ERRCODE = '42501';
  END IF;

  -- Delete the target member
  DELETE FROM public.family_members
  WHERE user_id = target_user_id AND family_id = v_caller_membership.family_id;

  RETURN jsonb_build_object(
    'status', 'success',
    'removed_user_id', target_user_id,
    'message', 'Member removed successfully'
  );
END;
$$;

-- RPC to assign Co-Admin role (Admin only)
CREATE OR REPLACE FUNCTION public.set_member_role(target_user_id UUID, new_role TEXT)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id UUID := auth.uid();
  v_caller_membership RECORD;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF new_role NOT IN ('co_admin', 'member') THEN
    RAISE EXCEPTION 'Invalid role. Can only assign co_admin or member.' USING ERRCODE = '22023';
  END IF;

  -- Caller MUST be the Admin
  SELECT family_id, role
  INTO v_caller_membership
  FROM public.family_members
  WHERE user_id = v_caller_id AND role = 'admin';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Only the Family Admin can change member roles' USING ERRCODE = '42501';
  END IF;

  IF target_user_id = v_caller_id THEN
    RAISE EXCEPTION 'Admin cannot demote themselves with this action' USING ERRCODE = '22023';
  END IF;

  UPDATE public.family_members
  SET role = new_role
  WHERE user_id = target_user_id AND family_id = v_caller_membership.family_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Target user is not a member of your family' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object('status', 'success', 'user_id', target_user_id, 'new_role', new_role);
END;
$$;

-- ==============================================================================
-- v1.40 MIGRATION: 24-HOUR GROUP CHAT, ADMIN PRIVATE ALIASES & NAME MODERATION
-- ==============================================================================

ALTER TABLE public.family_members
  ADD COLUMN IF NOT EXISTS name_change_requests INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS name_request_reason TEXT,
  ADD COLUMN IF NOT EXISTS last_name_request_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS forced_name_reason TEXT,
  ADD COLUMN IF NOT EXISTS forced_name_updated_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS forced_name_acknowledged_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.family_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    family_id UUID NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    sender_name TEXT NOT NULL DEFAULT 'Member' CHECK (char_length(trim(sender_name)) > 0 AND char_length(sender_name) <= 60),
    message TEXT NOT NULL CHECK (char_length(trim(message)) > 0 AND char_length(message) <= 500),
    created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
    expires_at TIMESTAMPTZ NOT NULL DEFAULT (timezone('utc'::text, now()) + INTERVAL '2 hours')
);

ALTER TABLE public.family_messages
  ALTER COLUMN expires_at SET DEFAULT (timezone('utc'::text, now()) + INTERVAL '2 hours');

DELETE FROM public.family_messages
WHERE created_at < (timezone('utc'::text, now()) - INTERVAL '2 hours');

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
      -- Ignore if auth.users deletion is restricted; public profile & location are already wiped.
      NULL;
  END;

  RETURN jsonb_build_object('status', 'success', 'deleted_user_id', v_user_id);
END;
$$;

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
