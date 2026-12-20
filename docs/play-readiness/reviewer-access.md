# Google Play Reviewer Access Guide (`+91` India Only)

TurfScore lets users score matches locally via **Continue as Guest**, while account features require **Firebase Phone Authentication** (`+91` India only):
- Cloud backup and multi-device restore (`GuestBackupService`, `CloudRestoreService`)
- `Add Myself` and registered player lookup when building team squads
- Notification feed and notification preferences (`PushNotificationService`)
- Synced career statistics and match history across devices
- In-app account deletion and sign-out

Because Google Play reviewers cannot access a personal SMS inbox, follow this guide to provision a **reusable Firebase Phone Auth test number** with **pre-seeded Supabase sample data** and verify it on a fresh Play-installed build.

> **Production account and sample data verified on 20 December 2026.** The owner approved the dedicated test account and one-time production fixture. Firebase confirmed the active authenticated identity; the transaction preserved all pre-existing rows and the authenticated RLS checks passed. Final device screen confirmation is pending. Keep the fixed OTP in the restricted Play Console Sign-in details only. Do not rerun the production fixture without reviewing the outcome and obtaining approval.

---

## 1. Configure a Fictional `+91` Test Phone Number in Firebase

1. Open **Firebase Console** → production project `turfscore-d4c04` → **Authentication** → **Sign-in method** → **Phone**.
2. Expand **Phone numbers for testing**.
3. Add a dedicated, unused fictional `+91` number and a fixed 6-digit verification code. Confirm the number is not assigned to a real person; never use the owner's or a player's number. Keep the number and code restricted to Play Console App access and rotate the code if it is exposed.
4. Click **Add** and **Save**.

> **Note on `+91` input handling:** `PhoneLoginScreen` displays `+91` as the country code. `AuthRepository.normalizePhoneNumber` accepts the 10-digit national number, its country-code-prefixed form, or a pasted `+91` number.

---

## 2. Pre-Create the Reviewer Account & Verify Custom Claims

Sign in once before Play submission so the reviewer account has a Firebase identity, custom `{ role: 'authenticated' }` claim, Supabase `profiles` row, and canonical `players` row:

1. For final reviewer access, launch the app connected to the production Firebase + Supabase configuration. Staging validation does not provision production reviewer access.
2. Tap **Continue with Mobile Number**.
3. Enter the dedicated fictional test number configured in Firebase and the corresponding configured test code. Do not use a real person's number or publish the code in this guide.
4. Complete **Profile Setup** once (for example, name `TurfScore Reviewer`, role `All-Rounder`).
5. The deployed production `firebase-role-claim` Edge Function verifies the current Firebase phone identity and deletion fence before assigning the authenticated role. The app refreshes the Firebase token before calling authenticated Supabase APIs. Verify sign-in with the dedicated reviewer account on the Play-distributed app. Do not put a Firebase service-account file in the repository or in Play Console. If an already-existing test account lacks the claim, the owner must repair it with a trusted admin workflow outside the app.

---

## 3. Seed Reusable Sample Data in Supabase

1. Open **Supabase Dashboard → SQL Editor → New Query** for the isolated staging project first.
2. Open [`docs/play-readiness/reviewer-sample-data.sql`](reviewer-sample-data.sql).
3. Update `v_reviewer_phone` at the top of the script to match the dedicated fictional `+91` test number configured for the same Firebase environment. The script intentionally fails until this value is entered.
4. Review the script and run it only in staging. It writes teams, players, matches, innings, deliveries and notifications. Do not run it against production until the owner separately approves seeding the dedicated synthetic reviewer account there.

This idempotent script populates:
- **2 Teams**: `Turf Hawks` (with the reviewer as captain) and `Metro Strikers`
- **6 Players** across both teams
- **1 Completed Match** (`Turf Hawks won by 6 runs`, 12 deliveries) giving the reviewer **13\* (4b, 1x4, 1x6)** batting and **1.0-0-11-1** bowling in **My Statistics**
- **1 Draft Match** (`Evening Turf Practice T10`) so reviewers can test match launch/scoring immediately
- **At least 2 Unread Notifications** so the notification bell badge and feed are non-empty (the production team membership trigger also generated an additional notification).

Re-running `reviewer-sample-data.sql` upserts deterministic sample records. Treat it as a data-mutating fixture, not a read-only script.

---

## 4. Play Console → App access Instructions (Prepare after production provisioning)

In **Google Play Console → Policy and programs → App content → App access**:

1. Select **All or some functionality is restricted**.
2. Add a sign-in credential entry:
   - **Name**: `TurfScore Reviewer (+91 Test Account)`
   - **Phone / Username**: `<dedicated fictional +91 test number>`
   - **Password / Verification code**: `<the configured six-digit Firebase test code>`
   - **Any other instructions**:
     ```text
     TurfScore offers offline Guest scoring ("Continue as Guest" on the Welcome screen) without sign-in, and cloud-synced account features via Firebase Phone sign-in (+91 India).

     To review authenticated features (Cloud Backup/Restore, My Statistics, Add Myself to teams, Push Notification feed/preferences, and Account Management):
     1. On the Welcome screen, tap "Continue with Mobile Number".
     2. Keep the country code set to +91 (India) and enter the dedicated 10-digit test number from this Play Console entry.
     3. Tap "Continue".
     4. On the verification screen, enter the configured six-digit Firebase test code.
     5. Tap "Verify & Continue". After the dedicated reviewer account and synthetic production sample data have been provisioned, its sample teams, completed scorecard, statistics, and notifications will sync automatically.

     Note: This is a dedicated synthetic reviewer account. If you complete "Delete Account", sign in again with the same Firebase test phone and code to create a fresh identity, complete Profile Setup, then restore the sample data by rerunning the reviewed fixture script. Deleted match history is not automatically restored.
     ```

---

## 5. Fresh Play-Installed Build Verification Checklist

Before submitting to Production, verify on an **Internal Testing** track build installed **directly from Google Play** (not `flutter run` or side-loaded APK):

1. Configure release signing ([release-signing.md](release-signing.md)) and register both your **Play App Signing** and **Upload Key** SHA-1 / SHA-256 fingerprints in Firebase Console (`turfscore-d4c04` → `com.cric.turf_score`), then update `mobile/android/app/google-services.json`.
2. Uninstall any previous debug/local TurfScore build from the test Android device.
3. Install the signed `.aab` release from **Play Console → Internal testing**.
4. Test **Guest flow**:
   - Tap **Continue as Guest** → verify team creation and scoring work offline without login.
5. Test **Reviewer Sign-In flow** (using a phone **without** your personal SIM / SMS inbox):
   - Either tap **Sign In to Back Up** from Guest Profile or restart/clear data and tap **Continue with Mobile Number**.
   - Enter the dedicated fictional `+91` test number and configured test code from the restricted Play Console credential entry.
   - Confirm login lands directly on Home (skipping Profile Setup).
   - Confirm **Teams**, **Matches** (completed & draft), **Profile → My Statistics** (`13` runs, `1` wicket), and **Notifications** restore cleanly. The production authenticated RLS and delivery queries returned these exact values; verify the device UI after refreshing or reopening.
   - Test **Teams → Add Players → Add Myself** and **Notification Settings**.
   - Confirm **Sign Out** returns cleanly to `/welcome`.

6. Test the deletion path with the synthetic reviewer account if required by the review. After deletion, use the configured Firebase test number again to create a new Firebase UID and profile; this does not reclaim the deleted account's history. Re-seed only the synthetic fixture for that new profile. Never use a real user's account for this test. Production deletion must not be enabled until the production worker and migrations are separately approved and verified.

## Production reviewer verification — 20 December 2026

The owner created the dedicated fictional phone-auth profile on the Play-installed app. Firebase Admin confirmed it is active, has the authenticated role and owns the configured phone number. The production schema rehearsal exposed a UUID/text difference in delivery innings references; the fixture now declares those variables using the actual column type and rejects fixture identifiers associated with unrelated records. The seed was tested twice on a network-disabled production-schema database and the complete guarded first-run transaction was separately rehearsed with an unrelated synthetic profile. The initial production attempt rolled back on a wrapper syntax error; after correction and local rehearsal the approved transaction committed, verified all pre-existing row digests remained identical, and created only reviewer sample records. Authenticated RLS reads returned one reviewer profile, zero unrelated profiles, two teams, six players, one completed match, one draft, two innings, 12 deliveries and three notifications. Delivery aggregates returned 13 runs off four balls and a wicket for 11 runs. The physical device was disconnected at the final check, so verify the synced sample screens before completing the declaration. No real account data was changed.
