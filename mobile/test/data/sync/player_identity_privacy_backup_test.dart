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

  test('unknown identity stays neutral, local-only, and out of guest backup',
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
    await database.addPlayerToTeam('youth-team', 'unknown-player');
    await database.addPlayerToTeam('adult-team', 'adult-player');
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

    final discovered = await service.discoverLocalGuestData();
    final eligible = service.filterForCloudBackup(discovered);

    expect(discovered.players, hasLength(2));
    expect(eligible.players.map((player) => player.id), ['adult-player']);
    expect(eligible.players.single.phone, isNull);
    expect(eligible.teams.map((team) => team.id), ['adult-team']);
    expect(eligible.teamMembers.map((member) => member.playerId),
        ['adult-player']);
    expect(eligible.matches, isEmpty);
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
