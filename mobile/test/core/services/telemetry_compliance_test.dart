import 'package:cricket_scorer/core/services/analytics_service.dart';
import 'package:cricket_scorer/core/services/crashlytics_service.dart';
import 'package:cricket_scorer/core/services/push_notification_service.dart';
import 'package:cricket_scorer/core/services/telemetry_sanitizer.dart';
import 'package:cricket_scorer/data/cloud/repositories/notification_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AnalyticsService.resetForTesting();
    CrashlyticsService.resetForTesting();
  });

  group('TelemetrySanitizer PII & Credential Redaction', () {
    test('redacts tokens, phones, emails, UUIDs, and key-value identifiers', () {
      const raw =
          'PostgrestException Authorization=Bearer eyJhbGciOiJIUzI1NiJ9.abc.def '
          'apikey=sb_secret_123 phone=+919876543210 email=player@example.com '
          'profile_id=123e4567-e89b-12d3-a456-426614174000 firebase_uid=abcUID99 '
          'otp=123456 display_name=Karthick';

      final clean = TelemetrySanitizer.sanitizeText(raw, maxLength: 500);

      expect(clean, isNot(contains('eyJhbGci')));
      expect(clean, isNot(contains('sb_secret_123')));
      expect(clean, isNot(contains('9876543210')));
      expect(clean, isNot(contains('player@example.com')));
      expect(clean, isNot(contains('123e4567-e89b-12d3-a456-426614174000')));
      expect(clean, isNot(contains('abcUID99')));
      expect(clean, isNot(contains('123456')));
      expect(clean, isNot(contains('Karthick')));
      expect(clean, contains('[REDACTED'));
    });

    test('maps noisy error strings into safe low-cardinality categories', () {
      expect(
        TelemetrySanitizer.sanitizeFailureCategory(
          'SocketException: Failed host lookup for qhrelkrwaqubekbluqlv.supabase.co',
        ),
        equals('network_error'),
      );
      expect(
        TelemetrySanitizer.sanitizeFailureCategory('JWT expired HTTP 401'),
        equals('auth_error'),
      );
      expect(
        TelemetrySanitizer.sanitizeFailureCategory('Postgrest 23505 duplicate key'),
        equals('conflict'),
      );
      expect(
        TelemetrySanitizer.sanitizeFailureCategory('verification_failed'),
        equals('verification_failed'),
      );
    });

    test('strips blocked identifying analytics parameter keys', () {
      final cleaned = TelemetrySanitizer.sanitizeAnalyticsParameters({
        'format': 't20',
        'total_overs': 20,
        'team_id': '123e4567-e89b-12d3-a456-426614174000',
        'match_id': 'match_999',
        'profile_id': 'profile_1',
        'firebase_uid': 'uid_1',
        'phone': '+919876543210',
        'player_name': 'Rohit',
        'team_name': 'Hawks',
        'otp': '123456',
      });

      expect(cleaned, equals({'format': 't20', 'total_overs': 20}));
    });
  });

  group('AnalyticsService Compliance & Lifecycle', () {
    test('logs required non-identifying events without PII or entity IDs', () async {
      final recorded = <({String name, Map<String, Object>? params})>[];
      AnalyticsService.testCollectionEnabledOverride = true;
      AnalyticsService.testEventSink = (name, params) {
        recorded.add((name: name, params: params));
      };

      await AnalyticsService.logGuestSessionStarted();
      await AnalyticsService.logOnboardingStarted();
      await AnalyticsService.logOnboardingCompleted(role: 'allRounder');
      await AnalyticsService.logLoginSuccess();
      await AnalyticsService.logMatchStarted(
        matchId: 'match-uuid-secret',
        format: 't20',
        totalOvers: 20,
      );
      await AnalyticsService.logMatchCompleted(
        matchId: 'match-uuid-secret',
        format: 't20',
        resultType: 'normal',
      );
      await AnalyticsService.logBackupStarted(totalItems: 14);
      await AnalyticsService.logBackupCompleted(entitiesCount: 14);
      await AnalyticsService.logBackupFailed(
        failureReason: 'SocketException phone=+919876543210',
      );
      await AnalyticsService.logCloudRestoreCompleted(
        result: 'success',
        matchesRestored: 2,
      );

      expect(
        recorded.map((e) => e.name).toList(),
        equals([
          'guest_session_started',
          'onboarding_started',
          'onboarding_completed',
          'login_success',
          'match_started',
          'match_completed',
          'backup_started',
          'backup_completed',
          'backup_failed',
          'cloud_restore_completed',
        ]),
      );

      final matchStart =
          recorded.firstWhere((e) => e.name == 'match_started').params;
      expect(matchStart, equals({'format': 't20', 'total_overs': 20}));

      final backupFail =
          recorded.firstWhere((e) => e.name == 'backup_failed').params;
      expect(backupFail, equals({'failure_reason': 'network_error'}));
    });

    test('ENABLE_ANALYTICS=false suppresses initialization and event dispatch', () async {
      final recorded = <String>[];
      AnalyticsService.testCollectionEnabledOverride = false;
      AnalyticsService.testEventSink = (name, _) => recorded.add(name);

      await AnalyticsService.initialize();
      await AnalyticsService.logGuestSessionStarted();
      await AnalyticsService.logMatchStarted(format: 't10', totalOvers: 10);

      expect(AnalyticsService.isInitialized, isFalse);
      expect(recorded, isEmpty);
    });

    test('suppresses accidental duplicate identical events in tight burst', () async {
      final recorded = <String>[];
      AnalyticsService.testCollectionEnabledOverride = true;
      AnalyticsService.testEventSink = (name, _) => recorded.add(name);

      await AnalyticsService.logOnboardingStarted();
      await AnalyticsService.logOnboardingStarted();

      expect(recorded, equals(['onboarding_started']));
    });
  });

  group('CrashlyticsService Sanitization & Environment Separation', () {
    test('separates dev debug collection from release collection', () {
      expect(CrashlyticsService.shouldCollectReports, isFalse);
    });

    test('domain crash helpers redact PII/secrets and deduplicate identical bursts', () {
      final reports = <String>[];
      CrashlyticsService.testReportSink = ({
        required category,
        required sanitizedException,
        required sanitizedReason,
        required fatal,
      }) {
        reports.add('$category|$sanitizedReason|$sanitizedException');
      };

      final err = Exception(
        'Failed sync phone=+919876543210 Bearer eyJaaa.bbb.ccc profile_id=123e4567-e89b-12d3-a456-426614174000',
      );
      CrashlyticsService.recordSyncError(
        err,
        StackTrace.current,
        entityType: 'delivery',
        operation: 'create',
        errorCode: '23505',
      );
      // Immediate duplicate burst suppressed
      CrashlyticsService.recordSyncError(
        err,
        StackTrace.current,
        entityType: 'delivery',
        operation: 'create',
        errorCode: '23505',
      );

      expect(reports.length, equals(1));
      expect(reports.single, isNot(contains('9876543210')));
      expect(reports.single, isNot(contains('eyJaaa')));
      expect(reports.single, isNot(contains('123e4567-e89b-12d3-a456-426614174000')));
      expect(reports.single, contains('sync_error'));
    });
  });

  group('PushNotificationService Startup & Token Cleanup', () {
    test('cold initialize does not throw or touch guest prefs without explicit prompt', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final service = PushNotificationService(
        repo: NotificationRepository(client: null),
        preferences: prefs,
      );

      await service.initialize(); // Default requestPermissionOnInit = false
      expect(prefs.getString(PushNotificationService.keyRegisteredFcmToken), isNull);
      expect(prefs.getString(PushNotificationService.keyRegisteredFcmOwnerUid), isNull);
    });

    test('deactivateCurrentDevice removes token and owner UID on logout/deletion', () async {
      SharedPreferences.setMockInitialValues({
        PushNotificationService.keyRegisteredFcmToken: 'fcm_tok_123',
        PushNotificationService.keyRegisteredFcmOwnerUid: 'uid_abc',
      });
      final prefs = await SharedPreferences.getInstance();
      final service = PushNotificationService(
        repo: NotificationRepository(client: null),
        preferences: prefs,
      );

      await service.deactivateCurrentDevice();

      expect(prefs.getString(PushNotificationService.keyRegisteredFcmToken), isNull);
      expect(prefs.getString(PushNotificationService.keyRegisteredFcmOwnerUid), isNull);
    });
  });
}
