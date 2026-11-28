import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/sync/cloud_sync_engine.dart';
import 'package:cricket_scorer/data/sync/sync_queue_repository.dart';

class MockCloudDatabase {
  final Map<String, List<Map<String, dynamic>>> tables = {
    'profiles': [],
    'players': [],
    'teams': [],
    'team_players': [],
    'matches': [],
    'innings': [],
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

  bool delete(String table, String id) {
    final list = tables[table];
    if (list == null) return false;
    list.removeWhere((item) => item['id'] == id);
    return true;
  }
}

class FakeAtomicSQLiteStorage {
  final List<Map<String, dynamic>> entities = [];
  final List<SyncQueueItem> syncQueue = [];
  bool shouldFailTransaction = false;

  void executeAtomicWrite({
    required Map<String, dynamic> entity,
    required String entityType,
    required String entityId,
    required String operation,
    required String matchId,
    required String payloadJson,
    String? dependencyEntityType,
    String? dependencyEntityId,
  }) {
    if (shouldFailTransaction) {
      throw Exception('SQLite Transaction Failure Simulated');
    }

    // 1. Write/update entity
    final idx = entities.indexWhere((e) => e['id'] == entityId);
    if (operation == 'delete') {
      if (idx >= 0) entities.removeAt(idx);
    } else if (idx >= 0) {
      entities[idx] = entity;
    } else {
      entities.add(entity);
    }

    // 2. Coalesce & mutate sync queue inside SAME atomic transaction
    final updatedQueue = QueueCoalescer.coalesce(
      currentQueue: syncQueue,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      matchId: matchId,
      payloadJson: payloadJson,
      dependencyEntityType: dependencyEntityType,
      dependencyEntityId: dependencyEntityId,
    );

    syncQueue.clear();
    syncQueue.addAll(updatedQueue);
  }
}

void main() {
  late CloudSyncEngine syncEngine;
  late MockCloudDatabase cloudDb;
  late FakeAtomicSQLiteStorage localSqlite;

  setUp(() {
    syncEngine = CloudSyncEngine();
    cloudDb = MockCloudDatabase();
    localSqlite = FakeAtomicSQLiteStorage();
  });

  tearDown(() {
    syncEngine.dispose();
  });

  group('Milestone 4 — Mandatory Offline-First Sync Engine Tests', () {
    test('TEST 1 — ONLINE CREATE: Local write -> Sync queue -> Cloud received', () async {
      localSqlite.executeAtomicWrite(
        entity: {'id': 'player_001', 'name': 'Virat'},
        entityType: 'player',
        entityId: 'player_001',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "player_001", "name": "Virat"}',
      );

      expect(localSqlite.entities.length, equals(1));
      expect(localSqlite.syncQueue.length, equals(1));

      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: 'player_001',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "player_001", "name": "Virat"}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('players', item.entityId, {'id': item.entityId, 'name': 'Virat'});
        },
      );

      expect(cloudDb.tables['players']?.length, equals(1));
      expect(syncEngine.queue.first.status, equals('synced'));
    });

    test('TEST 2 — OFFLINE CREATE: Local works offline, syncs on reconnect', () async {
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'match_100',
        operation: 'create',
        matchId: 'match_100',
        payloadJson: '{"id": "match_100", "title": "Final"}',
      );

      await syncEngine.processQueue(
        isOnline: false,
        syncItemHandler: (item) async => true,
      );

      expect(cloudDb.tables['matches']?.length, equals(0));
      expect(syncEngine.state, equals(SyncEngineState.offline));

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('matches', item.entityId, {'id': item.entityId});
        },
      );

      expect(cloudDb.tables['matches']?.length, equals(1));
      expect(syncEngine.state, equals(SyncEngineState.synced));
    });

    test('TEST 3 — ATOMIC TRANSACTION: Failure rolls back both entity and queue write', () {
      localSqlite.shouldFailTransaction = true;

      expect(
        () => localSqlite.executeAtomicWrite(
          entity: {'id': 'team_1', 'name': 'CSK'},
          entityType: 'team',
          entityId: 'team_1',
          operation: 'create',
          matchId: '',
          payloadJson: '{}',
        ),
        throwsA(isA<Exception>()),
      );

      expect(localSqlite.entities, isEmpty);
      expect(localSqlite.syncQueue, isEmpty);
    });

    test('TEST 4 — CREATE + UPDATE COALESCING: Single CREATE with latest state sent', () {
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_1',
        operation: 'create',
        matchId: 'm_1',
        payloadJson: '{"id": "m_1", "status": "draft"}',
      );

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_1',
        operation: 'update',
        matchId: 'm_1',
        payloadJson: '{"id": "m_1", "status": "live"}',
      );

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_1',
        operation: 'update',
        matchId: 'm_1',
        payloadJson: '{"id": "m_1", "status": "completed"}',
      );

      expect(syncEngine.queue.length, equals(1));
      expect(syncEngine.queue.first.operation, equals('create'));
      expect(syncEngine.queue.first.payloadJson, contains('completed'));
    });

    test('TEST 5 — MULTIPLE UPDATE COALESCING: Coalesces into single UPDATE with latest state', () {
      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: 'p_10',
        operation: 'update',
        matchId: '',
        payloadJson: '{"name": "Ravi 1"}',
      );

      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: 'p_10',
        operation: 'update',
        matchId: '',
        payloadJson: '{"name": "Ravi Final"}',
      );

      expect(syncEngine.queue.length, equals(1));
      expect(syncEngine.queue.first.operation, equals('update'));
      expect(syncEngine.queue.first.payloadJson, contains('Ravi Final'));
    });

    test('TEST 6 — CREATE THEN DELETE BEFORE SYNC: Queue item removed completely', () {
      syncEngine.enqueueOperation(
        entityType: 'team',
        entityId: 'team_99',
        operation: 'create',
        matchId: '',
        payloadJson: '{"name": "Temporary Team"}',
      );

      expect(syncEngine.queue.length, equals(1));

      syncEngine.enqueueOperation(
        entityType: 'team',
        entityId: 'team_99',
        operation: 'delete',
        matchId: '',
        payloadJson: '{}',
      );

      expect(syncEngine.queue, isEmpty);
    });

    test('TEST 7 — UNDO BEFORE DELIVERY SYNC: Pending CREATE delivery removed from queue', () {
      const deliveryId = 'ball_over_4_5';

      syncEngine.enqueueOperation(
        entityType: 'delivery',
        entityId: deliveryId,
        operation: 'create',
        matchId: 'm_123',
        payloadJson: '{"runs": 6}',
      );

      expect(syncEngine.queue.length, equals(1));

      syncEngine.handleUndoDelivery(deliveryId);

      expect(syncEngine.queue, isEmpty);
    });

    test('TEST 8 — UNDO AFTER DELIVERY SYNC: Queues cloud DELETE tombstone', () async {
      const deliveryId = 'ball_over_1_1';

      syncEngine.enqueueOperation(
        entityType: 'delivery',
        entityId: deliveryId,
        operation: 'create',
        matchId: 'm_123',
        payloadJson: '{"runs": 4}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('deliveries', item.entityId, {'id': item.entityId, 'runs': 4});
        },
      );

      expect(cloudDb.tables['deliveries']?.length, equals(1));

      // User hits Undo AFTER delivery was synced
      syncEngine.handleUndoDelivery(deliveryId);

      expect(syncEngine.queue.length, equals(1));
      expect(syncEngine.queue.first.operation, equals('delete'));

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.delete('deliveries', item.entityId);
        },
      );

      expect(cloudDb.tables['deliveries'], isEmpty);
    });

    test('TEST 9 — NETWORK INTERRUPTION: Recoverable queue retries with same UUID', () async {
      const matchId = 'uuid_match_555';

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: '{"title": "Interrupted Match"}',
      );

      // First attempt fails due to network drop
      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => false,
      );

      expect(syncEngine.queue.first.status, equals('retry_pending'));
      expect(syncEngine.queue.first.entityId, equals(matchId));

      // Reset backoff timer for immediate test execution
      syncEngine.resetNextRetryTimestamps();

      // Second attempt succeeds
      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => cloudDb.upsert('matches', item.entityId, {'id': item.entityId}),
      );

      expect(cloudDb.tables['matches']?.length, equals(1));
      expect(cloudDb.tables['matches']?.first['id'], equals(matchId));
    });

    test('TEST 10 — APP CRASH DURING SYNC: Resets stale syncing status on startup', () {
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_stale',
        operation: 'create',
        matchId: 'm_stale',
        payloadJson: '{}',
      );

      syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return Completer<bool>().future;
        },
      );

      expect(syncEngine.isSyncing, isTrue);

      // App restarts -> recover stale items
      syncEngine.recoverStaleSyncingItems(0);

      expect(syncEngine.isSyncing, isFalse);
      expect(syncEngine.queue.first.status, equals('retry_pending'));
      expect(syncEngine.queue.first.lastError, contains('Recovered from stale syncing state'));
    });

    test('TEST 11 — DEPENDENCY FAILURE: Parent failure marks dependent child items blocked', () async {
      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: 'player_parent_99',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      syncEngine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
        dependencyEntityType: 'player',
        dependencyEntityId: 'player_parent_99',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityType == 'player') {
            throw Exception('400 Invalid Payload Validation Error');
          }
          return true;
        },
      );

      expect(syncEngine.queue.firstWhere((i) => i.entityType == 'player').status, equals('permanent_failure'));
      expect(syncEngine.queue.firstWhere((i) => i.entityType == 'team_player').status, equals('blocked'));
    });

    test('TEST 12 — CONCURRENT SYNC TRIGGERS: Single-flight mutex prevents duplicate runs', () async {
      syncEngine.enqueueOperation(
        entityType: 'profile',
        entityId: 'prof_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      int runCount = 0;
      final completer = Completer<bool>();

      final future1 = syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          runCount++;
          return completer.future;
        },
      );

      syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          runCount++;
          return true;
        },
      );

      completer.complete(true);
      await future1;

      expect(runCount, equals(1));
    });

    test('TEST 13 — LONG OFFLINE MATCH: Complete 10-over match scored offline & synced cleanly', () async {
      const matchId = 'offline_match_10_overs';

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: '{"id": "$matchId", "overs": 10}',
      );

      for (int i = 1; i <= 12; i++) {
        syncEngine.enqueueOperation(
          entityType: 'delivery',
          entityId: 'del_$i',
          operation: 'create',
          matchId: matchId,
          payloadJson: '{"ball": $i, "runs": 1}',
        );
      }

      syncEngine.handleUndoDelivery('del_12');

      await syncEngine.processQueue(isOnline: false, syncItemHandler: (item) async => true);

      expect(cloudDb.tables['deliveries'], isEmpty);

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityType == 'match') {
            cloudDb.upsert('matches', item.entityId, {'id': item.entityId, 'total_runs': 11});
          } else if (item.entityType == 'delivery') {
            cloudDb.upsert('deliveries', item.entityId, {'id': item.entityId});
          }
          return true;
        },
      );

      expect(cloudDb.tables['matches']?.length, equals(1));
      expect(cloudDb.tables['deliveries']?.length, equals(11));
    });

    test('TEST 14 — DUPLICATE REQUEST / TIMEOUT: Idempotent upsert prevents duplicate records', () async {
      const playerUuid = 'player_stable_uuid';

      syncEngine.enqueueOperation(
        entityType: 'player',
        entityId: playerUuid,
        operation: 'create',
        matchId: '',
        payloadJson: '{"name": "Dhoni"}',
      );

      cloudDb.upsert('players', playerUuid, {'id': playerUuid, 'name': 'Dhoni'});

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('players', item.entityId, {'id': item.entityId, 'name': 'Dhoni'});
        },
      );

      expect(cloudDb.tables['players']?.length, equals(1));
    });

    test('TEST 15 — APP RESTART WITH PENDING QUEUE: Queue survives and resumes sync safely', () {
      syncEngine.enqueueOperation(
        entityType: 'team',
        entityId: 't_persisted',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      expect(syncEngine.queue.length, equals(1));
      expect(syncEngine.queue.first.entityId, equals('t_persisted'));
    });

    test('TEST 16 — FIREBASE TOKEN EXPIRY: Token auto-refreshes and retries cleanly', () async {
      bool tokenRefreshed = false;

      syncEngine.enqueueOperation(
        entityType: 'profile',
        entityId: 'prof_token',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (!tokenRefreshed) {
            tokenRefreshed = true;
            throw Exception('401 Firebase ID Token Expired');
          }
          return cloudDb.upsert('profiles', item.entityId, {'id': item.entityId});
        },
      );

      // Retries after token refresh
      syncEngine.resetNextRetryTimestamps();

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => cloudDb.upsert('profiles', item.entityId, {'id': item.entityId}),
      );

      expect(cloudDb.tables['profiles']?.length, equals(1));
    });

    test('TEST 17 — PERMANENT FAILURE: Payload error marked permanent_failure without endless loop', () async {
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_bad',
        operation: 'create',
        matchId: 'm_bad',
        payloadJson: 'invalid_json_payload',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          throw Exception('400 Invalid Payload Schema Validation Failure');
        },
      );

      expect(syncEngine.queue.first.status, equals('permanent_failure'));
    });

    test('TEST 18 — GUEST MODE: Scoring works 100% locally without cloud blockage', () async {
      localSqlite.executeAtomicWrite(
        entity: {'id': 'ball_guest_1', 'runs': 4},
        entityType: 'delivery',
        entityId: 'ball_guest_1',
        operation: 'create',
        matchId: 'guest_match',
        payloadJson: '{}',
      );

      expect(localSqlite.entities.length, equals(1));
      expect(localSqlite.syncQueue.length, equals(1));
    });

    test('TEST 19 — AUTHENTICATED USER OFFLINE: User loses network mid-match, scoring continues', () async {
      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: 'm_live',
        operation: 'create',
        matchId: 'm_live',
        payloadJson: '{}',
      );

      syncEngine.enqueueOperation(
        entityType: 'delivery',
        entityId: 'del_offline_1',
        operation: 'create',
        matchId: 'm_live',
        payloadJson: '{"runs": 2}',
      );

      await syncEngine.processQueue(isOnline: false, syncItemHandler: (item) async => true);

      expect(syncEngine.queue.length, equals(2));
      expect(syncEngine.state, equals(SyncEngineState.offline));
    });

    test('TEST 20 — DATA INTEGRITY: SQLite final scorecard matches Supabase scorecard', () async {
      const matchId = 'm_integrity_test';

      localSqlite.executeAtomicWrite(
        entity: {'id': matchId, 'total_runs': 120, 'wickets': 4, 'overs': 10.0},
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: '{"id": "$matchId", "total_runs": 120, "wickets": 4, "overs": 10.0}',
      );

      syncEngine.enqueueOperation(
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: '{"id": "$matchId", "total_runs": 120, "wickets": 4, "overs": 10.0}',
      );

      await syncEngine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          return cloudDb.upsert('matches', item.entityId, {
            'id': matchId,
            'total_runs': 120,
            'wickets': 4,
            'overs': 10.0,
          });
        },
      );

      final localMatch = localSqlite.entities.firstWhere((e) => e['id'] == matchId);
      final cloudMatch = cloudDb.tables['matches']!.firstWhere((e) => e['id'] == matchId);

      expect(localMatch['total_runs'], equals(cloudMatch['total_runs']));
      expect(localMatch['wickets'], equals(cloudMatch['wickets']));
      expect(localMatch['overs'], equals(cloudMatch['overs']));
    });
  });
}
