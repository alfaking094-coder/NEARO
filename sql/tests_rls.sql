-- ==============================================================================
-- RLS VERIFICATION TEST SUITE & OUTSIDER ISOLATION CHECKLIST
-- Execute in Supabase SQL Editor or psql to verify multi-tenant isolation,
-- RLS policies, 4-member limit enforcement, and mutation guards.
-- ==============================================================================

BEGIN;

-- ------------------------------------------------------------------------------
-- 1. SETUP TEST FIXTURES (Create 5 Isolated Test Users in auth.users)
-- ------------------------------------------------------------------------------
DO $$
DECLARE
  v_user_a UUID := '11111111-1111-1111-1111-111111111111';
  v_user_b UUID := '22222222-2222-2222-2222-222222222222';
  v_user_c UUID := '33333333-3333-3333-3333-333333333333';
  v_user_d UUID := '44444444-4444-4444-4444-444444444444';
  v_user_e UUID := '55555555-5555-5555-5555-555555555555'; -- Outsider
BEGIN
  -- Insert mock auth users if not existing
  INSERT INTO auth.users (id, email, raw_user_meta_data, role, aud)
  VALUES 
    (v_user_a, 'alice@family.test', '{"name":"Alice (Admin)"}', 'authenticated', 'authenticated'),
    (v_user_b, 'bob@family.test', '{"name":"Bob"}', 'authenticated', 'authenticated'),
    (v_user_c, 'charlie@family.test', '{"name":"Charlie"}', 'authenticated', 'authenticated'),
    (v_user_d, 'david@family.test', '{"name":"David"}', 'authenticated', 'authenticated'),
    (v_user_e, 'eve@outsider.test', '{"name":"Eve Outsider"}', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;
END $$;

-- ------------------------------------------------------------------------------
-- 2. TEST: ANONYMOUS USERS (PUBLIC READ BLOCKED)
-- ------------------------------------------------------------------------------
SET LOCAL ROLE anon;

-- Anonymous query MUST return 0 rows for every table
DO $$
DECLARE
  v_count INT;
BEGIN
  SELECT COUNT(*) INTO v_count FROM public.families;
  ASSERT v_count = 0, 'FAIL: Anonymous user can read families';

  SELECT COUNT(*) INTO v_count FROM public.profiles;
  ASSERT v_count = 0, 'FAIL: Anonymous user can read profiles';

  SELECT COUNT(*) INTO v_count FROM public.latest_location;
  ASSERT v_count = 0, 'FAIL: Anonymous user can read latest_location';

  SELECT COUNT(*) INTO v_count FROM public.device_status;
  ASSERT v_count = 0, 'FAIL: Anonymous user can read device_status';

  SELECT COUNT(*) INTO v_count FROM public.sos_alerts;
  ASSERT v_count = 0, 'FAIL: Anonymous user can read sos_alerts';

  SELECT COUNT(*) INTO v_count FROM public.location_history;
  ASSERT v_count = 0, 'FAIL: Anonymous user can read location_history';

  RAISE NOTICE '✅ CHECK 1 PASSED: Anonymous access blocked across all tables.';
END $$;

-- ------------------------------------------------------------------------------
-- 3. TEST: CREATE FAMILY & JOIN MEMBERS (UP TO 4 MEMBERS)
-- ------------------------------------------------------------------------------
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

DO $$
DECLARE
  v_res JSONB;
  v_invite_code TEXT;
  v_family_id UUID;
  v_count INT;
BEGIN
  -- Alice creates "The Alpha Family"
  v_res := public.create_family('The Alpha Family');
  v_invite_code := v_res->>'invite_code';
  v_family_id := (v_res->>'family_id')::UUID;
  
  ASSERT v_res->>'status' = 'success', 'Family creation failed';
  RAISE NOTICE 'Family created with code: %', v_invite_code;

  -- Member 2: Bob joins
  SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';
  v_res := public.join_family(v_invite_code);
  ASSERT v_res->>'status' = 'success', 'Bob join failed';

  -- Member 3: Charlie joins
  SET LOCAL "request.jwt.claim.sub" TO '33333333-3333-3333-3333-333333333333';
  v_res := public.join_family(v_invite_code);
  ASSERT v_res->>'status' = 'success', 'Charlie join failed';

  -- Member 4: David joins
  SET LOCAL "request.jwt.claim.sub" TO '44444444-4444-4444-4444-444444444444';
  v_res := public.join_family(v_invite_code);
  ASSERT v_res->>'status' = 'success', 'David join failed';

  SELECT COUNT(*) INTO v_count FROM public.family_members WHERE family_id = v_family_id;
  ASSERT v_count = 4, 'Family member count should be exactly 4';

  RAISE NOTICE '✅ CHECK 2 PASSED: 4 members successfully created and joined.';

  -- Member 5: Eve (Outsider) attempts to join -> MUST FAIL WITH MAX 4 EXCEPTION
  SET LOCAL "request.jwt.claim.sub" TO '55555555-5555-5555-5555-555555555555';
  BEGIN
    PERFORM public.join_family(v_invite_code);
    RAISE EXCEPTION 'FAIL: 5th member was allowed to join family!';
  EXCEPTION WHEN sqlstate '23514' THEN
    RAISE NOTICE '✅ CHECK 3 PASSED: 5th member rejected with max 4 members constraint.';
  END;
END $$;

-- ------------------------------------------------------------------------------
-- 4. TEST: SEED LOCATIONS AND DEVICE STATUS
-- ------------------------------------------------------------------------------
-- Seed Alice location
SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';
INSERT INTO public.latest_location (user_id, lat, lng, speed, heading, accuracy)
VALUES ('11111111-1111-1111-1111-111111111111', 37.7749, -122.4194, 1.2, 90.0, 5.0)
ON CONFLICT (user_id) DO UPDATE SET lat = EXCLUDED.lat;

-- Seed Bob location
SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222';
INSERT INTO public.latest_location (user_id, lat, lng, speed, heading, accuracy)
VALUES ('22222222-2222-2222-2222-222222222222', 37.7750, -122.4195, 0.0, 0.0, 4.0)
ON CONFLICT (user_id) DO UPDATE SET lat = EXCLUDED.lat;

-- Seed Eve (Outsider) location
SET LOCAL "request.jwt.claim.sub" TO '55555555-5555-5555-5555-555555555555';
INSERT INTO public.latest_location (user_id, lat, lng, speed, heading, accuracy)
VALUES ('55555555-5555-5555-5555-555555555555', 40.7128, -74.0060, 0.5, 180.0, 10.0)
ON CONFLICT (user_id) DO UPDATE SET lat = EXCLUDED.lat;

-- ------------------------------------------------------------------------------
-- 5. TEST: OUTSIDER EVE CANNOT SEE ALICE OR BOB LOCATIONS / PROFILES
-- ------------------------------------------------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '55555555-5555-5555-5555-555555555555';

DO $$
DECLARE
  v_visible_locations INT;
  v_visible_profiles INT;
  v_eve_id UUID := '55555555-5555-5555-5555-555555555555';
  v_alice_id UUID := '11111111-1111-1111-1111-111111111111';
BEGIN
  -- Eve queries latest_location
  SELECT COUNT(*) INTO v_visible_locations FROM public.latest_location;
  ASSERT v_visible_locations = 1, 'Eve should only see 1 location (her own), but saw: ' || v_visible_locations;

  -- Eve tries to specifically query Alice's location
  SELECT COUNT(*) INTO v_visible_locations FROM public.latest_location WHERE user_id = v_alice_id;
  ASSERT v_visible_locations = 0, 'SECURITY BREACH: Eve read Alice location!';

  -- Eve queries profiles
  SELECT COUNT(*) INTO v_visible_profiles FROM public.profiles WHERE id = v_alice_id;
  ASSERT v_visible_profiles = 0, 'SECURITY BREACH: Eve read Alice profile!';

  RAISE NOTICE '✅ CHECK 4 PASSED: Outsider Eve cannot view Alice or Bob location/profile.';
END $$;

-- ------------------------------------------------------------------------------
-- 6. TEST: BOB CAN SEE ALICE LOCATION (SAME FAMILY PEER)
-- ------------------------------------------------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222'; -- Bob

DO $$
DECLARE
  v_alice_lat DOUBLE PRECISION;
  v_eve_visible INT;
BEGIN
  -- Bob queries Alice's location
  SELECT lat INTO v_alice_lat 
  FROM public.latest_location 
  WHERE user_id = '11111111-1111-1111-1111-111111111111';

  ASSERT v_alice_lat IS NOT NULL, 'Bob should be able to view family member Alice location';

  -- Bob checks if Eve (outsider) location is visible
  SELECT COUNT(*) INTO v_eve_visible 
  FROM public.latest_location 
  WHERE user_id = '55555555-5555-5555-5555-555555555555';

  ASSERT v_eve_visible = 0, 'Bob should NOT see outsider Eve location';

  RAISE NOTICE '✅ CHECK 5 PASSED: Family member Bob can view Alice, but NOT outsider Eve.';
END $$;

-- ------------------------------------------------------------------------------
-- 7. TEST: MUTATION BOUNDARY (BOB CANNOT OVERWRITE ALICE LOCATION)
-- ------------------------------------------------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '22222222-2222-2222-2222-222222222222'; -- Bob

DO $$
DECLARE
  v_rows_affected INT;
BEGIN
  -- Bob attempts to tamper with Alice's location
  UPDATE public.latest_location
  SET lat = 0.0, lng = 0.0
  WHERE user_id = '11111111-1111-1111-1111-111111111111';

  GET DIAGNOSTICS v_rows_affected = ROW_COUNT;
  ASSERT v_rows_affected = 0, 'SECURITY BREACH: Bob updated Alice location!';

  RAISE NOTICE '✅ CHECK 6 PASSED: Write isolation verified - Bob cannot tamper with Alice location.';
END $$;

-- ------------------------------------------------------------------------------
-- 8. TEST: CLEANUP CRON LOGIC PURGES HISTORY OLDER THAN 14 DAYS
-- ------------------------------------------------------------------------------
SET LOCAL "request.jwt.claim.sub" TO '11111111-1111-1111-1111-111111111111';

DO $$
DECLARE
  v_user_a UUID := '11111111-1111-1111-1111-111111111111';
  v_deleted INT;
  v_remaining INT;
BEGIN
  -- Insert fresh record (today)
  INSERT INTO public.location_history (user_id, lat, lng, recorded_at)
  VALUES (v_user_a, 37.7749, -122.4194, timezone('utc'::text, now()));

  -- Insert old record (20 days ago)
  INSERT INTO public.location_history (user_id, lat, lng, recorded_at)
  VALUES (v_user_a, 37.7700, -122.4100, timezone('utc'::text, now()) - INTERVAL '20 days');

  -- Execute purge function
  v_deleted := public.purge_old_location_history();
  ASSERT v_deleted >= 1, 'Purge function should have deleted at least 1 record';

  -- Verify old record is gone
  SELECT COUNT(*) INTO v_remaining
  FROM public.location_history
  WHERE user_id = v_user_a AND recorded_at < (timezone('utc'::text, now()) - INTERVAL '14 days');

  ASSERT v_remaining = 0, 'Records older than 14 days still remain!';

  RAISE NOTICE '✅ CHECK 7 PASSED: purge_old_location_history correctly cleaned records older than 14 days.';
END $$;

ROLLBACK; -- Rollback test transaction to keep database clean

