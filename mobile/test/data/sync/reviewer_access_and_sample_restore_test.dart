import 'dart:async';

import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/team_repository.dart';
import 'package:cricket_scorer/data/stats/player_stats_calculator.dart';
import 'package:cricket_scorer/data/sync/cloud_restore_service.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/presentation/auth/phone_login_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState, AuthUser;

class _FakeAuthService implements AuthService {
  String? lastPhoneRequested;

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => null;

  @override
  Stream<AuthUser?> authStateChanges() => const Stream.empty();

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    lastPhoneRequested = phoneNumber;
    onCodeSent('test_verification_id', null);
  }

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> signOut() async {}
}

class _MockSupabaseClient extends Fake implements SupabaseClient {
  final Map<String, List<Map<String, dynamic>>> tables;

  _MockSupabaseClient(this.tables);

  @override
  SupabaseQueryBuilder from(String table) =>
      _MockSupabaseQueryBuilder(tables[table] ?? []);
}

class _MockSupabaseQueryBuilder extends Fake implements SupabaseQueryBuilder {
  final List<Map<String, dynamic>> data;

  _MockSupabaseQueryBuilder(this.data);

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> select(
      [String columns = '*']) {
    return _MockPostgrestFilterBuilder(data);
  }
}

class _MockPostgrestFilterBuilder extends Fake
    implements PostgrestFilterBuilder<List<Map<String, dynamic>>> {
  final List<Map<String, dynamic>> data;

  _MockPostgrestFilterBuilder(this.data);

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> or(String filters,
      {String? referencedTable}) {
    return this;
  }

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> eq(
      String column, Object value) {
    return _MockPostgrestFilterBuilder(
      data.where((row) => row[column] == value).toList(),
    );
  }

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> filter(
      String column, String operator, Object? value) {
    return this;
  }

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> inFilter(
      String column, List values) {
    final strValues = values.map((v) => v.toString()).toSet();
    return _MockPostgrestFilterBuilder(
      data.where((row) => strValues.contains(row[column]?.toString())).toList(),
    );
  }

  @override
  PostgrestTransformBuilder<List<Map<String, dynamic>>> order(
    String column, {
    bool ascending = true,
    bool nullsFirst = false,
    String? referencedTable,
  }) {
    return this;
  }

  @override
  PostgrestTransformBuilder<List<Map<String, dynamic>>> range(
    int from,
    int to, {
    String? referencedTable,
  }) {
    return _MockPostgrestFilterBuilder(
      data.skip(from).take(to - from + 1).toList(),
    );
  }

  @override
  Future<R> then<R>(
    FutureOr<R> Function(List<Map<String, dynamic>> value) onValue, {
    Function? onError,
  }) {
    return Future.value(data).then(onValue, onError: onError);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Google Play +91 Reviewer Access & Sample Restore Tests', () {
    test('AuthRepository.normalizePhoneNumber handles pasted +91 and 12-digit 91 inputs', () {
      expect(
        AuthRepository.normalizePhoneNumber('+91', '9000000001'),
        equals('+919000000001'),
      );
      expect(
        AuthRepository.normalizePhoneNumber('+91', '90000 00001'),
        equals('+919000000001'),
      );
      expect(
        AuthRepository.normalizePhoneNumber('+91', '+91 90000 00001'),
        equals('+919000000001'),
      );
      expect(
        AuthRepository.normalizePhoneNumber('+91', '919000000001'),
        equals('+919000000001'),
      );
    });

    testWidgets('PhoneLoginScreen validates +91 reviewer input and forwards normalized E.164', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeAuth = _FakeAuthService();
      final repo = AuthRepository(prefs, authService: fakeAuth);
      final notifier = AuthNotifier(repo, AuthState.unauthenticated());

      final router = GoRouter(
        initialLocation: '/auth/phone',
        routes: [
          GoRoute(
            path: '/auth/phone',
            builder: (_, __) => const PhoneLoginScreen(),
          ),
          GoRoute(
            path: '/auth/otp',
            builder: (_, __) => const Scaffold(body: Text('OTP Screen')),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            authNotifierProvider.overrideWith((_) => notifier),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Only +91 India is configured
      expect(kCricketCountries.length, equals(1));
      expect(kCricketCountries.single.code, equals('+91'));

      // Short invalid input is rejected cleanly
      await tester.enterText(find.byType(TextFormField), '1234567');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);
      expect(fakeAuth.lastPhoneRequested, isNull);

      // Pasted "+91 90000 00001" succeeds and normalizes cleanly
      await tester.enterText(find.byType(TextFormField), '+91 90000 00001');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(fakeAuth.lastPhoneRequested, equals('+919000000001'));
      expect(find.text('OTP Screen'), findsOneWidget);
    });

    test('Sample reviewer SQL fixture restores cleanly and populates My Statistics', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      const profileId = '00000000-aaaa-4000-8000-000000000001';
      const reviewerPlayerId = '11111111-aaaa-4111-8111-000000000001';
      const teammate1 = '11111111-aaaa-4111-8111-000000000002';
      const teammate2 = '11111111-aaaa-4111-8111-000000000003';
      const opp1 = '11111111-aaaa-4111-8111-000000000004';
      const opp2 = '11111111-aaaa-4111-8111-000000000005';
      const opp3 = '11111111-aaaa-4111-8111-000000000006';

      const teamHawks = '22222222-bbbb-4222-8222-000000000001';
      const teamStrikers = '22222222-bbbb-4222-8222-000000000002';

      const completedMatchId = '33333333-cccc-4333-8333-000000000001';
      const draftMatchId = '33333333-cccc-4333-8333-000000000002';
      const inn1Id = '44444444-dddd-4444-8444-000000000001';
      const inn2Id = '44444444-dddd-4444-8444-000000000002';

      final nowIso = DateTime.now().toIso8601String();
      final mockClient = _MockSupabaseClient({
        'players': [
          {
            'id': reviewerPlayerId,
            'display_name': 'TurfScore Reviewer',
            'phone_normalized': '+919000000001',
            'claimed_by_profile_id': profileId,
            'created_by_profile_id': profileId,
            'role': 'allRounder',
            'batting_style': 'rightHand',
            'bowling_style': 'rightArmFast',
            'created_at': nowIso,
          },
          {'id': teammate1, 'display_name': 'Arjun Mehta', 'created_by_profile_id': profileId, 'created_at': nowIso},
          {'id': teammate2, 'display_name': 'Karthik Rao', 'created_by_profile_id': profileId, 'created_at': nowIso},
          {'id': opp1, 'display_name': 'Vikram Nair', 'created_by_profile_id': profileId, 'created_at': nowIso},
          {'id': opp2, 'display_name': 'Rohan Verma', 'created_by_profile_id': profileId, 'created_at': nowIso},
          {'id': opp3, 'display_name': 'Siddharth Iyer', 'created_by_profile_id': profileId, 'created_at': nowIso},
        ],
        'teams': [
          {
            'id': teamHawks,
            'name': 'Turf Hawks',
            'short_name': 'THK',
            'city': 'Bengaluru',
            'color': '#0D6EFD',
            'default_captain_id': reviewerPlayerId,
            'owner_profile_id': profileId,
            'created_at': nowIso,
          },
          {
            'id': teamStrikers,
            'name': 'Metro Strikers',
            'short_name': 'MST',
            'city': 'Bengaluru',
            'color': '#198754',
            'default_captain_id': opp1,
            'owner_profile_id': profileId,
            'created_at': nowIso,
          },
        ],
        'team_players': [
          {'team_id': teamHawks, 'player_id': reviewerPlayerId, 'is_captain': true, 'is_active': true, 'created_at': nowIso},
          {'team_id': teamHawks, 'player_id': teammate1, 'is_captain': false, 'is_active': true, 'created_at': nowIso},
          {'team_id': teamHawks, 'player_id': teammate2, 'is_captain': false, 'is_active': true, 'created_at': nowIso},
          {'team_id': teamStrikers, 'player_id': opp1, 'is_captain': true, 'is_active': true, 'created_at': nowIso},
          {'team_id': teamStrikers, 'player_id': opp2, 'is_captain': false, 'is_active': true, 'created_at': nowIso},
          {'team_id': teamStrikers, 'player_id': opp3, 'is_captain': false, 'is_active': true, 'created_at': nowIso},
        ],
        'matches': [
          {
            'id': completedMatchId,
            'match_name': 'Turf Hawks vs Metro Strikers',
            'team1_id': teamHawks,
            'team2_id': teamStrikers,
            'format': 'custom',
            'total_overs': 1,
            'balls_per_over': 6,
            'max_overs_per_bowler': 1,
            'allow_consecutive_overs': false,
            'venue_name': 'Indiranagar Turf Arena',
            'toss_winner_team_id': teamHawks,
            'toss_decision': 'BAT',
            'team_a_captain_id': reviewerPlayerId,
            'team_b_captain_id': opp1,
            'team_a_wicketkeeper_id': teammate2,
            'team_b_wicketkeeper_id': opp2,
            'status': 'completed',
            'created_by_profile_id': profileId,
            'winner_team_id': teamHawks,
            'loser_team_id': teamStrikers,
            'result_type': 'normal',
            'result_text': 'Turf Hawks won by 6 runs',
            'ended_manually': false,
            'ended_at': nowIso,
            'created_at': nowIso,
          },
          {
            'id': draftMatchId,
            'match_name': 'Evening Turf Practice T10',
            'team1_id': teamHawks,
            'team2_id': teamStrikers,
            'format': 't10',
            'total_overs': 10,
            'balls_per_over': 6,
            'max_overs_per_bowler': 2,
            'allow_consecutive_overs': false,
            'venue_name': 'Koramangala Box Turf',
            'status': 'draft',
            'created_by_profile_id': profileId,
            'created_at': nowIso,
          },
        ],
        'innings': [
          {
            'id': inn1Id,
            'match_id': completedMatchId,
            'innings_number': 1,
            'batting_team_id': teamHawks,
            'bowling_team_id': teamStrikers,
            'total_runs': 17,
            'total_wickets': 1,
            'total_overs': 1.0,
            'total_balls': 6,
            'status': 'completed',
            'opening_striker_id': reviewerPlayerId,
            'opening_non_striker_id': teammate1,
            'opening_bowler_id': opp3,
          },
          {
            'id': inn2Id,
            'match_id': completedMatchId,
            'innings_number': 2,
            'batting_team_id': teamStrikers,
            'bowling_team_id': teamHawks,
            'total_runs': 11,
            'total_wickets': 1,
            'total_overs': 1.0,
            'total_balls': 6,
            'status': 'completed',
            'opening_striker_id': opp1,
            'opening_non_striker_id': opp2,
            'opening_bowler_id': reviewerPlayerId,
          },
        ],
        'match_players': [
          {'match_id': completedMatchId, 'player_id': reviewerPlayerId, 'team_id': teamHawks, 'is_playing_xi': true, 'is_captain': true, 'is_wicket_keeper': false},
          {'match_id': completedMatchId, 'player_id': teammate1, 'team_id': teamHawks, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': false},
          {'match_id': completedMatchId, 'player_id': teammate2, 'team_id': teamHawks, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': true},
          {'match_id': completedMatchId, 'player_id': opp1, 'team_id': teamStrikers, 'is_playing_xi': true, 'is_captain': true, 'is_wicket_keeper': false},
          {'match_id': completedMatchId, 'player_id': opp2, 'team_id': teamStrikers, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': true},
          {'match_id': completedMatchId, 'player_id': opp3, 'team_id': teamStrikers, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': false},
        ],
        'deliveries': [
          // Innings 1 (17/1)
          {'id': '55555555-eeee-4555-8555-000000000001', 'match_id': completedMatchId, 'innings_id': inn1Id, 'over_number': 0, 'ball_number': 1, 'event_sequence': 1, 'sequence_in_over': 1, 'striker_id': reviewerPlayerId, 'non_striker_id': teammate1, 'bowler_id': opp3, 'runs_batter': 4, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': true, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000002', 'match_id': completedMatchId, 'innings_id': inn1Id, 'over_number': 0, 'ball_number': 2, 'event_sequence': 2, 'sequence_in_over': 2, 'striker_id': reviewerPlayerId, 'non_striker_id': teammate1, 'bowler_id': opp3, 'runs_batter': 6, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': true, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000003', 'match_id': completedMatchId, 'innings_id': inn1Id, 'over_number': 0, 'ball_number': 3, 'event_sequence': 3, 'sequence_in_over': 3, 'striker_id': reviewerPlayerId, 'non_striker_id': teammate1, 'bowler_id': opp3, 'runs_batter': 2, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000004', 'match_id': completedMatchId, 'innings_id': inn1Id, 'over_number': 0, 'ball_number': 4, 'event_sequence': 4, 'sequence_in_over': 4, 'striker_id': reviewerPlayerId, 'non_striker_id': teammate1, 'bowler_id': opp3, 'runs_batter': 1, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000005', 'match_id': completedMatchId, 'innings_id': inn1Id, 'over_number': 0, 'ball_number': 5, 'event_sequence': 5, 'sequence_in_over': 5, 'striker_id': teammate1, 'non_striker_id': reviewerPlayerId, 'bowler_id': opp3, 'runs_batter': 4, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': true, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000006', 'match_id': completedMatchId, 'innings_id': inn1Id, 'over_number': 0, 'ball_number': 6, 'event_sequence': 6, 'sequence_in_over': 6, 'striker_id': teammate1, 'non_striker_id': reviewerPlayerId, 'bowler_id': opp3, 'runs_batter': 0, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'wicket_type': 'bowled', 'dismissed_player_id': teammate1, 'created_at': nowIso},
          // Innings 2 (11/1)
          {'id': '55555555-eeee-4555-8555-000000000007', 'match_id': completedMatchId, 'innings_id': inn2Id, 'over_number': 0, 'ball_number': 1, 'event_sequence': 7, 'sequence_in_over': 1, 'striker_id': opp1, 'non_striker_id': opp2, 'bowler_id': reviewerPlayerId, 'runs_batter': 4, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': true, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000008', 'match_id': completedMatchId, 'innings_id': inn2Id, 'over_number': 0, 'ball_number': 2, 'event_sequence': 8, 'sequence_in_over': 2, 'striker_id': opp1, 'non_striker_id': opp2, 'bowler_id': reviewerPlayerId, 'runs_batter': 1, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000009', 'match_id': completedMatchId, 'innings_id': inn2Id, 'over_number': 0, 'ball_number': 3, 'event_sequence': 9, 'sequence_in_over': 3, 'striker_id': opp2, 'non_striker_id': opp1, 'bowler_id': reviewerPlayerId, 'runs_batter': 0, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'wicket_type': 'caught', 'dismissed_player_id': opp2, 'fielder_id': teammate1, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000010', 'match_id': completedMatchId, 'innings_id': inn2Id, 'over_number': 0, 'ball_number': 4, 'event_sequence': 10, 'sequence_in_over': 4, 'striker_id': opp3, 'non_striker_id': opp1, 'bowler_id': reviewerPlayerId, 'runs_batter': 6, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': true, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000011', 'match_id': completedMatchId, 'innings_id': inn2Id, 'over_number': 0, 'ball_number': 5, 'event_sequence': 11, 'sequence_in_over': 5, 'striker_id': opp3, 'non_striker_id': opp1, 'bowler_id': reviewerPlayerId, 'runs_batter': 0, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'created_at': nowIso},
          {'id': '55555555-eeee-4555-8555-000000000012', 'match_id': completedMatchId, 'innings_id': inn2Id, 'over_number': 0, 'ball_number': 6, 'event_sequence': 12, 'sequence_in_over': 6, 'striker_id': opp3, 'non_striker_id': opp1, 'bowler_id': reviewerPlayerId, 'runs_batter': 0, 'extras_type': 'none', 'extras_runs': 0, 'wide_runs': 0, 'no_ball_runs': 0, 'bye_runs': 0, 'leg_bye_runs': 0, 'penalty_runs': 0, 'is_legal': true, 'is_boundary_four': false, 'is_boundary_six': false, 'created_at': nowIso},
        ],
      });

      final restoreService = CloudRestoreService(db, client: mockClient);
      final result = await restoreService.restoreUserData(profileId);

      expect(result.isSuccess, isTrue, reason: result.errorMessage);
      expect(result.skippedMatches, isEmpty);
      expect(result.teamsRestored, equals(2));
      expect(result.playersRestored, equals(6));
      expect(result.matchesRestored, equals(2));
      expect(result.deliveriesRestored, equals(12));

      final stats = await PlayerStatsCalculator.loadCareerStatsForUser(
        db: db,
        teamRepo: TeamRepository(db),
        explicitPlayerId: reviewerPlayerId,
      );

      expect(stats.batting.matches, equals(1));
      expect(stats.batting.runs, equals(13));
      expect(stats.batting.ballsFaced, equals(4));
      expect(stats.batting.fours, equals(1));
      expect(stats.batting.sixes, equals(1));
      expect(stats.bowling.legalBalls, equals(6));
      expect(stats.bowling.runsConceded, equals(11));
      expect(stats.bowling.wickets, equals(1));
    });
  });
}
