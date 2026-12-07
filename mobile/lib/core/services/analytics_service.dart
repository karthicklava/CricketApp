import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import '../config/env_config.dart';
import 'telemetry_sanitizer.dart';

typedef AnalyticsTestSink = void Function(
  String eventName,
  Map<String, Object>? parameters,
);

class AnalyticsService {
  static FirebaseAnalytics? _analytics;
  static bool _isInitialized = false;
  static Future<void>? _initFuture;
  static String? _lastEventSignature;
  static int _lastEventTimestampMs = 0;

  @visibleForTesting
  static AnalyticsTestSink? testEventSink;

  @visibleForTesting
  static bool? testCollectionEnabledOverride;

  static bool get isInitialized => _isInitialized;

  static Future<void> initialize() {
    _initFuture ??= _initializeInternal();
    return _initFuture!;
  }

  static Future<void> _initializeInternal() async {
    final enabled = testCollectionEnabledOverride ?? EnvConfig.enableAnalytics;
    if (!enabled) {
      _isInitialized = false;
      try {
        await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(false);
        await FirebaseAnalytics.instance.setUserId(id: null);
      } catch (_) {
        // Firebase may be uninitialized in tests or offline configurations.
      }
      debugPrint(
        '[TurfScore:AnalyticsService] Analytics disabled by configuration.',
      );
      return;
    }

    try {
      final analytics = FirebaseAnalytics.instance;
      await analytics.setAnalyticsCollectionEnabled(true);
      await analytics.setConsent(
        adStorageConsentGranted: false,
        adUserDataConsentGranted: false,
        adPersonalizationSignalsConsentGranted: false,
        analyticsStorageConsentGranted: true,
      );
      // Strict privacy guard: never attach Firebase UIDs or Supabase profile IDs.
      await analytics.setUserId(id: null);
      _analytics = analytics;
      _isInitialized = true;
      debugPrint('[TurfScore:AnalyticsService] Firebase Analytics initialized.');
    } catch (e) {
      _isInitialized = false;
      debugPrint(
        '[TurfScore:AnalyticsService] Initialization warning (offline/unconfigured): ${e.runtimeType}',
      );
    }
  }

  @visibleForTesting
  static void resetForTesting() {
    _analytics = null;
    _isInitialized = false;
    _initFuture = null;
    _lastEventSignature = null;
    _lastEventTimestampMs = 0;
    testEventSink = null;
    testCollectionEnabledOverride = null;
  }

  // --- User Mode & Identification (STRICT NO PII / NO ACCOUNT IDS) ---

  static Future<void> setUserMode(String mode) async {
    if (mode != 'guest' && mode != 'authenticated') return;
    await setUserProperty(name: 'user_mode', value: mode);
  }

  /// Updates anonymous mode state without attaching account identifiers.
  static Future<void> setAuthenticatedUser(String profileId) async {
    if (!(testCollectionEnabledOverride ?? EnvConfig.enableAnalytics)) return;
    await setUserMode('authenticated');
    if (!_isInitialized || _analytics == null) return;
    try {
      // Do not transmit raw Firebase UIDs or Supabase profile IDs to Analytics.
      await _analytics!.setUserId(id: null);
    } catch (e) {
      debugPrint(
        '[TurfScore:AnalyticsService] Error clearing user ID: ${e.runtimeType}',
      );
    }
  }

  static Future<void> clearAuthenticatedUser() async {
    await setUserMode('guest');
    if (!_isInitialized || _analytics == null) return;
    try {
      await _analytics!.setUserId(id: null);
      debugPrint('[TurfScore:AnalyticsService] Analytics user identity cleared');
    } catch (e) {
      debugPrint(
        '[TurfScore:AnalyticsService] Error clearing user ID: ${e.runtimeType}',
      );
    }
  }

  static Future<void> setUserProperty({
    required String name,
    required String? value,
  }) async {
    if (!(testCollectionEnabledOverride ?? EnvConfig.enableAnalytics)) return;
    if (!_isInitialized || _analytics == null) return;
    final sanitizedValue =
        value == null ? null : TelemetrySanitizer.sanitizeText(value, maxLength: 36);
    try {
      await _analytics!.setUserProperty(name: name, value: sanitizedValue);
    } catch (e) {
      debugPrint(
        '[TurfScore:AnalyticsService] Error setting user property "$name": ${e.runtimeType}',
      );
    }
  }

  // --- Screen Tracking ---

  static Future<void> logScreenView(String screenName) async {
    if (!(testCollectionEnabledOverride ?? EnvConfig.enableAnalytics)) return;
    final safeScreen = TelemetrySanitizer.sanitizeText(screenName, maxLength: 60);
    if (safeScreen.isEmpty) return;

    testEventSink?.call('screen_view', {'screen_name': safeScreen});
    if (!_isInitialized || _analytics == null) {
      debugPrint(
        '[TurfScore:AnalyticsService] ScreenView "$safeScreen" logged (mock)',
      );
      return;
    }
    try {
      await _analytics!.logScreenView(screenName: safeScreen);
      debugPrint(
        '[TurfScore:AnalyticsService] ScreenView "$safeScreen" sent to Firebase Analytics.',
      );
    } catch (e) {
      debugPrint(
        '[TurfScore:AnalyticsService] Error logging screen view "$safeScreen": ${e.runtimeType}',
      );
    }
  }

  // --- Guest Journey Events ---

  static Future<void> logGuestContinueSelected() async {
    await _logEvent('guest_continue_selected',
        parameters: {'entry_point': 'welcome'});
  }

  static Future<void> logGuestSessionStarted() async {
    await setUserMode('guest');
    await _logEvent('guest_session_started',
        parameters: {'user_mode': 'guest'});
  }

  // --- Onboarding & Login Events ---

  static Future<void> logOnboardingStarted({String entryPoint = 'profile_setup'}) async {
    await _logEvent('onboarding_started', parameters: {'entry_point': entryPoint});
  }

  static Future<void> logOnboardingCompleted({String? role}) async {
    await _logEvent('onboarding_completed', parameters: {
      if (role != null) 'role': role,
    });
  }

  static Future<void> logLoginSuccess({String mode = 'authenticated'}) async {
    await setUserMode(mode);
    await _logEvent('login_success', parameters: {'user_mode': mode});
  }

  // --- Guest to Authenticated Conversion ---

  static Future<void> logGuestToAuthStarted() async {
    await _logEvent('guest_to_authenticated_started',
        parameters: {'entry_point': 'guest_profile'});
  }

  static Future<void> logGuestToAuthCompleted({bool hasBackedUp = false}) async {
    await _logEvent('guest_to_authenticated_completed',
        parameters: {'has_backed_up': hasBackedUp});
  }

  static Future<void> logGuestToAuthFailed({String? failureReason}) async {
    await _logEvent('guest_to_authenticated_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(failureReason),
    });
  }

  // --- Phone Authentication Funnel (STRICT NO PHONE / NO OTP) ---

  static Future<void> logMobileLoginSelected() async {
    await _logEvent('mobile_login_selected');
  }

  static Future<void> logPhoneNumberSubmitted() async {
    await _logEvent('phone_number_submitted');
  }

  static Future<void> logOtpSendStarted() async {
    await _logEvent('otp_send_started');
  }

  static Future<void> logOtpSent() async {
    await _logEvent('otp_sent');
  }

  static Future<void> logOtpSendFailed({String? failureReason}) async {
    await _logEvent('otp_send_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(failureReason),
    });
  }

  static Future<void> logOtpVerificationStarted() async {
    await _logEvent('otp_verification_started');
  }

  static Future<void> logOtpVerified() async {
    await _logEvent('otp_verified');
  }

  static Future<void> logOtpVerificationFailed({String? failureReason}) async {
    await _logEvent('otp_verification_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(
        failureReason,
        fallback: 'verification_failed',
      ),
    });
  }

  static Future<void> logAuthenticationCompleted({required String mode}) async {
    await setUserMode(mode);
    await _logEvent('authentication_completed', parameters: {'user_mode': mode});
  }

  static Future<void> logAuthenticationFailed({String? failureReason}) async {
    await _logEvent('authentication_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(failureReason),
    });
  }

  // --- Team & Player Funnel (NO TEAM NAMES / NO TEAM IDS) ---

  static Future<void> logTeamCreated({
    String? teamId,
    int? teamSize,
    bool? hasCaptain,
  }) async {
    await _logEvent('team_created', parameters: {
      if (teamSize != null) 'team_size': teamSize,
      if (hasCaptain != null) 'has_captain': hasCaptain,
    });
  }

  static Future<void> logTeamUpdated({int? teamSize}) async {
    await _logEvent('team_updated', parameters: {
      if (teamSize != null) 'team_size': teamSize,
    });
  }

  static Future<void> logTeamDeleted() async {
    await _logEvent('team_deleted');
  }

  static Future<void> logPlayerAdded({String? role}) async {
    await _logEvent('player_added', parameters: {
      if (role != null) 'role': role,
    });
  }

  static Future<void> logPlayerUpdated({String? role}) async {
    await _logEvent('player_updated', parameters: {
      if (role != null) 'role': role,
    });
  }

  static Future<void> logPlayerRemoved() async {
    await _logEvent('player_removed');
  }

  static Future<void> logTeamViewed({int? teamSize}) async {
    await _logEvent('team_viewed', parameters: {
      if (teamSize != null) 'team_size': teamSize,
    });
  }

  // --- Match Creation & Toss Funnel (NO MATCH IDS / NO TEAM OR PLAYER NAMES) ---

  static Future<void> logCreateMatchStarted() async {
    await _logEvent('create_match_started',
        parameters: {'entry_point': 'home_action'});
  }

  static Future<void> logMatchSetupCompleted({
    String? format,
    int? totalOvers,
  }) async {
    await _logEvent('match_setup_completed', parameters: {
      if (format != null) 'format': format,
      if (totalOvers != null) 'total_overs': totalOvers,
    });
  }

  static Future<void> logTossCompleted({
    String? tossMethod,
    String? decision,
  }) async {
    await _logEvent('toss_completed', parameters: {
      if (tossMethod != null) 'toss_method': tossMethod,
      if (decision != null) 'decision': decision,
    });
  }

  static Future<void> logMatchStarted({
    String? matchId,
    String? format,
    int? totalOvers,
  }) async {
    await _logEvent('match_started', parameters: {
      if (format != null) 'format': format,
      if (totalOvers != null) 'total_overs': totalOvers,
    });
  }

  static Future<void> logLiveScoringStarted({String? format}) async {
    await _logEvent('live_scoring_started', parameters: {
      if (format != null) 'format': format,
    });
  }

  static Future<void> logMatchSavedAsDraft({String? format}) async {
    await _logEvent('match_saved_as_draft', parameters: {
      if (format != null) 'format': format,
    });
  }

  static Future<void> logDraftResumed({String? format}) async {
    await _logEvent('draft_match_resumed', parameters: {
      if (format != null) 'format': format,
    });
  }

  static Future<void> logDraftDeleted() async {
    await _logEvent('draft_match_deleted');
  }

  static Future<void> logMatchCompleted({
    String? matchId,
    String? format,
    String? resultType,
  }) async {
    await _logEvent('match_completed', parameters: {
      if (format != null) 'format': format,
      if (resultType != null) 'result_type': resultType,
    });
  }

  static Future<void> logMatchDeleted() async {
    await _logEvent('match_deleted');
  }

  // --- Live Scoring Milestones ---

  static Future<void> logInningsStarted({required int inningsNumber}) async {
    await _logEvent('innings_started',
        parameters: {'innings_number': inningsNumber});
  }

  static Future<void> logInningsCompleted({
    required int inningsNumber,
    int? runs,
    int? wickets,
  }) async {
    await _logEvent('innings_completed', parameters: {
      'innings_number': inningsNumber,
      if (runs != null) 'runs': runs,
      if (wickets != null) 'wickets': wickets,
    });
  }

  static Future<void> logUndoLastBallUsed({int? overNumber}) async {
    await _logEvent('undo_last_ball_used', parameters: {
      if (overNumber != null) 'over_number': overNumber,
    });
  }

  static Future<void> logScorecardViewed({
    String? matchId,
    String? format,
  }) async {
    await _logEvent('scorecard_viewed', parameters: {
      if (format != null) 'format': format,
    });
  }

  // --- Player Identity & Stats ---

  static Future<void> logPlayerIdentityClaimStarted() async {
    await _logEvent('player_identity_claim_started');
  }

  static Future<void> logPlayerIdentityClaimCompleted({int? claimedCount}) async {
    await _logEvent('player_identity_claim_completed', parameters: {
      if (claimedCount != null) 'claimed_count': claimedCount,
    });
  }

  static Future<void> logPlayerIdentityClaimNoMatch() async {
    await _logEvent('player_identity_claim_no_match');
  }

  static Future<void> logPlayerIdentityClaimFailed({String? failureReason}) async {
    await _logEvent('player_identity_claim_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(failureReason),
    });
  }

  static Future<void> logMyStatisticsViewed({bool hasData = false}) async {
    await _logEvent('my_statistics_viewed', parameters: {'has_data': hasData});
  }

  static Future<void> logStatisticsEmptyStateViewed() async {
    await _logEvent('statistics_empty_state_viewed');
  }

  static Future<void> logStatisticsLoadFailed({String? failureReason}) async {
    await _logEvent('statistics_load_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(
        failureReason,
        fallback: 'database_error',
      ),
    });
  }

  // --- Backward Compatible Aliases ---

  static Future<void> logAppOpen() async {
    await _logEvent('app_open');
  }

  static Future<void> logMatchCreated({String? format}) async {
    await logMatchSetupCompleted(format: format);
  }

  static Future<void> logDraftCreated() async {
    await logMatchSavedAsDraft();
  }

  // --- Sync, Backup & Restore ---

  static Future<void> logBackupStarted({int? totalItems}) async {
    await _logEvent('backup_started', parameters: {
      if (totalItems != null) 'total_items': totalItems,
    });
  }

  static Future<void> logBackupCompleted({int? entitiesCount}) async {
    await _logEvent('backup_completed', parameters: {
      if (entitiesCount != null) 'entities_count': entitiesCount,
    });
  }

  static Future<void> logBackupFailed({String? failureReason}) async {
    await _logEvent('backup_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(
        failureReason,
        fallback: 'backup_error',
      ),
    });
  }

  static Future<void> logCloudRestoreCompleted({
    required String result,
    int? matchesRestored,
  }) async {
    await _logEvent('cloud_restore_completed', parameters: {
      'result': result == 'success' ? 'success' : 'partial',
      if (matchesRestored != null) 'matches_restored': matchesRestored,
    });
  }

  static Future<void> logGuestBackupStarted({int? totalItems}) async {
    await _logEvent('guest_backup_started', parameters: {
      if (totalItems != null) 'total_items': totalItems,
    });
  }

  static Future<void> logGuestBackupCompleted({int? entitiesCount}) async {
    await _logEvent('guest_backup_completed', parameters: {
      if (entitiesCount != null) 'entities_count': entitiesCount,
    });
  }

  static Future<void> logGuestBackupFailed({String? failureReason}) async {
    await _logEvent('guest_backup_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(
        failureReason,
        fallback: 'sync_error',
      ),
    });
  }

  static Future<void> logSyncCompleted({String? syncType}) async {
    await _logEvent('sync_completed', parameters: {
      'sync_type': syncType ?? 'automatic',
    });
  }

  static Future<void> logSyncFailed({String? failureReason}) async {
    await _logEvent('sync_failed', parameters: {
      'failure_reason': TelemetrySanitizer.sanitizeFailureCategory(
        failureReason,
        fallback: 'network_error',
      ),
    });
  }

  // --- Internal Log Execution with PII Safeguard & Dedup ---

  static Future<void> _logEvent(
    String name, {
    Map<String, Object>? parameters,
  }) async {
    if (!(testCollectionEnabledOverride ?? EnvConfig.enableAnalytics)) return;

    final safeParams = TelemetrySanitizer.sanitizeAnalyticsParameters(parameters);
    final signature = '$name|${safeParams ?? const {}}';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_lastEventSignature == signature && (nowMs - _lastEventTimestampMs) < 400) {
      return;
    }
    _lastEventSignature = signature;
    _lastEventTimestampMs = nowMs;

    testEventSink?.call(name, safeParams);

    if (!_isInitialized || _analytics == null) {
      debugPrint(
        '[TurfScore:AnalyticsService] Event "$name" logged (mock/offline mode, params: $safeParams)',
      );
      return;
    }

    try {
      await _analytics!.logEvent(name: name, parameters: safeParams);
      debugPrint(
        '[TurfScore:AnalyticsService] Event "$name" sent to Firebase Analytics.',
      );
    } catch (e) {
      debugPrint(
        '[TurfScore:AnalyticsService] Error logging event "$name": ${e.runtimeType}',
      );
    }
  }
}
