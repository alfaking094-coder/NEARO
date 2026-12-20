# Private Family Locator: Production Release & Setup Guide

This guide covers building the signed Android release APK (no Google Play Store required), configuring Mumbai Supabase without Firebase, configuring Geoapify + MapLibre API keys safely, and executing the field test plan.

---

## 1. Keystore Generation & Android Signing

### Step 1.1: Generate Production Keystore
Open a terminal in the root project folder and run:

```bash
keytool -genkey -v -keystore android/upload-keystore.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
*You will be prompted to enter a password and basic identifying information.*

### Step 1.2: Extract SHA-1 Fingerprint (Optional App Signing Verification)
Run the following command to inspect your signing certificate **SHA1** string:

```bash
keytool -list -v -keystore android/upload-keystore.jks -alias upload
```
*Example output:*
`Certificate fingerprints: SHA1: 2B:58:3C:94:...:AA:E1`

### Step 1.3: Configure `android/key.properties`
Copy `android/key.properties.example` to `android/key.properties`:

```properties
storePassword=YourKeystorePassword
keyPassword=YourKeyPassword
keyAlias=upload
storeFile=../upload-keystore.jks
```
*(This file is already ignored in `.gitignore` to prevent secret leakage).*

---

## 2. Geoapify + MapLibre API Key Setup & Security Restrictions

1. Log in to **[Geoapify MyProjects](https://myprojects.geoapify.com/)** and create an API key.
2. Restrict the key strictly to the APIs used by the app (`Map Tiles`, `Geocoding`, `Routing`, `Places`) and configure daily quota alerts.
3. Add your runtime keys to your local gitignored `.env` file (copied from `.env.example`):
```properties
SUPABASE_URL=https://your-mumbai-project-ref.supabase.co
SUPABASE_ANON_KEY=your-supabase-anon-or-publishable-key
GEOAPIFY_API_KEY=your-restricted-geoapify-api-key
```
*(Important: Any key compiled into a client APK via `--dart-define` can be extracted via APK decompilation tools. For production, proxy Geoapify REST calls through a Supabase Edge Function holding the key server-side in Supabase Secrets.)*

---

## 3. Supabase Deployment Order (Zero Firebase)

### Step 3.1: Create Project
1. Log in to **[Supabase](https://supabase.com/)** and click **New Project**.
2. Select the region geographically closest to your family members (minimizes realtime latency).

### Step 3.2: Run Database Schema
1. In the Supabase Dashboard, click **SQL Editor**.
2. Copy and paste the entire contents of [`sql/schema.sql`](../sql/schema.sql) and click **Run**.
   - This creates all 8 tables, indexes, triggers, `is_family_member()` security-definer helpers, RLS policies, atomic RPCs (`create_family`, `join_family`, `leave_family`, `resolve_sos_alert`), realtime publications, and pg_cron retention.

### Step 3.3: Verify Security Isolation
1. In SQL Editor, open a new query and paste the contents of [`sql/tests_rls.sql`](../sql/tests_rls.sql) and click **Run**.
2. Confirm that all 7 checks pass, verifying:
   - Anonymous access is 100% blocked.
   - Max 4 members limit is strictly enforced (5th member rejected).
   - Cross-family reads return 0 rows.
   - Mutations on peer locations are blocked.

### Step 3.4: Retrieve API Credentials
1. Go to **Project Settings -> API**.
2. Copy:
   - **Project URL** (`https://xyzcompany.supabase.co`)
   - **Project API Keys -> `anon` `public`** (NEVER use `service_role`).

---

## 4. Build Signed Release APK

Run the Flutter build command passing your Mumbai Supabase + Geoapify keys via `--dart-define-from-file=.env`:

```bash
flutter build apk --release --dart-define-from-file=.env
```
Or pass them inline:
```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL="https://your-mumbai-project-ref.supabase.co" \
  --dart-define=SUPABASE_ANON_KEY="your-anon-key" \
  --dart-define=GEOAPIFY_API_KEY="your-geoapify-api-key"
```

The compiled, signed release APK will be located at:
```
build/app/outputs/flutter-apk/app-release.apk
```

---

## 5. Direct Sideloading & Phone Distribution

1. Send `app-release.apk` directly to all 4 family members via USB cable, Google Drive, Telegram, or WhatsApp.
2. On each Android device:
   - Tap the APK file to install.
   - If prompted: **"Install unknown apps" -> Allow from this source**.
3. Launch the app.

---

## 6. Two-Phone Field Test Plan (Walk Outside with Screen Off)

### Test 1: Family Pairing & Limit Enforcement
1. **Phone A (Admin)**:
   - Create account: *Alice*
   - Tap "Create Family" -> enter *"Smith Family"*.
   - Note the generated 6-character code (e.g., `8K2P9X`).
2. **Phone B (Member)**:
   - Create account: *Bob*
   - Tap "Join with Code" -> enter `8K2P9X`.
   - Verify: Phone A and Phone B both show each other in the family list.

### Test 2: Background Permissions & Battery Optimization
1. On both phones:
   - Complete the **Location Setup** wizard (`/tracking/permissions`).
   - Grant **Allow all the time** background location.
   - Tap **View OEM Battery Guide** and apply the manufacturer-specific settings (Disable battery saver / enable autostart).
   - Tap **Start Background Tracking**. Confirm persistent notification appears: *"Family Location Sharing Active"*.

### Test 3: Outdoor Motion & Screen-Off Tracking
1. Lock both phones (screen completely off). Put them in your pocket.
2. Take a 5-minute walk outside.
3. Observe adaptive behavior:
   - **Moving ($> 1\,\text{m/s}$)**: GPS streams updates every ~5 seconds.
   - **Stationary**: Battery saver mode relaxes updates to ~60 seconds.
4. Unlock Phone A and verify Phone B's pin tracked the exact path with updated speed and battery telemetry.

### Test 4: Offline Queue & Sync Resilience
1. On Phone B, enable **Airplane Mode** (kill all network connections).
2. Walk 100 meters.
3. Open Phone B: Note the amber **"Offline Mode • X locations queued locally"** banner.
4. Disable **Airplane Mode**.
5. Within 15–30 seconds, verify the offline SQLite queue automatically uploads all buffered points to Supabase.

### Test 5: SOS Panic Button & Navigation Deep Link
1. On Phone B: Press and hold the red **SOS Panic Button** for 2 full seconds until heavy vibration fires.
2. Look at Phone A:
   - The screen immediately transitions to the high-contrast **🚨 EMERGENCY SOS RECEIVED** overlay with audio/haptic pulse.
   - Tap **Navigate to Member (Google Maps)**: Confirms Google Maps opens with turn-by-turn driving directions to Phone B's exact coordinates.
3. On Phone B: Tap **"I Am Safe • Resolve Emergency"**.
4. Verify Phone A automatically clears the emergency overlay in real time.

