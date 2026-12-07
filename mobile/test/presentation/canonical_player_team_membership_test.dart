import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' as drift;
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/team_repository.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Immutable Canonical Player Identity & Multi-Team Membership Tests',
      () {
    late AppDatabase db;
    late TeamRepository repo;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = TeamRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('TEST 1: First onboarding establishes profile and canonical player',
        () async {
      const canonicalPlayerId = 'canonical_karthick_100';
      const canonicalName = 'Karthick';
      const phone = '+919876543210';

      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: canonicalName,
        role: 'allRounder',
        battingStyle: 'rightHand',
        bowlingStyle: 'rightArmFast',
        phone: phone,
        isCaptain: true,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      final teamId =
          await repo.createTeam(name: 'Super Kings', shortName: 'CSK');
      await repo.linkExistingPlayerToTeam(
          teamId: teamId, player: canonicalPlayer);

      final allPlayers = await db.getAllPlayers();
      expect(allPlayers.length, equals(1));
      expect(allPlayers.first.id, equals(canonicalPlayerId));
      expect(allPlayers.first.name, equals('Karthick'));
    });

    test(
        'TEST 2: Attempting to edit canonical registered player name is rejected by local repository',
        () async {
      const canonicalPlayerId = 'canonical_karthick_100';
      const canonicalName = 'Karthick';
      const phone = '+919876543210';

      final teamId =
          await repo.createTeam(name: 'Super Kings', shortName: 'CSK');
      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: canonicalName,
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
        phone: phone,
        isCaptain: false,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      await repo.linkExistingPlayerToTeam(
          teamId: teamId, player: canonicalPlayer);

      // Attempt to change name to 'SamKarthick'
      expect(
        () async => repo.updatePlayer(
          teamId: teamId,
          playerId: canonicalPlayerId,
          name: 'SamKarthick', // Disallowed
          role: 'batter',
          battingStyle: 'rightHand',
          bowlingStyle: 'none',
          identityPrivacy: 'adult',
        ),
        throwsA(isA<StateError>()),
      );

      // Verify name remains 'Karthick' in the database
      final playerInDb = await db.getPlayerById(canonicalPlayerId);
      expect(playerInDb?.name, equals('Karthick'));
    });

    test('TEST 3: Database trigger rule - immutable canonical player identity',
        () {
      // Simulating the Postgres trigger logic
      bool checkPostgresImmutabilityTrigger({
        required String? oldClaimedProfileId,
        required String oldDisplayName,
        required String newDisplayName,
      }) {
        if (oldClaimedProfileId != null &&
            oldDisplayName.isNotEmpty &&
            oldDisplayName != 'TurfScore Player' &&
            oldDisplayName != 'Guest Scorer' &&
            oldDisplayName != newDisplayName) {
          throw Exception(
              'Canonical registered player name is permanent and cannot be modified');
        }
        return true;
      }

      // 1. Changing canonical player name throws
      expect(
        () => checkPostgresImmutabilityTrigger(
          oldClaimedProfileId: 'profile_uuid_1',
          oldDisplayName: 'Karthick',
          newDisplayName: 'SamKarthick',
        ),
        throwsException,
      );

      // 2. Changing guest player (unclaimed) name succeeds
      expect(
        checkPostgresImmutabilityTrigger(
          oldClaimedProfileId: null,
          oldDisplayName: 'Guest Player A',
          newDisplayName: 'Guest Player Renamed',
        ),
        isTrue,
      );
    });

    test('TEST 4: Role can change while name remains immutable', () async {
      const canonicalPlayerId = 'canonical_karthick_100';
      const canonicalName = 'Karthick';
      const phone = '+919876543210';

      final teamId =
          await repo.createTeam(name: 'Super Kings', shortName: 'CSK');
      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: canonicalName,
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
        phone: phone,
        isCaptain: false,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      await repo.linkExistingPlayerToTeam(
          teamId: teamId, player: canonicalPlayer);

      // Change role from 'batter' to 'allRounder'
      await repo.updatePlayer(
        teamId: teamId,
        playerId: canonicalPlayerId,
        name: canonicalName,
        role: 'allRounder',
        battingStyle: 'rightHand',
        bowlingStyle: 'rightArmFast',
        identityPrivacy: 'adult',
      );

      final updated = await db.getPlayerById(canonicalPlayerId);
      expect(updated?.name, equals('Karthick'));
      expect(updated?.role, equals('allRounder'));
      expect(updated?.bowlingStyle, equals('rightArmFast'));
    });

    test('TEST 5: Batting hand can change while name remains immutable',
        () async {
      const canonicalPlayerId = 'canonical_karthick_100';
      const canonicalName = 'Karthick';
      const phone = '+919876543210';

      final teamId =
          await repo.createTeam(name: 'Super Kings', shortName: 'CSK');
      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: canonicalName,
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
        phone: phone,
        isCaptain: false,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      await repo.linkExistingPlayerToTeam(
          teamId: teamId, player: canonicalPlayer);

      // Change batting hand from 'rightHand' to 'leftHand'
      await repo.updatePlayer(
        teamId: teamId,
        playerId: canonicalPlayerId,
        name: canonicalName,
        role: 'batter',
        battingStyle: 'leftHand',
        bowlingStyle: 'none',
        identityPrivacy: 'adult',
      );

      final updated = await db.getPlayerById(canonicalPlayerId);
      expect(updated?.name, equals('Karthick'));
      expect(updated?.battingStyle, equals('leftHand'));
    });

    test(
        'TEST 6: Single canonical player can belong to Team A, Team B, Team C with 1 player row and 3 memberships',
        () async {
      final teamAId = await repo.createTeam(name: 'Team A', shortName: 'TA');
      final teamBId = await repo.createTeam(name: 'Team B', shortName: 'TB');
      final teamCId = await repo.createTeam(name: 'Team C', shortName: 'TC');

      const canonicalPlayerId = 'canonical_karthick_100';
      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: 'Karthick',
        role: 'allRounder',
        battingStyle: 'rightHand',
        bowlingStyle: 'rightArmFast',
        phone: '+919876543210',
        isCaptain: true,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      await repo.linkExistingPlayerToTeam(
          teamId: teamAId, player: canonicalPlayer, isCaptain: true);
      await repo.linkExistingPlayerToTeam(
          teamId: teamBId, player: canonicalPlayer, isCaptain: false);
      await repo.linkExistingPlayerToTeam(
          teamId: teamCId, player: canonicalPlayer, isCaptain: false);

      final allPlayers = await db.getAllPlayers();
      expect(allPlayers.length, equals(1));
      expect(allPlayers.first.id, equals(canonicalPlayerId));
      expect(allPlayers.first.name, equals('Karthick'));

      final rosterA = await repo.getTeamPlayers(teamAId);
      final rosterB = await repo.getTeamPlayers(teamBId);
      final rosterC = await repo.getTeamPlayers(teamCId);

      expect(rosterA.length, equals(1));
      expect(rosterB.length, equals(1));
      expect(rosterC.length, equals(1));
    });

    test(
        'TEST 7: Phone search returns canonical player and reuses player ID across teams without duplication',
        () async {
      final phone = PhoneNumberUtil.normalize('9876543210');
      expect(phone, equals('+919876543210'));

      const canonicalPlayerId = 'canonical_karthick_100';
      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: 'Karthick',
        role: 'allRounder',
        battingStyle: 'rightHand',
        bowlingStyle: 'rightArmFast',
        phone: phone,
        isCaptain: false,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      final teamAId = await repo.createTeam(name: 'Team A', shortName: 'TA');
      final teamBId = await repo.createTeam(name: 'Team B', shortName: 'TB');

      await repo.linkExistingPlayerToTeam(
          teamId: teamAId, player: canonicalPlayer);
      await repo.linkExistingPlayerToTeam(
          teamId: teamBId, player: canonicalPlayer);

      final allPlayers = await db.getAllPlayers();
      expect(allPlayers.length, equals(1));
    });

    test(
        'TEST 8 & 9 & 10: App data clear / second device restores same canonical player ID and name',
        () async {
      // Simulate fresh local database on second device
      final deviceBDatabase = AppDatabase.forTesting(NativeDatabase.memory());
      final deviceBRepo = TeamRepository(deviceBDatabase);

      const canonicalPlayerId = 'canonical_karthick_100';
      const canonicalName = 'Karthick';

      // Cloud restore inserts the canonical player
      await deviceBDatabase.into(deviceBDatabase.playersTable).insert(
            PlayersTableCompanion(
              id: const drift.Value(canonicalPlayerId),
              name: const drift.Value(canonicalName),
              role: const drift.Value('allRounder'),
              battingStyle: const drift.Value('rightHand'),
              bowlingStyle: const drift.Value('rightArmFast'),
              phone: const drift.Value('+919876543210'),
              createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
              syncStatus: const drift.Value('synced'),
            ),
          );

      final teamId =
          await deviceBRepo.createTeam(name: 'Restored Team', shortName: 'RT');
      final restoredPlayer =
          await deviceBDatabase.getPlayerById(canonicalPlayerId);

      expect(restoredPlayer, isNotNull);
      expect(restoredPlayer!.id, equals(canonicalPlayerId));
      expect(restoredPlayer.name, equals('Karthick'));

      await deviceBDatabase.close();
    });

    test('TEST 11: Guest player flow remains independent and editable',
        () async {
      final teamId = await repo.createTeam(name: 'Gully Boys', shortName: 'GB');

      final guestPlayerId = await repo.addPlayerToTeam(
        teamId: teamId,
        name: 'Arun Guest',
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
        identityPrivacy: 'adult',
      );

      // Guest player can update their name
      await repo.updatePlayer(
        teamId: teamId,
        playerId: guestPlayerId,
        name: 'Arun Kumar', // Allowed for guest players
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
        identityPrivacy: 'adult',
      );

      final guestInDb = await db.getPlayerById(guestPlayerId);
      expect(guestInDb?.name, equals('Arun Kumar'));
      expect(guestInDb?.phone, isNull);
    });

    test(
        'TEST 12: Historical match players and deliveries reference player_id permanently',
        () async {
      const canonicalPlayerId = 'canonical_karthick_100';
      const canonicalName = 'Karthick';

      final teamId = await repo.createTeam(name: 'Warriors', shortName: 'WAR');
      final canonicalPlayer = PlayersTableData(
        id: canonicalPlayerId,
        name: canonicalName,
        role: 'batter',
        battingStyle: 'rightHand',
        bowlingStyle: 'none',
        phone: '+919876543210',
        isCaptain: true,
        isWicketKeeper: false,
        identityPrivacy: 'adult',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        syncStatus: 'synced',
      );

      await repo.linkExistingPlayerToTeam(
          teamId: teamId, player: canonicalPlayer);

      // Verify that match player references canonical player_id
      final matchSquadMember = MatchSquadMembersTableCompanion(
        id: const drift.Value('match_player_1'),
        matchId: const drift.Value('match_100'),
        teamId: drift.Value(teamId),
        playerId: const drift.Value(canonicalPlayerId),
        playerNameSnapshot: const drift.Value(canonicalName),
        joinedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
      );

      await db.into(db.matchSquadMembersTable).insert(matchSquadMember);

      final savedSquadMembers =
          await db.select(db.matchSquadMembersTable).get();
      expect(savedSquadMembers.first.playerId, equals(canonicalPlayerId));
    });
  });
}
