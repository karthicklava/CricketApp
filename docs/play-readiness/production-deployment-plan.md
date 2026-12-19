# TurfScore first release deployment preparation

Prepared 18 December 2026 and updated 19 December 2026. Production deployment, production deletions, billing changes and Play submission require separate owner approval.

## Sources and targets

- Code branch: develop, with verified staging changes.
- Firebase production: `turfscore-d4c04`.
- Supabase production: `qhrelkrwaqubekbluqlv` (TurfScore). Staging: `amrriiqkqbrqcqfkrexx`.
- Public policy: https://karthicklava.github.io/turfscore-support/privacy/
- Public deletion request: https://karthicklava.github.io/turfscore-support/delete-account/
- Proposed secure production form: https://turfscore-d4c04.web.app/delete-account/ (not yet deployed).
- Staging secure form: https://phoneauthtest-2cc31.web.app/delete-account/.

## Read-only production preflight

Catalog and configuration checks completed on 18 December. The production project has the historical-player and delivery-tombstone tables and current Firebase UID/profile RPCs. The eight named legacy write policies are absent. The identity and participant scorecard RPCs exist. The deletion queue, UID suppression fence, request RPC and player `identity_privacy` column are absent. Cron is absent and Vault is installed. Supabase migration ledger is absent, so determine applied state through catalog checks and use targeted reviewed SQL rather than blindly replaying every migration. The only deployed production Edge Function listed was `push-notifications`.

Production and staging differ in schema. Staging has `match_players.id` and `players.identity_privacy`. Production instead has `match_players.is_playing`, `matches.batting_first_team_id` and `matches.match_date`, and `innings.started_at` and `innings.completed_at`. Production uses RESTRICT foreign keys on several scoring references where staging uses CASCADE. Production innings and match player team links use SET NULL where staging uses CASCADE. Staging has additional foreign keys on match captain, wicketkeeper and losing-team IDs. Keep production relationships intact. A schema-only export of the actual production database was rehearsed in a network-disabled PostgreSQL 17 container on 18–19 December. The full ordered migration set and synthetic deletion tests passed after the canonical-index compatibility migration. No production customer data was copied. The production-only global phone index was detected by a failed fixture insert; migration 20261218121000 removes only that verified legacy index after validating the active canonical-per-profile unique index. The production read-only duplicate canonical check returned zero. Registered-player lookup, historical reconciliation and guest profile RPCs exist.

Production secret name check: FCM project ID, client email, private key and push webhook secret are present. Credential values and current validity were not inspected. Firebase Admin project ID, service account JSON, deletion worker secret and browser origin allowlist are missing. Production Firebase Hosting has a default site but no Web app registration. No production credentials or data were modified.

## Required work before enabling deletion

1. Firebase-only identity deletion is implemented by migration 20261218120000 and applied to staging. The verified UID is queued even without a profile, the worker leaves unrelated guest players alone, and the profile write trigger serializes provisioning with deletion. Synthetic no-profile deletion, retries, and two real PostgreSQL concurrency races passed. The first live staging browser attempt exposed a 503 for a verified UID with an existing deletion marker and no profile. Migration 20261219100000 permits fresh verified cleanup requests in this state while preserving the profile-provisioning fence. The retry regression passed on the exact production schema and the migration was applied to staging. The live staging OTP retry completed on 19 December at 10:15 IST (receipt 7b2862f2-76a7-4318-8586-81fda2bc1c48). The worker marked the job completed and cleared its UID. Aggregate counts remained 5 profiles, 29 players, 16 matches and 243 deliveries, with 5 completed jobs and zero pending jobs. Verify incorrect OTP and expired sessions as part of the release smoke test.
2. Completed the schema-only production rehearsal with all 19 candidate migrations and the full synthetic deletion test suite. Verified shared match retention under the actual production RESTRICT foreign keys, scorecard references for a deleted captain/wicketkeeper/batter/bowler, profile-free deletion, service-role-only cleanup, canonical uniqueness, stale identity suppression, and both directions of concurrent profile setup/deletion. Delivery-position, historical recovery, participant history, 477 Flutter and 4 Edge Function tests passed. Production delivery recovery records were not modified.
3. Review the exact production migration set. Required ordered candidate files from `20261206010000_account_deletion_match_disposition.sql` through `20261206024000_participant_live_scorecard_read.sql`, followed by `20261208100000_player_privacy_modes.sql` then `20261218120000_delete_firebase_only_identity.sql` then `20261218121000_align_canonical_player_uniqueness.sql` and `20261219100000_retry_verified_deleted_identity.sql` (19 candidate migrations total). Validate dependencies and grants before each migration. The production baseline must also have the registered player lookup and guest reconciliation behavior used in staging. Keep legacy-write-policy removal applied. Use an approved backup/recovery procedure and transaction boundaries. Run `deletion-preflight.sql` against the resulting schema and compare it to the production preflight. Do not drop or weaken foreign keys or RLS to make migration scripts pass.

## Configuration after production approval

- Create a production Firebase service account with Firebase Authentication administration rights sufficient to verify tokens and manage user claims/deletions. Store its full JSON only in Supabase production Edge Function Secrets. Set `FIREBASE_PROJECT_ID` to the production Firebase project. Recheck the previously rotated FCM credentials in the appropriate environments; keep FCM and Auth permissions separate where possible.
- Generate a high-entropy `ACCOUNT_DELETION_WORKER_SECRET` in a secure environment and configure the same value in Supabase Vault. Confirm the production Vault project URL and public client key are set. Set `ACCOUNT_DELETION_ALLOWED_ORIGINS` to the exact approved production Hosting HTTPS origin.
- Register a production Firebase Web app, configure authorized domains, and use the public Web SDK configuration in the ignored Hosting config file. Retain reCAPTCHA, use in-memory auth, verify the Firebase project ID and Supabase production endpoint. Build the static form with `staging: false`.
- Deploy only the required Edge Functions to the explicitly selected production project after migration review: account-deletion and firebase-role-claim. Both must verify Firebase tokens themselves. Confirm existing push delivery and identity RPCs work. If sync-user-identity is needed by a production caller, verify its explicit origin allowlist and deploy only after review.
- Adapt the staging Cron SQL to use production-only Vault secret names, create the scheduler, and confirm runs and retry behavior. Do not use staging secret values or change production sync queues.
- Deploy only Firebase Hosting to `turfscore-d4c04`; verify the site over HTTPS. Update the public policy deletion page to link to the verified production OTP form after backend cleanup verification. Keep the support address accessible for people unable to access their phone.

## Release verification

- Staging web deletion succeeded for a disposable existing test account. The worker completed in 36 seconds, removed the profile and cleared the job's UID. The user confirmed the mobile app correctly returned to Welcome on 5554 after installing the remote-session fix. 477 Flutter tests and 4 deletion-worker/CORS tests passed. Production user deletion remains untested and unauthorized.
- Test production with approved synthetic accounts only, including OTP, role claim, in-app/web deletion, worker completion, cross-device stale-session sign-out, re-registration, shared scorecard access, guest backup/restore and notifications.
- Owner upload key and Play App Signing setup, signed AAB, merged manifest, 16 KB checks, analytics/network verification, reviewer access and Data Safety/target audience declarations remain separate release gates. See release-signing.md, reviewer-access.md, data-safety.md and publishing.md. Public pages are already accessible; test the remaining email-assisted identity recovery procedure and document operational handling.
- Merge develop into main and tag the first release once all release gates are met.

## Rehearsal evidence and reproducibility

The actual production public schema was exported with the Supabase schema-only dump command into a restricted temporary file outside the repository. The export contained 13 table definitions and zero data COPY or INSERT statements. It was restored into a fresh disposable PostgreSQL 17.12 container with `--network none`. Apply the 19 candidate migration files in chronological order inside a fresh database named `turfscore_rehearsal`, then run:

```sh
node supabase/tests/account_deletion_disposition.cjs turfscore-deletion-rehearsal-20261218
```

The test runner rejects a remotely connected container and checks that the schema-only database has no profiles before loading synthetic fixtures. Normal PGlite mode remains available via the same command without a container argument. The real PostgreSQL mode verifies the UID-specific advisory lock in both transaction orders. Do not reuse a production or staging database as a test target.

Staging migration/grant checks verified that anonymous and authenticated clients cannot call deletion request or cleanup RPCs, the trusted service role may call the request and wrapper cleanup functions, and the prior profile cleanup helper cannot be invoked directly by the service role. The canonical unique index remains present. Production migrations remain unapplied.
