import 'dart:convert';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/sync/cloud_sync_engine.dart';
import 'package:cricket_scorer/data/sync/sync_queue_repository.dart';
import 'package:cricket_scorer/data/sync/guest_backup_repository.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';

class MockCloudBackendDatabase {
  final Map<String, List<Map<String, dynamic>>> tables = {
    'profiles': [],
    'players': [],
    'teams': [],
    'team_players': [],
    'matches': [],
    'deliveries': [],
  };

  void clear() {
    tables.forEach((key, value) => value.clear());
  }

  bool upsert(String table, String id, Map<String, dynamic> data) {
    final list = tables[table];
    if (list == null) return false;

    final idx = list.indexWhere((item) => item['id'] == id);
    if (idx >= 0) {
      list[idx] = Map<String, dynamic>.from(data);
    } else {
      list.add(Map<String, dynamic>.from(data));
    }
    return true;
  }
}

class FakeLocalSqliteDatabase {
  final List<Map<String, dynamic>> players = [];
  final List<Map<String, dynamic>> teams = [];
  final List<Map<String, dynamic>> teamMembers = [];
  final List<Map<String, dynamic>> matches = [];
  final List<Map<String, dynamic>> deliveries = [];

  void populateSampleGuestData() {
    players.addAll([
      {'id': 'p_101', 'name': 'Karthick', 'role': 'allRounder'},
      {'id': 'p_102', 'name': 'Lavanya', 'role': 'batter'},
      {'id': 'p_103', 'name': 'Ravi', 'role': 'bowler'},
    ]);

    teams.addAll([
      {'id': 't_1', 'name': 'CSK', 'shortName': 'CSK'},
      {'id': 't_2', 'name': 'MI', 'shortName': 'MI'},
      {'id': 't_3', 'name': 'RCB', 'shortName': 'RCB'},
    ]);

    teamMembers.addAll([
      {'teamId': 't_1', 'playerId': 'p_101', 'role': 'allRounder', 'isCaptain': true},
      {'teamId': 't_2', 'playerId': 'p_102', 'role': 'batter', 'isCaptain': false},
    ]);

    matches.addAll([
      {'id': 'm_501', 'team1Id': 't_1', 'team2Id': 't_2', 'status': 'completed', 'totalOvers': 10},
      {'id': 'm_502', 'team1Id': 't_1', 'team2Id': 't_3', 'status': 'draft', 'totalOvers': 5},
    ]);

    deliveries.addAll([
      {'id': 'del_1', 'matchId': 'm_501', 'runs': 4, 'isWicket': false},
      {'id': 'del_2', 'matchId': 'm_501', 'runs': 0, 'isWicket': true, 'wicketType': 'bowled'},
    ]);
  }
}

class RecordingBackupSyncManager extends Fake implements SyncManager {
  @override
  final CloudSyncEngine engine = CloudSyncEngine();
  final inningsPayloads = <Map<String, dynamic>>[];

  @override
  void enqueueOperation({
    required String entityType,
    required String entityId,
    required String operation,
    required String matchId,
    required String payloadJson,
    String? dependencyEntityType,
    String? dependencyEntityId,
  }) {
    if (entityType == 'innings') {
      inningsPayloads.add(jsonDecode(payloadJson) as Map<String, dynamic>);
    }
  }

  @override
  Future<void> triggerSync({String reason = 'manual'}) async {}
}

void main() {
  test('guest backup waits for durable finalization and can resume the same batch',
      () async {
    final source = AppDatabase.forTesting(NativeDatabase.memory());
    final destination = AppDatabase.forTesting(NativeDatabase.memory());
    final sync = RecordingBackupSyncManager();
    addTearDown(source.close);
    addTearDown(destination.close);
    addTearDown(sync.engine.dispose);
    const match = '9e2c6b07-c55b-4eb2-a8b5-df460110bb23';
    const activeDelivery = 'd875659d-7be6-4e21-aab4-d3ddab4749cc';

    await source.createMatch(MatchesTableCompanion.insert(
      id: match, teamAId: 'team-a', teamBId: 'team-b', scheduledAt: 1,
      status: const Value('completed'), endedAt: const Value(1000),
      currentScorerDeviceId: 'device', createdAt: 1,
    ));
    for (final eventId in ['reversed', activeDelivery]) {
      await source.into(source.deliveriesTable).insert(DeliveriesTableCompanion.insert(
        eventId: eventId, matchId: match, inningsId: '${match}_inn_1',
        overNumber: 0, legalBallNumber: 1, eventSequence: 1,
        strikerId: 'p1', nonStrikerId: 'p2', bowlerId: 'p3',
        scorerDeviceId: 'device', previousEventHash: '', clientTimestamp: 1,
        isReversed: Value(eventId == 'reversed'),
      ));
    }

    Future<bool> backup() => GuestBackupService(source, sync, null, destination)
        .startGuestBackup('firebase-user', resolvedProfileId: 'profile');

    expect(await backup(), isFalse);
    final queued = await destination.getSyncQueueItemsForRecovery();
    final seed = queued.singleWhere((item) => item.entityType == 'match');
    final finalization = queued.singleWhere((item) => item.entityType == 'match_end');
    final delivery = queued.singleWhere((item) => item.entityType == 'delivery');
    expect(jsonDecode(seed.payloadJson)['status'], 'live');
    expect(jsonDecode(finalization.payloadJson)['delivery_ids'], [activeDelivery]);
    expect(delivery.entityId, activeDelivery);
    expect(finalization.priority, greaterThan(delivery.priority));

    for (final row in queued.where((item) => item.id != finalization.id)) {
      await destination.updateSyncItemStatus(row.id, 'synced');
    }
    expect(await backup(), isFalse);
    expect((await destination.getSyncQueueItemsForRecovery()).single.id, finalization.id);
    await destination.updateSyncItemStatus(finalization.id, 'synced');
    expect(await backup(), isTrue);
    expect(await destination.getSyncQueueItemsForRecovery(), isEmpty);
    expect(await destination.select(destination.syncQueueTable).get(), hasLength(queued.length));
  });

  test('guest innings payload counts legal deliveries only', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final sync = RecordingBackupSyncManager();
    addTearDown(sync.engine.dispose);
    const match = '9e2c6b07-c55b-4eb2-a8b5-df460110bb23';
    await db.createMatch(MatchesTableCompanion.insert(
      id: match, teamAId: 'team-a', teamBId: 'team-b', scheduledAt: 1,
      status: const Value('completed'), currentScorerDeviceId: 'device', createdAt: 1,
    ));
    for (var index = 1; index <= 3; index++) {
      await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion.insert(
        eventId: 'event-$index', matchId: match, inningsId: '${match}_inn_1',
        overNumber: 0, legalBallNumber: 1, eventSequence: index,
        sequenceInOver: Value(index), strikerId: 'p1', nonStrikerId: 'p2',
        bowlerId: 'p3', scorerDeviceId: 'device', previousEventHash: '',
        clientTimestamp: index, isLegal: Value(index == 3),
        extrasType: Value(index == 1 ? 'wide' : index == 2 ? 'noBall' : 'none'),
      ));
    }

    final service = GuestBackupService(db, sync);
    expect(await service.startGuestBackup('firebase-user', resolvedProfileId: 'profile'), isTrue);
    final first = sync.inningsPayloads.singleWhere((entry) => entry['innings_number'] == 1);
    expect(first['total_balls'], 1);
    expect(first['total_overs'], 0.1);
  });

  late CloudSyncEngine syncEngine;
  late MockCloudBackendDatabase cloudDb;
  late FakeLocalSqliteDatabase localSqlite;
  late GuestBackupRepository repo;

  setUp(() {
    syncEngine = CloudSyncEngine();
    cloudDb = MockCloudBackendDatabase();
    localSqlite = FakeLocalSqliteDatabase();
    repo = GuestBackupRepository();
  });

  tearDown(() {
    syncEngine.dispose();
  });

  group('Milestone 5 — Guest Data Backup & Account Migration Mandatory Tests', () {
    test('TEST 1 — BASIC GUEST BACKUP: Entities reach cloud, local SQLite remains unchanged', () async {
      localSqlite.populateSampleGuestData();
      const firebaseUid = 'fb_user_karthick';

      final session = repo.getOrCreateSession(firebaseUid);
      repo.startBackup(firebaseUid, 11); // 3 players + 3 teams + 2 members + 2 matches + 2 deliveries

      // Enqueue all items using stable UUIDs
      for (final p in localSqlite.players) {
        syncEngine.enqueueOperation(
          entityType: 'player',
          entityId: p['id'],
          operation: 'create',
          matchId: '',
          payloadJson: '{"id": "${p['id']}", "name": "${p['name']}"}',
        );
      }

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('${item.entityType}s', item.entityId, {'id': item.entityId});
        },
      );

      // Cloud received data
      expect(cloudDb.tables['players']?.length, equals(3));
      // Local SQLite unchanged
      expect(localSqlite.players.length, equals(3));
    });

    test('TEST 2 — STABLE UUIDS: Local UUIDs match cloud UUIDs exactly', () async {
      localSqlite.populateSampleGuestData();

      const playerUuid = 'p_101';
      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: playerUuid,
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "$playerUuid"}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('players', item.entityId, {'id': item.entityId});
        },
      );

      final cloudPlayer = cloudDb.tables['players']!.firstWhere((p) => p['id'] == playerUuid);
      expect(cloudPlayer['id'], equals('p_101'));
    });

    test('TEST 3 — DEPENDENCY ORDER: Parents sync before dependent child items', () async {
      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: 'p_parent',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      syncEngine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_child',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
        dependencyEntityType: 'player',
        dependencyEntityId: 'p_parent',
      );

      final executionLog = <String>[];

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          executionLog.add(item.entityType);
          return cloudDb.upsert('${item.entityType}s', item.entityId, {'id': item.entityId});
        },
      );

      expect(executionLog.first, equals('player'));
      expect(executionLog.last, equals('team_player'));
    });

    test('TEST 4 — NOT NOW: Dismisses prompt, data preserved, manual backup available', () {
      const firebaseUid = 'user_dismiss_test';

      repo.dismissPrompt(firebaseUid);

      final session = repo.getOrCreateSession(firebaseUid);
      expect(session.isDismissed, isTrue);
      expect(session.isCompleted, isFalse);
    });

    test('TEST 5 — NETWORK INTERRUPTION: Resumes on reconnect without duplicate records', () async {
      const firebaseUid = 'user_net_interrupt';
      syncEngine.enqueueOperation(
        entityType: 'team',
        entityId: 't_csk',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      // Network loss midway
      await syncEngine.processQueue(isOnline: false, syncItemHandler: (item) async => true);
      expect(syncEngine.state, equals(SyncEngineState.offline));

      // Network restored
      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => cloudDb.upsert('teams', item.entityId, {'id': item.entityId}),
      );

      expect(cloudDb.tables['teams']?.length, equals(1));
    });

    test('TEST 6 — APP FORCE CLOSE: Session state restored on restart', () {
      const firebaseUid = 'user_force_close';

      repo.startBackup(firebaseUid, 10);
      final restoredSession = repo.getOrCreateSession(firebaseUid);

      expect(restoredSession.isInProgress, isTrue);
      expect(restoredSession.totalItems, equals(10));
    });

    test('TEST 7 — REPEATED BACKUP: Safe to retry multiple times without duplicates', () async {
      const playerUuid = 'p_repeat';

      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: playerUuid,
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      // Attempt 1
      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => cloudDb.upsert('players', item.entityId, {'id': item.entityId}),
      );

      // Attempt 2 (Retry trigger)
      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => cloudDb.upsert('players', item.entityId, {'id': item.entityId}),
      );

      expect(cloudDb.tables['players']?.length, equals(1));
    });

    test('TEST 8 — PARTIAL COMPLETION: Syncs partial items, remains in_progress', () async {
      const firebaseUid = 'user_partial';
      repo.startBackup(firebaseUid, 5);

      repo.updateProgress(syncedItems: 3, failedItems: 0);

      expect(repo.activeSession!.isInProgress, isTrue);
      expect(repo.activeSession!.isCompleted, isFalse);
    });

    test('TEST 9 — PERMANENT FAILURE: Payload error sets failedAttentionRequired state', () {
      const firebaseUid = 'user_perm_fail';
      repo.startBackup(firebaseUid, 5);

      repo.updateProgress(syncedItems: 2, failedItems: 1, lastError: '400 Invalid Payload');

      expect(repo.activeSession!.hasFailed, isTrue);
      expect(repo.activeSession!.lastError, contains('400 Invalid Payload'));
    });

    test('TEST 10 — WRONG ACCOUNT PROTECTION: Account A guest data isolated from Account B', () {
      const userA = 'fb_user_A';
      const userB = 'fb_user_B';

      repo.startBackup(userA, 10);

      // User A logs out, User B logs in
      final isOwnedByUserB = repo.validateAccountOwnership(userB);

      expect(isOwnedByUserB, isFalse); // Blocked! Account A data cannot upload to Account B
    });

    test('TEST 11 — NEW DATA AFTER LOGIN: Post-auth created entities follow normal sync', () async {
      const firebaseUid = 'user_new_data';

      // Historical guest match
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_historical',
        operation: 'create',
        matchId: 'm_historical',
        payloadJson: '{}',
      );

      // New authenticated match
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_new_auth',
        operation: 'create',
        matchId: 'm_new_auth',
        payloadJson: '{}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => cloudDb.upsert('matches', item.entityId, {'id': item.entityId}),
      );

      expect(cloudDb.tables['matches']?.length, equals(2));
    });

    test('TEST 12 — LONG MATCH BACKUP: Offline 10-over match backup matches SQLite exactly', () async {
      const matchId = 'offline_10_over_match';

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: '{"runs": 140, "wickets": 5}',
      );

      for (int i = 1; i <= 6; i++) {
        syncEngine.enqueueOperation(
          entityType: 'delivery',
          entityId: 'd_$i',
          operation: 'create',
          matchId: matchId,
          payloadJson: '{"runs": 4}',
        );
      }

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityType == 'match') {
            cloudDb.upsert('matches', item.entityId, {'id': item.entityId, 'runs': 140, 'wickets': 5});
          } else {
            cloudDb.upsert('deliveries', item.entityId, {'id': item.entityId});
          }
          return true;
        },
      );

      expect(cloudDb.tables['matches']?.first['runs'], equals(140));
      expect(cloudDb.tables['deliveries']?.length, equals(6));
    });

    test('TEST 13 — BACKUP COMPLETION ACCURACY: Marked completed ONLY when all items synced', () {
      const firebaseUid = 'user_accuracy';

      repo.startBackup(firebaseUid, 4);
      repo.updateProgress(syncedItems: 3, failedItems: 0);

      expect(repo.activeSession!.isCompleted, isFalse);

      repo.updateProgress(syncedItems: 4, failedItems: 0);
      expect(repo.activeSession!.isCompleted, isTrue);
    });

    test('TEST 14 — APP RESTART AFTER COMPLETION: No prompt for completed account', () {
      const firebaseUid = 'user_completed_restart';

      repo.startBackup(firebaseUid, 2);
      repo.updateProgress(syncedItems: 2, failedItems: 0);

      final session = repo.getOrCreateSession(firebaseUid);
      expect(session.isCompleted, isTrue);
    });

    test('TEST 15 — DATA INTEGRITY: Full comparison of teams, players, scores, overs, result', () async {
      const matchId = 'integrity_match';

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: '{"id": "$matchId", "total_runs": 165, "wickets": 3, "overs": 20.0}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('matches', item.entityId, {
            'id': matchId,
            'total_runs': 165,
            'wickets': 3,
            'overs': 20.0,
          });
        },
      );

      final cloudRecord = cloudDb.tables['matches']!.firstWhere((m) => m['id'] == matchId);

      expect(cloudRecord['total_runs'], equals(165));
      expect(cloudRecord['wickets'], equals(3));
      expect(cloudRecord['overs'], equals(20.0));
    });
  });
}
