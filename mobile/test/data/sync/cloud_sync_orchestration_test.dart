import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/sync/cloud_sync_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CloudSyncEngine Orchestration & Draining Tests (Tests 1 through 10)', () {
    late CloudSyncEngine engine;

    setUp(() {
      engine = CloudSyncEngine();
    });

    tearDown(() {
      engine.dispose();
    });

    test('TEST 1 — Single profile item: Processed once and queue becomes idle', () async {
      engine.enqueueOperation(
        entityType: 'profile',
        entityId: 'p_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "p_1"}',
      );

      expect(engine.queue.length, equals(1));
      expect(engine.queue.first.isPending, isTrue);

      final processedIds = <String>[];
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          processedIds.add(item.entityId);
          return true;
        },
      );

      expect(processedIds, equals(['p_1']));
      expect(engine.queue.first.status, equals('synced'));
      expect(engine.isSyncing, isFalse);
      expect(engine.state, equals(SyncEngineState.synced));
    });

    test('TEST 2 — 7-item migration: All 7 processed in topological priority order', () async {
      // Enqueue in arbitrary order: 3 team_players, 1 team, 3 players, 1 profile
      engine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "tp_1"}',
        dependencyEntityType: 'team',
        dependencyEntityId: 'team_1',
      );
      engine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_2',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "tp_2"}',
        dependencyEntityType: 'team',
        dependencyEntityId: 'team_1',
      );
      engine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_3',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "tp_3"}',
        dependencyEntityType: 'team',
        dependencyEntityId: 'team_1',
      );
      engine.enqueueOperation(
        entityType: 'team',
        entityId: 'team_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "team_1"}',
      );
      engine.enqueueOperation(
        entityType: 'player',
        entityId: 'pl_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "pl_1"}',
      );
      engine.enqueueOperation(
        entityType: 'player',
        entityId: 'pl_2',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "pl_2"}',
      );
      engine.enqueueOperation(
        entityType: 'player',
        entityId: 'pl_3',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "pl_3"}',
      );
      engine.enqueueOperation(
        entityType: 'profile',
        entityId: 'prof_1',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "prof_1"}',
      );

      final processedTypes = <String>[];
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          processedTypes.add(item.entityType);
          return true;
        },
      );

      expect(processedTypes.length, equals(8));
      expect(processedTypes.first, equals('profile'));
      expect(processedTypes.sublist(1, 4), equals(['player', 'player', 'player']));
      expect(processedTypes[4], equals('team'));
      expect(processedTypes.sublist(5, 8), equals(['team_player', 'team_player', 'team_player']));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
    });

    test('TEST 3 — 32-item migration: All 32 entities processed to synced state', () async {
      // 1 Profile, 11 Players, 2 Teams, 11 TeamPlayers, 1 Match, 2 Innings, 1 MatchPlayer, 3 Deliveries
      engine.enqueueOperation(entityType: 'profile', entityId: 'prof', operation: 'create', matchId: '', payloadJson: '{}');
      for (int i = 1; i <= 11; i++) {
        engine.enqueueOperation(entityType: 'player', entityId: 'pl_$i', operation: 'create', matchId: '', payloadJson: '{}');
      }
      engine.enqueueOperation(entityType: 'team', entityId: 't_1', operation: 'create', matchId: '', payloadJson: '{}');
      engine.enqueueOperation(entityType: 'team', entityId: 't_2', operation: 'create', matchId: '', payloadJson: '{}');
      for (int i = 1; i <= 11; i++) {
        engine.enqueueOperation(
          entityType: 'team_player',
          entityId: 'tp_$i',
          operation: 'create',
          matchId: '',
          payloadJson: '{}',
          dependencyEntityType: 'team',
          dependencyEntityId: i <= 6 ? 't_1' : 't_2',
        );
      }
      engine.enqueueOperation(entityType: 'match', entityId: 'm_1', operation: 'create', matchId: '', payloadJson: '{}');
      engine.enqueueOperation(entityType: 'innings', entityId: 'inn_1', operation: 'create', matchId: 'm_1', payloadJson: '{}', dependencyEntityType: 'match', dependencyEntityId: 'm_1');
      engine.enqueueOperation(entityType: 'innings', entityId: 'inn_2', operation: 'create', matchId: 'm_1', payloadJson: '{}', dependencyEntityType: 'match', dependencyEntityId: 'm_1');
      engine.enqueueOperation(entityType: 'match_player', entityId: 'mp_1', operation: 'create', matchId: 'm_1', payloadJson: '{}', dependencyEntityType: 'match', dependencyEntityId: 'm_1');
      for (int i = 1; i <= 3; i++) {
        engine.enqueueOperation(entityType: 'delivery', entityId: 'del_$i', operation: 'create', matchId: 'm_1', payloadJson: '{}', dependencyEntityType: 'match', dependencyEntityId: 'm_1');
      }

      expect(engine.queue.length, equals(32));

      int processedCount = 0;
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          processedCount++;
          return true;
        },
      );

      expect(processedCount, equals(32));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
      expect(engine.isSyncing, isFalse);
    });

    test('TEST 4 — Concurrent enqueue race: Items enqueued during active I/O are completely drained', () async {
      // 1. Enqueue profile
      engine.enqueueOperation(
        entityType: 'profile',
        entityId: 'prof_race',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      final processedIds = <String>[];
      final profileStarted = Completer<void>();

      // 2. Start worker in background
      final syncFuture = engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityType == 'profile') {
            if (!profileStarted.isCompleted) profileStarted.complete();
            // Simulate network latency of 50ms
            await Future.delayed(const Duration(milliseconds: 50));
          }
          processedIds.add(item.entityId);
          return true;
        },
      );

      // Wait for profile processing to be in-flight
      await profileStarted.future;
      expect(engine.isSyncing, isTrue);

      // 3. While profile is awaiting network I/O, enqueue 5 more items and call processQueue concurrently
      for (int i = 1; i <= 5; i++) {
        engine.enqueueOperation(
          entityType: 'player',
          entityId: 'pl_concurrent_$i',
          operation: 'create',
          matchId: '',
          payloadJson: '{}',
        );
        // Call processQueue concurrently; must be coalesced
        engine.processQueue(
          isOnline: true,
          syncItemHandler: (item) async => true,
        );
      }

      // Wait for the single worker to finish all passes
      await syncFuture;

      expect(engine.isSyncing, isFalse);
      expect(processedIds.length, equals(6));
      expect(processedIds, containsAll([
        'prof_race',
        'pl_concurrent_1',
        'pl_concurrent_2',
        'pl_concurrent_3',
        'pl_concurrent_4',
        'pl_concurrent_5',
      ]));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
    });

    test('TEST 5 — No duplicate processing: syncItemHandler called exactly once per item on success', () async {
      engine.enqueueOperation(entityType: 'profile', entityId: 'p_1', operation: 'create', matchId: '', payloadJson: '{}');
      engine.enqueueOperation(entityType: 'player', entityId: 'pl_1', operation: 'create', matchId: '', payloadJson: '{}');
      engine.enqueueOperation(entityType: 'team', entityId: 't_1', operation: 'create', matchId: '', payloadJson: '{}');

      final executionCounts = <String, int>{};
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          executionCounts[item.entityId] = (executionCounts[item.entityId] ?? 0) + 1;
          return true;
        },
      );

      expect(executionCounts['p_1'], equals(1));
      expect(executionCounts['pl_1'], equals(1));
      expect(executionCounts['t_1'], equals(1));
    });

    test('TEST 6 — Retry with wakeup: Does not busy-loop; wakes up and syncs after backoff', () async {
      engine.enqueueOperation(
        entityType: 'player',
        entityId: 'pl_retry',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      int attempts = 0;
      final retryCompleter = Completer<void>();

      engine.onRetryWakeup = ({required String reason}) async {
        await engine.processQueue(
          isOnline: true,
          syncItemHandler: (item) async {
            attempts++;
            if (!retryCompleter.isCompleted) retryCompleter.complete();
            return true; // Second attempt succeeds
          },
        );
      };

      // First pass: fails transiently
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          attempts++;
          return false; // Failure triggers backoff
        },
      );

      expect(attempts, equals(1));
      expect(engine.queue.first.status, equals('retry_pending'));
      expect(engine.isSyncing, isFalse); // Released worker, not busy-spinning!

      // Fast-forward backoff for test validation
      engine.resetNextRetryTimestamps();

      // Trigger re-drain
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          attempts++;
          return true;
        },
      );

      expect(attempts, equals(2));
      expect(engine.queue.first.status, equals('synced'));
    });

    test('TEST 7 — Permanent failure: Marks item as permanent_failure, independent items continue', () async {
      engine.enqueueOperation(entityType: 'player', entityId: 'pl_bad', operation: 'create', matchId: '', payloadJson: '{}');
      engine.enqueueOperation(entityType: 'player', entityId: 'pl_good', operation: 'create', matchId: '', payloadJson: '{}');

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityId == 'pl_bad') {
            throw Exception('400 Bad Request: validation error');
          }
          return true;
        },
      );

      expect(engine.queue.firstWhere((i) => i.entityId == 'pl_bad').status, equals('permanent_failure'));
      expect(engine.queue.firstWhere((i) => i.entityId == 'pl_good').status, equals('synced'));
      expect(engine.state, equals(SyncEngineState.error));
    });

    test('TEST 8 — Dependency ordering: Parent (team) synced before child (team_player)', () async {
      // Enqueue child first, then parent
      engine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_child',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
        dependencyEntityType: 'team',
        dependencyEntityId: 'team_parent',
      );
      engine.enqueueOperation(
        entityType: 'team',
        entityId: 'team_parent',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      final processedOrder = <String>[];
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          processedOrder.add(item.entityId);
          return true;
        },
      );

      expect(processedOrder, equals(['team_parent', 'tp_child']));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
    });

    test('TEST 9 — Dependency pending: Child waits for parent without becoming permanently failed', () async {
      engine.enqueueOperation(
        entityType: 'team_player',
        entityId: 'tp_wait',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
        dependencyEntityType: 'team',
        dependencyEntityId: 'team_parent_pending',
      );
      engine.enqueueOperation(
        entityType: 'team',
        entityId: 'team_parent_pending',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      int teamAttempts = 0;
      int tpAttempts = 0;

      // Pass 1: Parent fails transiently
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityId == 'team_parent_pending') {
            teamAttempts++;
            return false; // Parent fails
          }
          tpAttempts++;
          return true;
        },
      );

      expect(teamAttempts, equals(1));
      expect(tpAttempts, equals(0)); // Child was not attempted because parent not synced!
      expect(engine.queue.firstWhere((i) => i.entityId == 'tp_wait').status, equals('pending')); // Not permanent failure!

      // Pass 2: Fast-forward retry and sync parent
      engine.resetNextRetryTimestamps();
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          if (item.entityId == 'team_parent_pending') teamAttempts++;
          if (item.entityId == 'tp_wait') tpAttempts++;
          return true;
        },
      );

      expect(teamAttempts, equals(2));
      expect(tpAttempts, equals(1));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
    });

    test('TEST 10 — Final race: Item enqueued at completion of pass triggers another pass before idle', () async {
      engine.enqueueOperation(
        entityType: 'profile',
        entityId: 'p_last',
        operation: 'create',
        matchId: '',
        payloadJson: '{}',
      );

      final processedIds = <String>[];

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          processedIds.add(item.entityId);
          if (item.entityId == 'p_last') {
            // Enqueue right while worker is finishing the last item
            engine.enqueueOperation(
              entityType: 'player',
              entityId: 'pl_final_race',
              operation: 'create',
              matchId: '',
              payloadJson: '{}',
            );
            engine.requestAnotherPass(reason: 'final_race_test');
          }
          return true;
        },
      );

      expect(processedIds, equals(['p_last', 'pl_final_race']));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
      expect(engine.isSyncing, isFalse);
    });
  });
}
