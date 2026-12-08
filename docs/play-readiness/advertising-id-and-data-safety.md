# TurfScore – Advertising ID, Telemetry, Privacy & Play Console Compliance Report

---

## 1. Advertising Permissions Audit

### Before Changes (`Aug 24` release / `Dec 6` debug manifests)
Both previous builds merged the following ad-related permissions from `com.google.android.gms:play-services-measurement-api:22.5.0`, `play-services-measurement-sdk-api:22.5.0`, and `play-services-ads-identifier:18.0.0` (transitive dependencies of `firebase_analytics: ^11.0.0`):
- `com.google.android.gms.permission.AD_ID`
- `android.permission.ACCESS_ADSERVICES_AD_ID`
- `android.permission.ACCESS_ADSERVICES_ATTRIBUTION`
- `com.google.android.finsky.permission.BIND_GET_INSTALL_REFERRER_SERVICE`

### After Changes ([`AndroidManifest.xml`](../../mobile/android/app/src/main/AndroidManifest.xml) & [`build.gradle.kts`](../../mobile/android/app/build.gradle.kts))
- Removed via `tools:node="remove"`:
  - `com.google.android.gms.permission.AD_ID`
  - `android.permission.ACCESS_ADSERVICES_AD_ID`
  - `android.permission.ACCESS_ADSERVICES_ATTRIBUTION`
  - `com.google.android.finsky.permission.BIND_GET_INSTALL_REFERRER_SERVICE` (verified unused across entire repo)
- Added native manifest metadata:
  - `google_analytics_adid_collection_enabled = false`
  - `google_analytics_default_allow_ad_personalization_signals = false`
  - `google_analytics_default_allow_ad_storage = false`
  - `google_analytics_default_allow_ad_user_data = false`
  - `firebase_analytics_collection_enabled = false` by default (resolved at Gradle build time from `--dart-define=ENABLE_ANALYTICS=...`; the default is `false`)
- Retained functional permissions:
  - `android.permission.INTERNET`
  - `android.permission.ACCESS_NETWORK_STATE`
  - `android.permission.WAKE_LOCK`
  - `android.permission.POST_NOTIFICATIONS` (merged by `firebase_messaging` for Android 13+)
  - `com.google.android.c2dm.permission.RECEIVE`
  - `com.google.android.providers.gsf.permission.READ_GSERVICES`
  - `com.cric.turf_score.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`

---


## Prior telemetry audit (historical, superseded by current worksheet)

## 2. Analytics & Crashlytics Event / PII Audit

### Key Fixes Applied
1. Wired `CrashlyticsService.initialize()` and non-blocking `AnalyticsService.initialize()` in [`main.dart`](../../mobile/lib/main.dart) with idempotent single-initialization guards (`_initFuture`).
2. Introduced shared [`TelemetrySanitizer`](../../mobile/lib/core/services/telemetry_sanitizer.dart) to redact Bearer tokens, JWTs, API keys/headers, emails, phone numbers, UUIDs, and key-value PII (`firebase_uid`, `profile_id`, `player_id`, `otp`, `display_name`, etc.) from all Analytics parameters and Crashlytics exception strings/reasons.
3. Stripped `team_id` / `match_id` from Analytics parameters and **prohibited** attaching `profile_id` or `firebase_uid` to `FirebaseAnalytics.setUserId` or `FirebaseCrashlytics.setUserIdentifier`.
4. Connected `ENABLE_ANALYTICS` directly to Gradle `manifestPlaceholders["enableFirebaseAnalytics"]` so setting `--dart-define=ENABLE_ANALYTICS=false` disables native Android `AppMeasurement` before `FirebaseInitProvider` runs.
5. Separated Crashlytics environments (`shouldCollectReports = !kDebugMode`) so debug development never pollutes production Crashlytics, while stripping `informationCollector` from `FlutterErrorDetails` so UI form inputs (e.g., phone fields) cannot leak in widget error dumps.

### Event Inventory (All Non-Identifying)
- **Welcome / Guest:** `guest_continue_selected`, `guest_session_started` (`user_mode`)
- **Auth & Onboarding:** `mobile_login_selected`, `phone_number_submitted`, `otp_send_started`, `otp_sent`, `otp_send_failed`, `otp_verification_started`, `otp_verified`, `otp_verification_failed`, `login_success`, `authentication_completed`, `authentication_failed`, `onboarding_started`, `onboarding_completed` (`role`)
- **Teams & Players:** `team_created`, `team_updated`, `team_deleted`, `team_viewed`, `player_added`, `player_updated`, `player_removed`
- **Matches & Scoring:** `create_match_started`, `match_setup_completed`, `toss_completed`, `match_started` (`format`, `total_overs`), `live_scoring_started`, `match_saved_as_draft`, `draft_match_resumed`, `draft_match_deleted`, `match_completed` (`format`, `result_type`), `match_deleted`, `innings_started`, `innings_completed`, `undo_last_ball_used`, `scorecard_viewed`
- **Sync / Backup / Restore:** `backup_started`, `backup_completed`, `backup_failed`, `guest_backup_started`, `guest_backup_completed`, `guest_backup_failed`, `cloud_restore_completed` (`result`, `matches_restored`), `sync_completed`, `sync_failed`
- **Stats:** `my_statistics_viewed`, `statistics_empty_state_viewed`, `statistics_load_failed`

---

## 3. Account Deletion Telemetry Compatibility

- On **Sign Out** and **Sign Out After Deletion** ([`auth_notifier.dart`](../../mobile/lib/core/auth/auth_notifier.dart)), TurfScore calls:
  - `PushNotificationService.deactivateCurrentDevice()` (deactivates FCM token in Supabase `user_devices` and clears cached token + owner UID)
  - `AnalyticsService.clearAuthenticatedUser()` (resets `user_mode` to `guest` and calls `setUserId(id: null)`)
  - `CrashlyticsService.clearTelemetryIdentity()` (clears `setUserIdentifier('')`)
- Because TurfScore never sets Firebase UIDs, Supabase profile IDs, phone numbers, or player names in Analytics events or Crashlytics user identifiers, historical telemetry contains no account identity that could leak deleted user PII or resurrect links when re-registering with the same phone number.
- **Retention honesty:** The actual Firebase Analytics property retention and Crashlytics retention settings have not been verified in the owner’s consoles. Do not publish a specific duration until checked. The privacy draft now says provider retention and deletion controls are separate from TurfScore account deletion and does not promise immediate erasure of telemetry already sent.

---

## 4. Privacy Controls & Target Audience Evaluation (Recommendation Before New UI)


See [current worksheet](data-safety.md) for release settings.

## Audience and privacy release checks

Adult-focused cricket scoring with guest access. No DOB is collected and age is not independently verified through normal scoring. Keep the Play target-audience declaration aligned with the real intended audience; complete content rating separately. If children are selected as a target group, Families Policy requirements apply and require a separate release review. No ads. Confirm Advertising ID absence on the signed artifact.

No DOB collection or independent age verification. Normal player entries accept names and optional mobile and jersey numbers without mandatory age classification; age-unknown entries may be backed up when the authenticated scorer chooses backup. The UI asks scorers to have permission and a lawful basis before entering another person’s data. A known-minor option prevents direct identifying details from being saved and holds that match locally; TurfScore has no verifiable guardian-consent flow. This is a client safeguard, not proof of age or consent. Existing locally restricted matches stay blocked pending review; cloud history is not rewritten. Before launch, audit SDK traffic on upgrade and cold start, old tokens, local exports, historical rosters, phone matching and direct backend writes. Verify applicable consent or exemptions before identifiable child processing, including Indian DPDP section 9 and the applicable commencement dates for the Act and Rules.

Sources: [Play audience](https://support.google.com/googleplay/android-developer/answer/9867159), [Families](https://support.google.com/googleplay/android-developer/answer/9893335), [Firebase disclosures](https://firebase.google.com/docs/android/play-data-disclosure), [DPDP Rules](https://www.meity.gov.in/static/uploads/2025/11/53450e6e5dc0bfa85ebd78686cadad39.pdf).
