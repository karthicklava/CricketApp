import 'dart:convert';

import 'package:cricket_scorer/core/privacy/player_identity_privacy.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late SyncManager syncManager;
  late GuestBackupService service;

  setUp(() {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    syncManager = SyncManager(database, null, 'http://localhost:3000/api/v1');
    service = GuestBackupService(database, syncManager);
  });

  tearDown(() async {
    syncManager.dispose();
    await database.close();
  });

  test('legacy unknown stays held while standard age-unknown data backs up',
      () async {
    await database.createTeam(TeamsTableCompanion.insert(
      id: 'youth-team',
      name: 'Youth squad',
      shortName: 'YS',
      createdAt: 1,
    ));
    await database.createTeam(TeamsTableCompanion.insert(
      id: 'adult-team',
      name: 'Adult squad',
      shortName: 'AS',
      createdAt: 1,
    ));
    await database.createPlayer(PlayersTableCompanion.insert(
      id: 'unknown-player',
      name: 'Private Player 42',
      phone: const Value(null),
      createdAt: 1,
    ));
    await database.createPlayer(PlayersTableCompanion.insert(
      id: 'adult-player',
      name: 'Adult Player',
      identityPrivacy: const Value(PlayerIdentityPrivacy.adult),
      createdAt: 1,
    ));
    await database.createTeam(TeamsTableCompanion.insert(
      id: 'standard-team',
      name: 'Standard squad',
      shortName: 'SS',
      createdAt: 1,
    ));
    await database.createPlayer(PlayersTableCompanion.insert(
      id: 'standard-player',
      name: 'Age Unknown Player',
      phone: const Value('+919999999999'),
      identityPrivacy: const Value(PlayerIdentityPrivacy.standard),
      createdAt: 1,
    ));
    await database.createPlayer(PlayersTableCompanion.insert(
      id: 'known-minor-player',
      name: 'Private Player 43',
      identityPrivacy: const Value(PlayerIdentityPrivacy.knownMinor),
      createdAt: 1,
    ));
    await database.addPlayerToTeam('youth-team', 'unknown-player');
    await database.addPlayerToTeam('adult-team', 'adult-player');
    await database.addPlayerToTeam('standard-team', 'standard-player');
    await database.addPlayerToTeam('youth-team', 'known-minor-player');
    await database.createMatch(MatchesTableCompanion.insert(
      id: 'private-match',
      teamAId: 'youth-team',
      teamBId: 'adult-team',
      teamASquadJson: Value(jsonEncode(['unknown-player'])),
      teamBSquadJson: Value(jsonEncode(['adult-player'])),
      scheduledAt: 1,
      currentScorerDeviceId: 'device',
      createdAt: 1,
    ));
    await database.createMatch(MatchesTableCompanion.insert(
      id: 'standard-match',
      teamAId: 'standard-team',
      teamBId: 'adult-team',
      teamASquadJson: Value(jsonEncode(['standard-player'])),
      teamBSquadJson: Value(jsonEncode(['adult-player'])),
      scheduledAt: 1,
      currentScorerDeviceId: 'device',
      createdAt: 1,
    ));
    await database.createMatch(MatchesTableCompanion.insert(
      id: 'previously-restricted-match',
      teamAId: 'standard-team',
      teamBId: 'adult-team',
      teamASquadJson: Value(jsonEncode(['standard-player'])),
      teamBSquadJson: Value(jsonEncode(['adult-player'])),
      privacyLocalOnly: const Value(true),
      scheduledAt: 1,
      currentScorerDeviceId: 'device',
      createdAt: 1,
    ));

    final discovered = await service.discoverLocalGuestData();
    final eligible = service.filterForCloudBackup(discovered);

    expect(discovered.players, hasLength(4));
    expect(eligible.players.map((player) => player.id),
        containsAll(['adult-player', 'standard-player']));
    expect(eligible.players.singleWhere((p) => p.id == 'standard-player').phone,
        '+919999999999');
    expect(eligible.teams.map((team) => team.id),
        containsAll(['adult-team', 'standard-team']));
    expect(eligible.teamMembers.map((member) => member.playerId),
        containsAll(['adult-player', 'standard-player']));
    expect(eligible.matches.map((match) => match.id), ['standard-match']);
    expect((await database.getPlayerById('standard-player'))!.name,
        'Age Unknown Player');
    expect(
        (await database.getMatchById('previously-restricted-match'))!
            .privacyLocalOnly,
        isTrue);
    expect(service.lastExcludedPrivateDataCount, greaterThan(0));
    expect((await database.getPlayerById('unknown-player'))!.name,
        'Private Player 42');
    expect((await database.getMatchById('private-match'))!.privacyLocalOnly,
        isFalse);

    final withStaleMembership = DiscoveredGuestData(
      players: [
        (await database.getPlayerById('adult-player'))!,
      ],
      teams: [
        (await database.getTeamById('adult-team'))!,
      ],
      teamMembers: [
        TeamMembersTableData(
          teamId: 'adult-team',
          playerId: 'missing-player-row',
          isActive: true,
          joinedAt: 1,
          removedAt: null,
        ),
      ],
      matches: const [],
      matchSquadMembers: const [],
      deliveries: const [],
    );
    expect(service.filterForCloudBackup(withStaleMembership).teams, isEmpty);

    expect(
      await database.isCloudOperationPrivacyBlocked(
        entityType: 'player',
        entityId: 'unknown-player',
        matchId: '',
        payload: const {},
      ),
      isTrue,
    );
    expect(
      await database.isCloudOperationPrivacyBlocked(
        entityType: 'player',
        entityId: 'missing-player-row',
        matchId: '',
        payload: const {},
      ),
      isTrue,
    );
    await database.markMatchPrivacyLocalOnly('private-match');
    expect(
      await database.isCloudOperationPrivacyBlocked(
        entityType: 'delivery',
        entityId: 'delivery-id',
        matchId: 'private-match',
        dependencyEntityId: 'private-match',
        payload: const {},
      ),
      isTrue,
    );
  });
}
