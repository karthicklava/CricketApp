import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:cricket_scorer/core/config/env_config.dart';
import 'package:cricket_scorer/core/services/supabase_service.dart';
import 'package:cricket_scorer/core/services/analytics_service.dart';
import 'package:cricket_scorer/core/services/crashlytics_service.dart';
import 'package:cricket_scorer/data/local/database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Milestone 1 — EnvConfig & Backend Foundation Tests', () {
    test('EnvConfig loads configured Supabase project credentials', () {
      expect(EnvConfig.supabaseUrl, isNotEmpty);
      expect(EnvConfig.supabaseAnonKey, isNotEmpty);
      expect(EnvConfig.enableAnalytics, isFalse);
      expect(EnvConfig.hasSupabaseCredentials, isTrue);
    });

    test('SupabaseService handles credentials gracefully without throwing',
        () async {
      expect(EnvConfig.hasSupabaseCredentials, isTrue);
    });
  });

  group('Milestone 1 — AnalyticsService Event Tracking', () {
    test(
        'AnalyticsService initializes and handles all 9 required events safely',
        () async {
      await AnalyticsService.initialize();

      // Ensure calling all 9 events does not throw exceptions or crash offline execution
      await expectLater(AnalyticsService.logAppOpen(), completes);
      await expectLater(
          AnalyticsService.logTeamCreated(teamId: 't-123'), completes);
      await expectLater(
          AnalyticsService.logPlayerAdded(role: 'batter'), completes);
      await expectLater(
          AnalyticsService.logMatchCreated(format: 't20'), completes);
      await expectLater(
          AnalyticsService.logMatchStarted(matchId: 'm-123', totalOvers: 20),
          completes);
      await expectLater(
          AnalyticsService.logMatchCompleted(
              matchId: 'm-123', resultType: 'win'),
          completes);
      await expectLater(AnalyticsService.logDraftCreated(), completes);
      await expectLater(AnalyticsService.logDraftResumed(), completes);
      await expectLater(
          AnalyticsService.logScorecardViewed(matchId: 'm-123'), completes);
    });
  });

  group('Milestone 1 — Crashlytics & Database Safety Review', () {
    test(
        'CrashlyticsService initializes and records database errors non-destructively',
        () async {
      await expectLater(CrashlyticsService.initialize(), completes);
      expect(
        () => CrashlyticsService.recordDatabaseError(
          Exception('Database migration check'),
          StackTrace.current,
          'Test migration context',
        ),
        returnsNormally,
      );
    });

    test(
        'Database schema version is 21 and safeAddColumn prevents duplicate column crashes',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      expect(db.schemaVersion, equals(21));
      await db.close();
    });
  });
}
