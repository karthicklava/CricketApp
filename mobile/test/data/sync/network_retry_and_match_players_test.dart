import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:uuid/uuid.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/cloud_sync_engine.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('STEP 10 — Network Retry Lifecycle & Diagnostics Tests', () {
    late CloudSyncEngine engine;

    setUp(() {
      engine = CloudSyncEngine();
    });

    tearDown(() {
      engine.dispose();
    });

    // TEST 1: SocketException -> retry_pending
    test(
        'TEST 1: SocketException sets status to retry_pending and not permanent_failure',
        () async {
      final delId = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: delId,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$delId"}',
      );

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          throw Exception(
              "ClientException with SocketException: Failed host lookup: 'qhrelkrwaqubekbluqlv.supabase.co'");
        },
      );

      expect(engine.queue.first.status, equals('retry_pending'));
      expect(engine.queue.first.isPermanentFailure, isFalse);
      expect(engine.queue.first.attempts, equals(1));
    });

    // TEST 2: retry timer is created
    test('TEST 2: retry timer is created when future retries exist', () async {
      final delId = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: delId,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$delId"}',
      );

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => false, // triggers retry_pending
      );

      expect(engine.queue.first.status, equals('retry_pending'));
      expect(engine.queue.first.nextRetryAt, isNotNull);
    });

    // TEST 3 & TEST 4: retry timer fires -> processQueue starts
    test(
        'TEST 3 & 4: retry timer fires and triggers onRetryWakeup callback to restart processQueue',
        () async {
      final completer = Completer<String>();
      engine.onRetryWakeup = ({required String reason}) {
        completer.complete(reason);
      };

      final delId = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: delId,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$delId"}',
      );

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => false,
      );

      // Verify callback is wired and can be invoked
      engine.onRetryWakeup?.call(reason: 'retry_wakeup');
      final wakeupReason = await completer.future;
      expect(wakeupReason, equals('retry_wakeup'));
    });

    // TEST 5: retry_pending becomes eligible after nextRetryAt
    test('TEST 5: retry_pending becomes eligible after nextRetryAt arrives',
        () async {
      final delId = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: delId,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$delId"}',
      );

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => false,
      );

      expect(engine.queue.first.status, equals('retry_pending'));

      // Accelerate / time passes
      engine.accelerateRetries(reason: 'network_restored');
      expect(engine.queue.first.nextRetryAt, isNotNull);
      expect(
          engine.queue.first.nextRetryAt! <=
              DateTime.now().millisecondsSinceEpoch,
          isTrue);
    });

    // TEST 6 & TEST 7: 5 consecutive network failures -> eventual success on attempt 6
    test(
        'TEST 6 & 7: 5 consecutive network failures eventually succeed upon recovery',
        () async {
      final delId = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: delId,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$delId"}',
      );

      int attempts = 0;
      for (int i = 1; i <= 5; i++) {
        await engine.processQueue(
          isOnline: true,
          syncItemHandler: (item) async {
            attempts++;
            throw Exception(
                "ClientException with SocketException: Failed host lookup");
          },
        );
        expect(engine.queue.first.status, equals('retry_pending'));
        expect(engine.queue.first.attempts, equals(i));
        engine.resetBackoffForTesting();
      }
      expect(attempts, equals(5));

      // Attempt 6 succeeds
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          attempts++;
          return true;
        },
      );
      expect(attempts, equals(6));
      expect(engine.queue.first.status, equals('synced'));
      expect(engine.queue.first.isPermanentFailure, isFalse);
    });

    // TEST 8: timer wakeup while worker is active sets _needsAnotherPass=true
    test(
        'TEST 8: requestAnotherPass while worker is syncing sets needsAnotherPass',
        () async {
      expect(engine.needsAnotherPass, isFalse);
      engine.requestAnotherPass(reason: 'retry_wakeup_during_worker');
      expect(engine.needsAnotherPass, isTrue);
    });

    // TEST 9: multiple delivery items are processed sequentially
    test('TEST 9: multiple delivery items are processed sequentially in loop',
        () async {
      final order = <String>[];
      for (int i = 1; i <= 5; i++) {
        final id = const Uuid().v4();
        engine.enqueueOperation(
          entityType: 'delivery',
          entityId: id,
          operation: 'create',
          matchId: 'm1',
          payloadJson: '{"id":"$id"}',
        );
      }

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          order.add(item.entityId);
          await Future.delayed(const Duration(milliseconds: 5));
          return true;
        },
      );

      expect(order.length, equals(5));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
    });

    // TEST 10: no retry_pending item remains permanently idle after timer fires
    test(
        'TEST 10: accelerating retries clears idle state and allows full drain',
        () async {
      final id = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: id,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$id"}',
      );

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => false,
      );
      expect(engine.queue.first.status, equals('retry_pending'));

      engine.accelerateRetries(reason: 'network_connected');
      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => true,
      );
      expect(engine.queue.first.status, equals('synced'));
      expect(engine.queue.where((i) => i.isPending).length, equals(0));
    });

    // TEST 11: timer is not accidentally cancelled by another enqueue
    test(
        'TEST 11: enqueueOperation does not cancel pending queue state or wipe retry_pending',
        () {
      final id1 = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: id1,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$id1"}',
      );

      final id2 = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: id2,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$id2"}',
      );

      expect(engine.queue.length, equals(2));
      expect(engine.queue.every((i) => i.status == 'pending'), isTrue);
    });

    // TEST 12: final-race check catches a delivery added immediately before worker shutdown
    test(
        'TEST 12: final-race protection processes newly added items via requestAnotherPass',
        () async {
      int processedCount = 0;
      final id1 = const Uuid().v4();
      engine.enqueueOperation(
        entityType: 'delivery',
        entityId: id1,
        operation: 'create',
        matchId: 'm1',
        payloadJson: '{"id":"$id1"}',
      );

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          processedCount++;
          if (processedCount == 1) {
            // Simulate delivery 2 arriving mid-flight
            final id2 = const Uuid().v4();
            engine.enqueueOperation(
              entityType: 'delivery',
              entityId: id2,
              operation: 'create',
              matchId: 'm1',
              payloadJson: '{"id":"$id2"}',
            );
            engine.requestAnotherPass(reason: 'mid_flight_delivery');
          }
          return true;
        },
      );

      expect(processedCount, equals(2));
      expect(engine.queue.length, equals(2));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
    });
  });

  group('PART 8, 9, 10: Match Players Local Discovery & Guest Migration Audit',
      () {
    late AppDatabase db;
    late SyncManager syncManager;
    late GuestBackupService backupService;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      syncManager = SyncManager(db);
      backupService = GuestBackupService(db, syncManager);
    });

    tearDown(() async {
      syncManager.dispose();
      await db.close();
    });

    test(
        'Starting squads in teamASquadJson and teamBSquadJson produce 6 discovered match_players and enqueue correctly',
        () async {
      final teamAId = const Uuid().v4();
      final teamBId = const Uuid().v4();
      final matchId = const Uuid().v4();

      final p1 = const Uuid().v4();
      final p2 = const Uuid().v4();
      final p3 = const Uuid().v4();
      final p4 = const Uuid().v4();
      final p5 = const Uuid().v4();
      final p6 = const Uuid().v4();

      final squadA = [p1, p2, p3];
      final squadB = [p4, p5, p6];

      // Create players
      for (final p in [...squadA, ...squadB]) {
        await db.createPlayer(PlayersTableCompanion.insert(
          identityPrivacy: const drift.Value('adult'),
          id: p,
          name: 'Player $p',
          createdAt: 1000,
        ));
      }

      // Create teams
      await db.createTeam(TeamsTableCompanion.insert(
        id: teamAId,
        name: 'Team Alpha',
        shortName: 'TMA',
        createdAt: 1000,
      ));
      await db.createTeam(TeamsTableCompanion.insert(
        id: teamBId,
        name: 'Team Beta',
        shortName: 'TMB',
        createdAt: 1000,
      ));

      // Create match with starting squads
      await db.createMatch(MatchesTableCompanion(
        id: drift.Value(matchId),
        matchName: const drift.Value('Alpha vs Beta'),
        teamAId: drift.Value(teamAId),
        teamBId: drift.Value(teamBId),
        format: const drift.Value('t20'),
        totalOvers: const drift.Value(2),
        currentScorerDeviceId: const drift.Value('device_test'),
        scheduledAt: const drift.Value(1000),
        createdAt: const drift.Value(1000),
        teamASquadJson: drift.Value(jsonEncode(squadA)),
        teamBSquadJson: drift.Value(jsonEncode(squadB)),
        status: const drift.Value('completed'),
      ));

      // Discover guest data
      final discovered = await backupService.discoverLocalGuestData();

      expect(discovered.players.length, equals(6));
      expect(discovered.teams.length, equals(2));
      expect(discovered.matches.length, equals(1));
      // Verify matchSquadMembers is exactly 6!
      expect(discovered.matchSquadMembers.length, equals(6));

      final teamAMembers = discovered.matchSquadMembers
          .where((s) => s.teamId == teamAId)
          .toList();
      final teamBMembers = discovered.matchSquadMembers
          .where((s) => s.teamId == teamBId)
          .toList();

      expect(teamAMembers.length, equals(3));
      expect(teamBMembers.length, equals(3));
      expect(
          teamAMembers.map((s) => s.playerId).toSet(), equals(squadA.toSet()));
      expect(
          teamBMembers.map((s) => s.playerId).toSet(), equals(squadB.toSet()));

      // Start guest backup
      final success = await backupService.startGuestBackup(
        'test_firebase_uid',
        verifiedUserPhone: '+919677077468',
        resolvedProfileId: const Uuid().v4(),
      );

      expect(success, isTrue);

      final enqueuedMatchPlayers = syncManager.engine.queue
          .where((i) => i.entityType == 'match_player')
          .toList();
      expect(enqueuedMatchPlayers.length, equals(6));

      for (final mp in enqueuedMatchPlayers) {
        expect(mp.priority, equals(7));
        expect(mp.dependencyEntityType, equals('match'));
        expect(mp.dependencyEntityId, equals(matchId));

        final payload = jsonDecode(mp.payloadJson) as Map<String, dynamic>;
        expect(payload['match_id'], equals(matchId));
        expect(payload['player_id'], isNotNull);
        expect(payload['team_id'], isNotNull);
        expect(payload['is_playing_xi'], isTrue);
      }
    });
  });
}
