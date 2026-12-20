# Phase 1: Supabase Database Architecture & Security Guide

## Overview
This database schema is engineered specifically for a private 4-member family location-sharing mobile application. It enforces zero-trust data access via PostgreSQL Row-Level Security (RLS), Realtime publication, and automated 14-day location history retention.

---

## 1. Tables Summary

| Table | Primary Key | Description | Realtime Enabled |
| :--- | :--- | :--- | :---: |
| `families` | `id` (UUID) | Stores family groups with unique 6-character alphanumeric invite codes. | No |
| `family_members` | `(family_id, user_id)` | Maps users to their family and role (`admin` or `member`). Constrained to 1 family per user. | No |
| `profiles` | `id` (UUID $\to$ `auth.users`) | User profile (name, phone model, avatar, status label). Automatically created via trigger. | **Yes** |
| `latest_location` | `user_id` (UUID $\to$ `auth.users`) | Upserted current coordinates, speed, heading, and accuracy for live map pins. | **Yes** |
| `location_history` | `id` (BIGSERIAL) | High-resolution breadcrumbs indexed on `(user_id, recorded_at DESC)`. Retained for 14 days. | No |
| `device_status` | `user_id` (UUID $\to$ `auth.users`) | Battery %, charging state, network mode, and sharing pause toggle. | **Yes** |
| `sos_alerts` | `id` (UUID) | High-priority panic button alerts with active state and resolved timestamp. | **Yes** |
| `push_tokens` | `(user_id, token)` | Firebase Cloud Messaging (FCM) device push tokens. | No |

---

## 2. Row Level Security (RLS) Model

Strict multi-tenant isolation is enforced at the database level using `SECURITY DEFINER` helper functions to prevent recursive policy evaluations:

1. `is_family_member(target_user_id UUID)`:
   - Returns `TRUE` if `target_user_id = auth.uid()`.
   - Returns `TRUE` if caller and target user share an active family in `family_members`.
   - Returns `FALSE` for any outsider or anonymous visitor.
2. `is_member_of_family(target_family_id UUID)`:
   - Validates that caller is registered under `target_family_id`.
3. `is_family_admin(target_family_id UUID)`:
   - Restricts administrative actions (e.g., family renaming, member management) to the family admin.

### Mutation Guardrails
- **INSERT/UPDATE**: Users can **only** insert and update rows where `user_id = auth.uid()`. Cross-user row tampering is blocked by database constraints and RLS `WITH CHECK` clauses.
- **ANONYMOUS ACCESS**: Every table restricts access to `TO authenticated`. All unauthenticated queries return 0 rows.

---

## 3. Remote Procedure Calls (RPCs)

### `join_family(invite_code_input TEXT) -> JSONB`
- Validates invite code case-insensitively.
- **Concurrency-safe**: Executes `PERFORM ... FOR UPDATE` row lock on `families`.
- **Max 4 members enforcement**: Counts current members; raises SQLSTATE `23514` if member count $\ge 4$.
- Enforces single-family restriction per user.

### `create_family(family_name TEXT) -> JSONB`
- Generates an unambiguous 6-character code (avoiding confusing characters: `0`, `O`, `1`, `I`).
- Inserts family and adds creator as `admin` in a single atomic transaction.

### `leave_family() -> JSONB`
- Safely removes caller. If the admin leaves, promotes the next earliest member. Automatically cleans up empty families.

### `resolve_sos_alert(alert_id UUID) -> JSONB`
- Allows the alert initiator or any family peer to mark an active SOS alert as resolved.

---

## 4. Verification & Testing Checklist

Run `sql/tests_rls.sql` in your Supabase SQL editor to verify all security boundaries:

- [x] **Check 1: Anonymous Access Blocked**: Verified `anon` role queries return 0 rows on all 8 tables.
- [x] **Check 2: Family Creation & Member Onboarding**: Admin creates family, 3 peers join. Total members = 4.
- [x] **Check 3: Max 4 Members Guard**: 5th user attempts to join and is rejected with exception `23514`.
- [x] **Check 4: Outsider Isolation**: Outsider Eve cannot view coordinates, status, or profiles of Alice, Bob, Charlie, or David.
- [x] **Check 5: Intra-Family Peer Visibility**: Family member Bob can view Alice's live coordinates and status.
- [x] **Check 6: Mutation Boundary**: Bob cannot update or overwrite Alice's location (`0 rows affected`).
- [x] **Check 7: pg_cron 14-Day Purge**: Records older than 14 days are cleanly deleted; newer records are retained.

