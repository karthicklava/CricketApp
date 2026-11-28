import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/team_repository.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';
import 'package:cricket_scorer/presentation/teams/add_players_screen.dart';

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
  }) async {
    onCodeSent('mock_vid', 123456);
  }
  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    final user = AuthUser(
      id: 'fb_karthick_123',
      phoneNumber: phoneNumber,
      displayName: 'Karthick',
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

  group('TurfScore Canonical Player, RPC & Add Myself Architecture Tests', () {
    late AppDatabase db;
    late SharedPreferences prefs;
    late MockAuthService mockAuthService;
    late AuthRepository authRepo;
    late SyncManager syncManager;
    late TeamRepository teamRepo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      mockAuthService = MockAuthService();
      authRepo = AuthRepository(prefs, authService: mockAuthService, db: db);
      syncManager = SyncManager(db);
      teamRepo = TeamRepository(db, syncManager: syncManager, prefs: prefs);

      // Create Team A and Team B
      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('team_a_100'),
          name: const drift.Value('Chennai Super Stars'),
          shortName: const drift.Value('CSS'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('team_b_200'),
          name: const drift.Value('Bangalore Blasters'),
          shortName: const drift.Value('BGB'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('TEST 1 & 2 & 3: Phone Normalization and Search Payload Formats', () {
      // Test normalization handles all Indian formats
      expect(PhoneNumberUtil.normalize('+919677077468'), equals('+919677077468'));
      expect(PhoneNumberUtil.normalize('919677077468'), equals('+919677077468'));
      expect(PhoneNumberUtil.normalize('9677077468'), equals('+919677077468'));
      expect(PhoneNumberUtil.normalize('  +91 96770 77468  '), equals('+919677077468'));

      // Unknown invalid formats
      expect(PhoneNumberUtil.normalize('12345'), isEmpty);
    });

    test('TEST 6 & 8 & 9: Add Myself adds canonical player across multiple teams with team-specific captaincy', () async {
      // 1. Authenticate user Karthick
      await authRepo.verifyPhoneOtp(
        verificationId: 'v1',
        otpToken: '123456',
        phone: '+919677077468',
      );

      // 2. Add Myself to Team A as Captain
      final resultA = await teamRepo.addCurrentUserToTeam(
        teamId: 'team_a_100',
        isCaptain: true,
        isWicketKeeper: false,
      );

      expect(resultA.success, isTrue);
      expect(resultA.alreadyAdded, isFalse);
      expect(resultA.player, isNotNull);
      final canonicalPlayerId = resultA.player!.id;

      // Verify Team A membership
      final teamAPlayers = await db.getTeamPlayers('team_a_100');
      expect(teamAPlayers.length, equals(1));
      expect(teamAPlayers.first.id, equals(canonicalPlayerId));
      expect(teamAPlayers.first.name, equals('Karthick'));

      // Verify Team A default captain
      final teamA = await db.getTeamById('team_a_100');
      expect(teamA?.defaultCaptainId, equals(canonicalPlayerId));

      // 3. TEST 7: Add Myself twice to Team A prevents duplicate membership
      final resultADup = await teamRepo.addCurrentUserToTeam(
        teamId: 'team_a_100',
        isCaptain: false,
      );
      expect(resultADup.success, isTrue);
      expect(resultADup.alreadyAdded, isTrue);
      final teamAPlayersAfterDup = await db.getTeamPlayers('team_a_100');
      expect(teamAPlayersAfterDup.length, equals(1));

      // 4. TEST 8: Add Myself to Team B (Same Canonical Player, NOT Captain)
      final resultB = await teamRepo.addCurrentUserToTeam(
        teamId: 'team_b_200',
        isCaptain: false,
        isWicketKeeper: true,
      );
      expect(resultB.success, isTrue);
      expect(resultB.alreadyAdded, isFalse);
      expect(resultB.player!.id, equals(canonicalPlayerId)); // SAME player_id

      // Verify only ONE player exists in database table
      final allPlayersInDb = await db.getAllPlayers();
      expect(allPlayersInDb.length, equals(1));
      expect(allPlayersInDb.first.id, equals(canonicalPlayerId));

      // Verify Team B membership has the player
      final teamBPlayers = await db.getTeamPlayers('team_b_200');
      expect(teamBPlayers.length, equals(1));
      expect(teamBPlayers.first.id, equals(canonicalPlayerId));

      // Verify Team B captain is NOT set
      final teamB = await db.getTeamById('team_b_200');
      expect(teamB?.defaultCaptainId, isNull);
    });

    test('TEST 4 & 5: Adding registered player links existing player without duplicate rows', () async {
      // Create canonical registered player Dhoni
      final registeredPlayer = PlayersTableData(
        id: 'player_canonical_dhoni_7',
        name: 'MS Dhoni',
        phone: '+919876543210',
        role: 'wicketKeeperBatter',
        battingStyle: 'rightHanded',
        bowlingStyle: 'none',
        jerseyNumber: '7',
        isCaptain: false,
        isWicketKeeper: true,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      // Add to Team A
      await teamRepo.linkExistingPlayerToTeam(
        teamId: 'team_a_100',
        player: registeredPlayer,
        isCaptain: true,
        isWicketKeeper: true,
      );

      final teamAPlayers = await db.getTeamPlayers('team_a_100');
      expect(teamAPlayers.length, equals(1));
      expect(teamAPlayers.first.id, equals('player_canonical_dhoni_7'));

      // Link again to Team A (idempotent)
      await teamRepo.linkExistingPlayerToTeam(
        teamId: 'team_a_100',
        player: registeredPlayer,
        isCaptain: true,
        isWicketKeeper: true,
      );

      final teamAPlayersAfter = await db.getTeamPlayers('team_a_100');
      expect(teamAPlayersAfter.length, equals(1));

      // Verify only 1 player row in database
      final allPlayers = await db.getAllPlayers();
      expect(allPlayers.length, equals(1));
    });

    test('TEST 10 & 11: Guest player creation and logout isolation', () async {
      // 1. Signed-in user creates data
      await authRepo.verifyPhoneOtp(
        verificationId: 'v1',
        otpToken: '123456',
        phone: '+919677077468',
      );
      await teamRepo.addCurrentUserToTeam(teamId: 'team_a_100');

      expect((await db.getTeamPlayers('team_a_100')).length, equals(1));
      expect((await db.getAllTeams()).length, equals(2));

      // 2. Logout clears local dataset for Guest isolation
      await authRepo.signOut();

      expect((await db.getAllTeams()).length, equals(0));
      expect((await db.getAllPlayers()).length, equals(0));

      // 3. Guest user can independently create guest teams and guest players
      final guestTeamId = await teamRepo.createTeam(
        name: 'Guest Warriors',
        shortName: 'GW',
      );
      final guestPlayerId = await teamRepo.addPlayerToTeam(
        teamId: guestTeamId,
        name: 'Guest Player 1',
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
      );

      final guestTeamPlayers = await db.getTeamPlayers(guestTeamId);
      expect(guestTeamPlayers.length, equals(1));
      expect(guestTeamPlayers.first.id, equals(guestPlayerId));
      expect(guestTeamPlayers.first.name, equals('Guest Player 1'));
    });

    testWidgets('TEST UI: AddPlayersScreen renders Add Myself, Add from TurfScore and Add Guest Player', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            teamRepositoryProvider.overrideWithValue(teamRepo),
          ],
          child: const MaterialApp(
            home: AddPlayersScreen(teamId: 'team_a_100'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify all 3 options are displayed
      expect(find.text('Add Myself'), findsOneWidget);
      expect(find.text('Add from TurfScore'), findsOneWidget);
      expect(find.text('Add Guest Player'), findsWidgets);

      // Verify Add Myself option has description
      expect(find.text('Add your TurfScore profile to this team'), findsOneWidget);
    });
  });
}
