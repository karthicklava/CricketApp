# TurfScore account deletion dependency audit

## Scope and evidence

Production catalog inspection on 5 December 2026 covered public table columns, public-schema foreign keys, and the storage bucket count. See production-foreign-keys.md and deletion-preflight.sql. Existing production checks confirmed 21 authenticated policies on the eight core tables, including four participant SELECT policies. No customer records were read. Firebase provider retention settings, downstream exports, staging parity, independent offline copies and backup expiry still require verification.

## Data disposition

| Data | Dependency and required disposition |
|---|---|
| Firebase account, sessions and Supabase profile | Verify a fresh phone login. Fence the UID on the server before mutating identity. Resolve the profile from the verified subject. Revoke sessions and delete the Firebase identity through a durable retryable job. A profile soft delete alone leaves identifiers. |
| Player identity and aliases | Clear identity links on both ends, including historical_player_links.verified_phone. For eligible retained scorecards, preserve the recorded player name and stable ID, but remove phone, profile links, preferences and jersey details. The name is available to authorized scorecard participants through the scorecard directory RPC; the detached player row is not generally searchable. Delete unreferenced personal rows after reconciling dependencies. created_by_profile_id means authorship and can refer to someone else's player record. |
| Completed shared scorecards | Eligibility requires at least one other verified playing participant. Preserve necessary match, innings, delivery and participation IDs. Remove active ownership for archived matches and enforce read-only status across writes and restore. Scrub free text and personal device IDs; retain the historical player name only to keep an eligible shared scorecard understandable and preserve match history. This name is personal data and must be disclosed as retained. Retain the scorecard while needed for shared history and statistics, with no automatic 12-month expiry. |
| Scorer-owned private matches and drafts | Remove after verifying eligibility and ownership. Deleting a match cascades to deliveries, innings, participants and undo tombstones. Remove incomplete scorer-owned matches. |
| Privately owned teams | Remove private rosters and teams when safe. Matches restrict deletion of either participating team. Keep only anonymized team references required for retained scores. |
| Captains, keepers and opening players | Preserve necessary match-specific role references to neutral player IDs. Several captain, keeper and opener columns have no corresponding player foreign key. Inspect them explicitly. |
| Notifications and settings | Profile deletion cascades to recipient notifications, device registrations and preferences. Inspect other recipients' notification text, references and JSON for copies. |
| Device-local records | Drift stores phone, squad and award name snapshots, setup drafts, match state, audit payloads and queued writes. Use ScoringStoreScope's UID binding and pause hook. Account-only erasure must include SQLite sidecars and preferences and respect the legacy database binding. Preserve unrelated guest data and isolate already-backed-up guest sources against replay. |
| Analytics, diagnostics and storage | Check Analytics profile IDs and app events, Crashlytics errors and logs, FCM tokens and Firebase installation IDs. Determine provider deletion support and configured retention before making promises. Production had zero Supabase storage buckets. Team logo URLs and local personalization still need inspection. |

## Stale identities and offline scorers

The post-deletion migration changes the claim RPC so it returns only history links already verified for the current profile and Firebase-verified phone; it no longer claims unlinked players by phone. The profile-setup lookup RPC returns no prior profile by phone. While deletion is pending, the durable job fences the UID. After completion, the internal identity fence stores a SHA-256 digest of the Firebase UID for 24 hours to reject already-issued tokens; the completed job clears the raw UID. The marker table is inaccessible to client roles and the worker purges expired markers. New registration creates a new Firebase UID and profile without automatically linking deleted history.

Offline scorers can keep independent records outside TurfScore's control. Those records cannot be remotely erased. The current protections prevent automatic restoration of deleted cloud identity through phone matching; they cannot prevent another scorer from later submitting an offline copy as an ordinary guest record. Such a record has no authenticated link to the deleted account unless the new owner completes a valid, fresh identity association. Keep this limitation visible in the deletion and privacy pages.

## Cross-service completion

The implementation requires Firebase token verification with revocation checking, a phone sign-in provider, a recent `auth_time` (five minutes), and the verified UID from the token. It writes an idempotent Supabase deletion job, cleans database data under a write fence, then revokes refresh tokens and deletes the Firebase Auth user through the Edge Function worker. The worker finalizes the job only after both database cleanup and Firebase deletion succeed; retries resume durable stages. The app signs out locally after the request is accepted and clearly says that acceptance is not completion. A provider-side deletion job does not itself erase Analytics/Crashlytics data already transmitted.

## Open decisions

Acknowledge emailed requests within three business days and target completion within 30 calendar days or sooner where required. The owner approved retaining match-time names on eligible shared completed scorecards, with no fixed automatic expiry; private/incomplete matches and completed matches without another verified participant are removed. The name-retention migration (20261206023000) is applied to the owner-designated staging Supabase project. Synthetic SQL/function tests and an owner-reported staging app deletion flow passed. The public deletion and privacy pages remain source files and are not published. Before publication, the responsible legal developer identity and provider telemetry retention settings remain to be confirmed. Production deletion deployment and verification require separate approval.
