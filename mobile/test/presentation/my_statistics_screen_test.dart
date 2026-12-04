import 'package:cricket_scorer/data/sync/cloud_restore_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/team_repository.dart';
import 'package:cricket_scorer/data/stats/player_stats_calculator.dart';
import 'package:cricket_scorer/presentation/profile/my_statistics_screen.dart';

class MockAuthService implements AuthService {
  AuthUser? currentUser;
  @override
  Future<void> initialize() async {}
  @override
  AuthUser? getCurrentUser() => currentUser;
  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(currentUser);
  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {}
  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    final user = AuthUser(
      id: 'fb_user_9876',
      phoneNumber: phoneNumber,
      displayName: 'Karthick User',
      mode: AuthMode.authenticated,
    );
    currentUser = user;
    return user;
  }
  @override
  Future<void> signOut() async {
    currentUser = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('explains empty statistics while cloud scorecards are pending',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        matchesAwaitingCloudReconciliationProvider.overrideWith((ref) => 4),
        playerCareerStatsProvider.overrideWith(
          (ref) async => const PlayerCareerStats(claimedPlayerIds: []),
        ),
      ],
      child: const MaterialApp(home: MyStatisticsScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Match history is still pending'), findsOneWidget);
    expect(find.text('No cricket history yet'), findsNothing);
  });

  group('My Statistics Dynamic Computation & Screen Tests', () {
    late AppDatabase db;
    late SharedPreferences prefs;
    late MockAuthService mockAuth;
    late AuthRepository authRepo;
    late TeamRepository teamRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      mockAuth = MockAuthService();
      authRepo = AuthRepository(prefs, authService: mockAuth, db: db);
      teamRepo = TeamRepository(db, prefs: prefs);

      // Authenticate user
      await authRepo.verifyPhoneOtp(
        verificationId: 'vid',
        otpToken: '123456',
        phone: '+919876543210',
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('TEST 1: Dynamic career statistics calculation for player with completed matches', () async {
      // 1. Resolve canonical player
      final canonicalPlayer = await teamRepo.getCurrentUserCanonicalPlayer();
      expect(canonicalPlayer, isNotNull);
      final playerId = canonicalPlayer!.id;

      // 2. Create Completed Match
      const matchId = 'match_stats_100';
      await db.createMatch(
        MatchesTableCompanion(
          id: const drift.Value(matchId),
          teamAId: const drift.Value('team_a'),
          teamBId: const drift.Value('team_b'),
          format: const drift.Value('t20'),
          scheduledAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
          currentScorerDeviceId: const drift.Value('dev_1'),
          status: const drift.Value('completed'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      // 3. Insert Deliveries where canonical player is striker and bowler
      // Delivery 1: Player hits a FOUR
      await db.into(db.deliveriesTable).insert(
        DeliveriesTableCompanion(
          eventId: const drift.Value('del_1'),
          matchId: const drift.Value(matchId),
          inningsId: const drift.Value('inn_1'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(1),
          eventSequence: const drift.Value(1),
          scorerDeviceId: const drift.Value('dev_1'),
          strikerId: drift.Value(playerId),
          nonStrikerId: const drift.Value('other_batter'),
          bowlerId: const drift.Value('opp_bowler'),
          runsBatter: const drift.Value(4),
          isBoundaryFour: const drift.Value(true),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value(''),
          clientTimestamp: const drift.Value(1000),
        ),
      );

      // Delivery 2: Player hits a SIX
      await db.into(db.deliveriesTable).insert(
        DeliveriesTableCompanion(
          eventId: const drift.Value('del_2'),
          matchId: const drift.Value(matchId),
          inningsId: const drift.Value('inn_1'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(2),
          eventSequence: const drift.Value(2),
          scorerDeviceId: const drift.Value('dev_1'),
          strikerId: drift.Value(playerId),
          nonStrikerId: const drift.Value('other_batter'),
          bowlerId: const drift.Value('opp_bowler'),
          runsBatter: const drift.Value(6),
          isBoundarySix: const drift.Value(true),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value(''),
          clientTimestamp: const drift.Value(1001),
        ),
      );

      // Delivery 3: Player bowls and takes a WICKET
      await db.into(db.deliveriesTable).insert(
        DeliveriesTableCompanion(
          eventId: const drift.Value('del_3'),
          matchId: const drift.Value(matchId),
          inningsId: const drift.Value('inn_2'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(1),
          eventSequence: const drift.Value(1),
          scorerDeviceId: const drift.Value('dev_1'),
          strikerId: const drift.Value('opp_batter_1'),
          nonStrikerId: const drift.Value('opp_batter_2'),
          bowlerId: drift.Value(playerId),
          runsBatter: const drift.Value(0),
          wicketType: const drift.Value('bowled'),
          dismissedPlayerId: const drift.Value('opp_batter_1'),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value(''),
          clientTimestamp: const drift.Value(2000),
        ),
      );

      // Delivery 4: Player takes a CATCH as fielder
      await db.into(db.deliveriesTable).insert(
        DeliveriesTableCompanion(
          eventId: const drift.Value('del_4'),
          matchId: const drift.Value(matchId),
          inningsId: const drift.Value('inn_2'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(2),
          eventSequence: const drift.Value(2),
          scorerDeviceId: const drift.Value('dev_1'),
          strikerId: const drift.Value('opp_batter_3'),
          nonStrikerId: const drift.Value('opp_batter_2'),
          bowlerId: const drift.Value('other_bowler'),
          runsBatter: const drift.Value(0),
          wicketType: const drift.Value('caught'),
          dismissedPlayerId: const drift.Value('opp_batter_3'),
          fielderId: drift.Value(playerId),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value(''),
          clientTimestamp: const drift.Value(2001),
        ),
      );

      // 4. Compute career statistics
      final stats = await PlayerStatsCalculator.loadCareerStatsForUser(
        db: db,
        teamRepo: teamRepo,
      );

      expect(stats.isEmpty, isFalse);
      expect(stats.batting.matches, equals(1));
      expect(stats.batting.runs, equals(10)); // 4 + 6
      expect(stats.batting.ballsFaced, equals(2));
      expect(stats.batting.fours, equals(1));
      expect(stats.batting.sixes, equals(1));
      expect(stats.batting.highestScoreString, equals('10*'));

      expect(stats.bowling.matches, equals(1));
      expect(stats.bowling.wickets, equals(1));
      expect(stats.bowling.runsConceded, equals(0));
      expect(stats.bowling.oversFormatted, equals('0.1'));

      expect(stats.fielding.catches, equals(1));
    });

    testWidgets('TEST 2: MyStatisticsScreen dynamically displays stats', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      // 1. Resolve canonical player
      final canonicalPlayer = await teamRepo.getCurrentUserCanonicalPlayer();
      final playerId = canonicalPlayer!.id;

      // 2. Create Completed Match with deliveries
      const matchId = 'match_stats_200';
      await db.createMatch(
        MatchesTableCompanion(
          id: const drift.Value(matchId),
          teamAId: const drift.Value('team_a'),
          teamBId: const drift.Value('team_b'),
          format: const drift.Value('t20'),
          scheduledAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
          currentScorerDeviceId: const drift.Value('dev_1'),
          status: const drift.Value('completed'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      await db.into(db.deliveriesTable).insert(
        DeliveriesTableCompanion(
          eventId: const drift.Value('del_widget_1'),
          matchId: const drift.Value(matchId),
          inningsId: const drift.Value('inn_1'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(1),
          eventSequence: const drift.Value(1),
          scorerDeviceId: const drift.Value('dev_1'),
          strikerId: const drift.Value('historical-alias'),
          nonStrikerId: const drift.Value('other_batter'),
          bowlerId: const drift.Value('opp_bowler'),
          runsBatter: const drift.Value(50),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value(''),
          clientTimestamp: const drift.Value(1000),
        ),
      );

      await prefs.setStringList(historicalPlayerIdsPreferenceKey('fb_user_9876'),
          [playerId, 'historical-alias']);

      // 3. Render MyStatisticsScreen with the server-confirmed alias.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            teamRepositoryProvider.overrideWithValue(teamRepo),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                authRepo, AuthState.authenticated(mockAuth.currentUser!))),
          ],
          child: const MaterialApp(
            home: MyStatisticsScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify that My Statistics rendered career statistics header
      expect(find.text('My Statistics'), findsOneWidget);
      expect(find.text('Runs'), findsWidgets);
      expect(find.text('50'), findsWidgets); // 50 runs in header and batting tab
      expect(find.text('High Score'), findsOneWidget);
      expect(find.text('Batting'), findsOneWidget);
      expect(find.text('Bowling'), findsOneWidget);
      expect(find.text('Fielding'), findsOneWidget);

      await tester.tap(find.text('Bowling'));
      await tester.pumpAndSettle();
      expect(find.text('Bowling performance'), findsOneWidget);
      expect(find.text('Best bowling'), findsOneWidget);

      await tester.tap(find.text('Fielding'));
      await tester.pumpAndSettle();
      expect(find.text('Fielding dismissals'), findsOneWidget);
      expect(find.text('Catches'), findsOneWidget);
    });
  });
}
