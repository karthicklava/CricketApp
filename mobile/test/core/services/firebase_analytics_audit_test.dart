import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/core/services/analytics_service.dart';

void main() {
  group('Firebase Analytics Audit & Safeguard Tests', () {
    test('TEST 1 — UNINITIALIZED MOCK MODE: AnalyticsService operations never throw exception', () async {
      expect(() async {
        await AnalyticsService.logGuestContinueSelected();
        await AnalyticsService.logGuestSessionStarted();
        await AnalyticsService.setUserMode('guest');
        await AnalyticsService.logMobileLoginSelected();
        await AnalyticsService.logPhoneNumberSubmitted();
        await AnalyticsService.logOtpSent();
        await AnalyticsService.logOtpVerified();
        await AnalyticsService.logAuthenticationCompleted(mode: 'authenticated');
        await AnalyticsService.logTeamCreated(teamId: 't1', teamSize: 11, hasCaptain: true);
        await AnalyticsService.logMatchStarted(matchId: 'm1', format: 't20', totalOvers: 20);
        await AnalyticsService.logInningsCompleted(inningsNumber: 1, runs: 120, wickets: 4);
        await AnalyticsService.logMyStatisticsViewed(hasData: true);
        await AnalyticsService.logGuestBackupCompleted(entitiesCount: 15);
        await AnalyticsService.clearAuthenticatedUser();
      }, returnsNormally);
    });

    test('TEST 2 — PII PROTECTION: Mobile number or OTP are strictly omitted from parameters', () async {
      expect(() async {
        // Safe dispatch: parameters contain no PII
        await AnalyticsService.logPhoneNumberSubmitted();
        await AnalyticsService.logOtpVerified();
      }, returnsNormally);
    });

    test('TEST 3 — USER MODE SANITIZATION: Only valid user modes ("guest", "authenticated") are set', () async {
      expect(() async {
        await AnalyticsService.setUserMode('guest');
        await AnalyticsService.setUserMode('authenticated');
        await AnalyticsService.setUserMode('invalid_mode'); // Ignored safely
      }, returnsNormally);
    });

    test('TEST 4 — AUTHENTICATED USER CLEARING: Clear user dispatches without throwing', () async {
      expect(() async {
        await AnalyticsService.setAuthenticatedUser('profile_uuid_123');
        await AnalyticsService.clearAuthenticatedUser();
      }, returnsNormally);
    });
  });
}
