# Onboarding change inventory

Paths are relative to the repository root. These changes are local. The age SQL was a draft, previously rolled back on staging. No rollback SQL should run against production. The isolated staging age-role-test still exists and is no longer called by this build. Retire it separately after confirming no test clients depend on it.

## Modified

- mobile/lib/main.dart
- mobile/lib/core/auth/auth_notifier.dart
- mobile/lib/core/auth/firebase_role_claim_service.dart
- mobile/lib/core/config/env_config.dart
- mobile/lib/core/services/crashlytics_service.dart
- mobile/lib/core/services/push_notification_service.dart
- mobile/lib/presentation/teams/add_players_screen.dart
- mobile/android/app/build.gradle.kts
- mobile/test/core/auth/firebase_role_claim_service_test.dart
- mobile/test/core/services/telemetry_compliance_test.dart
- mobile/test/milestone_1_foundation_test.dart
- mobile/test/presentation/add_players_screen_defaults_test.dart
- functions/index.js
- supabase/functions/firebase-role-claim/role_claim.ts
- supabase/functions/firebase-role-claim/index_test.ts
- supabase/functions/sync-user-identity/index.ts
- docs/play-readiness/public/privacy/index.html
- docs/play-readiness/public/terms/index.html
- docs/play-readiness/public/delete-account/index.html
- docs/play-readiness/data-safety.md
- docs/play-readiness/advertising-id-and-data-safety.md
- docs/play-readiness/publishing.md

## Removed local drafts

- mobile/lib/core/auth/age_gate.dart
- mobile/test/age_gate_test.dart
- supabase/functions/firebase-role-claim/age.ts
- supabase/functions/firebase-role-claim/age_test.ts
- supabase/migrations/20261207000100_adult_access.sql

## Added

- docs/play-readiness/onboarding-review.md

The old denial existed only in widget state. No preference, router, Riverpod, queue, scoring, restore, guest database or historical data migration is required. Do not reinstate direct directory fallbacks. Keep native collection defaults off. Verify previously persisted SDK settings and registration tokens on upgrades. Verify real OTP, backup, restore and deletion on isolated accounts before release.
