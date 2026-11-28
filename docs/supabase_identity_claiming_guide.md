# TurfScore Identity, Player Claiming, and Supabase Backend Guide

This guide details the architecture, setup instructions, security policies, and verification steps for **TurfScore User Identity, Player Identity, Supabase Backend, and Historical Statistics Claiming**.

---

## 1. Core Architecture Overview

```
Flutter Application
        |
        v
Firebase Phone Authentication (Sole Auth Provider)
        |
        | Firebase UID + Verified Phone Number
        v
Secure Backend Verification Layer (Supabase Edge Function: sync-user-identity)
        |
        | Verify Firebase Token -> Extract Claims -> Normalize Phone
        v
Supabase PostgreSQL Database
        |
        +----------------------------+
        |                            |
        v                            v
  profiles                       players
(User Account)              (Cricket Participant)
        |                            |
        +------- claim player -------+
                                     |
                                     v
                               Match History
                                     |
                                     v
                                Statistics
```

---

## 2. Phone Number Normalization Standard

Centralized utility: [`PhoneNumberUtil`](file:///Users/lavanyakarthick/Documents/Circket_App/mobile/lib/core/utils/phone_number_util.dart)
- Canonical format: E.164 (`+919876543210`).
- Conversions:
  - `9876543210` -> `+919876543210`
  - `919876543210` -> `+919876543210`
  - `+919876543210` -> `+919876543210`
  - `+91 98765 43210` -> `+919876543210`

---

## 3. Database Schema Summary

### `profiles` (User Accounts)
- `id`: `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
- `firebase_uid`: `TEXT NOT NULL UNIQUE`
- `phone_normalized`: `TEXT NOT NULL UNIQUE`
- `display_name`: `TEXT NULL`
- `created_at`: `TIMESTAMPTZ NOT NULL DEFAULT NOW()`
- `updated_at`: `TIMESTAMPTZ NOT NULL DEFAULT NOW()`

> **Note**: `profiles` does NOT reference `auth.users(id)`. Supabase Auth is not used.

### `players` (Cricket Participants)
- `id`: `UUID PRIMARY KEY DEFAULT gen_random_uuid()`
- `display_name`: `TEXT NOT NULL`
- `phone_normalized`: `TEXT NULL`
- `claimed_by_profile_id`: `UUID NULL REFERENCES profiles(id)`
- `created_by_profile_id`: `UUID NULL REFERENCES profiles(id)`
- `role`: `TEXT NOT NULL DEFAULT 'allRounder'`
- `batting_style`: `TEXT NOT NULL DEFAULT 'notSet'`
- `bowling_style`: `TEXT NOT NULL DEFAULT 'notSet'`
- `jersey_number`: `TEXT NULL`
- `created_at`: `TIMESTAMPTZ NOT NULL DEFAULT NOW()`
- `updated_at`: `TIMESTAMPTZ NOT NULL DEFAULT NOW()`

> **Partial Unique Index**:
> ```sql
> CREATE UNIQUE INDEX idx_players_phone_normalized_unique
>     ON public.players(phone_normalized)
>     WHERE phone_normalized IS NOT NULL;
> ```

---

## 4. Player Claiming Rules Matrix

| Scenario | Database Action | Result |
| :--- | :--- | :--- |
| **New Phone Number** | Create `profile` row. Create new `players` row with `claimed_by_profile_id = profile.id`. | Player created & claimed. |
| **Existing Unclaimed Player** (`claimed_by_profile_id IS NULL`) | Update `players SET claimed_by_profile_id = profile.id`. | Historical matches referencing `player_id` instantly link to the user account. |
| **Already Claimed by Same Profile** | No state mutation. | Idempotent success. |
| **Claimed by Another Profile** | Do NOT update ownership. | Controlled conflict error: `"This mobile number is already associated with another TurfScore player."` |

---

## 5. Verification Checklist

- [x] **TEST 1 — NEW USER**: Creates profile and player without duplicate records.
- [x] **TEST 2 — EXISTING USER**: Idempotently returns existing profile and player.
- [x] **TEST 3 — HISTORICAL CLAIM**: Existing unclaimed player claimed; historical matches preserved under `player_id`.
- [x] **TEST 4 — PLAYER WITHOUT PHONE**: Prevents automatic claiming based on name alone.
- [x] **TEST 5 — DUPLICATE PHONE**: Blocked by PostgreSQL partial unique index.
- [x] **TEST 6 — PHONE FORMAT VARIATIONS**: All input formats normalize to canonical `+91` E.164 format.
- [x] **TEST 7 — ALREADY CLAIMED**: Idempotent response when claimed by same user.
- [x] **TEST 8 — OWNERSHIP CONFLICT**: Controlled conflict returned without overwriting ownership.
- [x] **TEST 9 — APP RESTART**: Restores authenticated session without duplicating records.
- [x] **TEST 10 — GUEST MODE**: Operates locally without forced login or cloud dependency.
- [x] **TEST 11 — OFFLINE SCORING**: Cloud unreachability does not block local SQLite match scoring.
- [x] **TEST 12 — TOKEN SECURITY**: Edge function rejects invalid or malformed tokens.
