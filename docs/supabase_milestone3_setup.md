# Supabase Milestone 3 Setup & Verification Guide

This document contains manual setup instructions and verification procedures for **Milestone 3 — Supabase Cloud Data Foundation**.

---

## 1. Manual Setup Instructions (Supabase Dashboard)

1. Log into your [Supabase Dashboard](https://supabase.com/dashboard).
2. Select your TurfScore project.
3. Open the **SQL Editor** from the left navigation sidebar.
4. Click **New Query**.
5. Copy the contents of [`supabase/migrations/20260825_milestone3_cloud_foundation.sql`](file:///Users/lavanyakarthick/Documents/Circket_App/supabase/migrations/20260825_milestone3_cloud_foundation.sql).
6. Paste the query into the SQL Editor and click **Run**.
7. Confirm that all four tables are created under the `public` schema:
   - `profiles`
   - `players`
   - `teams`
   - `team_players`

---

## 2. Table Schema Specifications

### `profiles`
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `id` | `UUID` | `PRIMARY KEY`, `REFERENCES auth.users(id)` | Maps directly to authenticated user ID |
| `display_name` | `TEXT` | `NOT NULL` | User's display name |
| `avatar_url` | `TEXT` | `NULLABLE` | URL for profile picture |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Timestamp of creation |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Auto-updating timestamp |

### `players`
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `id` | `UUID` | `PRIMARY KEY DEFAULT gen_random_uuid()` | Unique player identifier |
| `display_name` | `TEXT` | `NOT NULL` | Player's display name |
| `phone_normalized` | `TEXT` | `NULLABLE` | Optional phone number in E.164 format |
| `owner_user_id` | `UUID` | `NULLABLE`, `REFERENCES profiles(id)` | User ID if player is claimed by a registered user |
| `created_by_user_id` | `UUID` | `NULLABLE`, `REFERENCES profiles(id)` | User ID of the creator (e.g. captain) |
| `role` | `TEXT` | `NOT NULL DEFAULT 'allRounder'` | Player role |
| `batting_style` | `TEXT` | `NOT NULL DEFAULT 'notSet'` | Batting style |
| `bowling_style` | `TEXT` | `NOT NULL DEFAULT 'notSet'` | Bowling style |
| `jersey_number` | `TEXT` | `NULLABLE` | Jersey number |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Auto-updating timestamp |

### `teams`
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `id` | `UUID` | `PRIMARY KEY DEFAULT gen_random_uuid()` | Unique team identifier |
| `name` | `TEXT` | `NOT NULL` | Full team name |
| `short_name` | `TEXT` | `NOT NULL` | Short abbreviation (e.g., "CSK") |
| `logo_url` | `TEXT` | `NULLABLE` | Team crest/logo URL |
| `city` | `TEXT` | `NULLABLE` | Home city |
| `color` | `TEXT` | `NULLABLE` | Hex color code |
| `default_captain_id` | `UUID` | `NULLABLE`, `REFERENCES players(id)` | Default team captain |
| `created_by_user_id` | `UUID` | `NULLABLE`, `REFERENCES profiles(id)` | Team creator |
| `created_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Creation timestamp |
| `updated_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Auto-updating timestamp |

### `team_players`
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `team_id` | `UUID` | `FK REFERENCES teams(id)` | Parent team |
| `player_id` | `UUID` | `FK REFERENCES players(id)` | Associated player |
| `is_captain` | `BOOLEAN` | `NOT NULL DEFAULT FALSE` | Captain flag for this team |
| `role` | `TEXT` | `NOT NULL DEFAULT 'allRounder'` | Player's role in this team |
| `joined_at` | `TIMESTAMPTZ` | `NOT NULL DEFAULT NOW()` | Date joined |
| `is_active` | `BOOLEAN` | `NOT NULL DEFAULT TRUE` | Membership status |
| **PRIMARY KEY** | (`team_id`, `player_id`) | | Composite key |

---

## 3. Manual Verification Checklist

| Test Scenario | Steps to Verify in Supabase Dashboard | Expected Behavior |
| :--- | :--- | :--- |
| **1. Authenticated User Profile Creation** | Insert row into `profiles` with `id = auth.uid()` | Success. `id` matches logged-in user. |
| **2. Profile Retrieval** | Query `SELECT * FROM profiles WHERE id = auth.uid()` | Profile row returned with display name and avatar URL. |
| **3. Player Creation** | Insert row into `players` with `display_name = 'Karthick'` | Player created with `gen_random_uuid()`. |
| **4. Player Without Phone Number** | Insert row into `players` leaving `phone_normalized` NULL | Player record successfully created with NULL phone number. |
| **5. Team Creation** | Insert row into `teams` with `name = 'Royal Strikers'`, `short_name = 'RS'` | Team record created. |
| **6. Player Belongs to Multiple Teams** | Insert `(team_id_1, player_id)` and `(team_id_2, player_id)` into `team_players` | Both membership records successfully inserted. |
| **7. Captain Designation** | Insert `(team_id, player_id, is_captain = true)` into `team_players` | Player is set as captain of the team. |
| **8. Unauthorized DB Operations Blocked** | Attempt updating another user's profile where `id != auth.uid()` | Operation rejected by RLS policy. |
