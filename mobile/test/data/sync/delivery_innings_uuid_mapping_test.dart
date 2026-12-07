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

  group('Section 8 — Delivery innings_id UUID Mapping Unit Tests', () {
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
        'TEST 1 & 2: cloudInningsUuidFor helper produces exact deterministic UUID v5 for Innings 1 and Innings 2',
        () {
      final matchUuid = const Uuid().v4();
      final expectedUuid1 =
          const Uuid().v5(Uuid.NAMESPACE_URL, '${matchUuid}_inn_1');
      final expectedUuid2 =
          const Uuid().v5(Uuid.NAMESPACE_URL, '${matchUuid}_inn_2');

      expect(GuestBackupService.cloudInningsUuidFor(matchUuid, 1),
          equals(expectedUuid1));
      expect(GuestBackupService.cloudInningsUuidFor(matchUuid, 2),
          equals(expectedUuid2));
    });

    test(
        'TEST 3, 4, 5, 7, 8, 9: Delivery innings mapping for Innings 1 & 2 replaces compound text with UUID v5',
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

      for (final p in [...squadA, ...squadB]) {
        await db.createPlayer(PlayersTableCompanion.insert(
          identityPrivacy: const drift.Value('adult'),
          id: p,
          name: 'Player $p',
          createdAt: 1000,
        ));
      }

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

      final del1Id = const Uuid().v4();
      final del2Id = const Uuid().v4();

      // Innings 1 Delivery
      await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion(
            eventId: drift.Value(del1Id),
            matchId: drift.Value(matchId),
            inningsId: drift.Value('${matchId}_inn_1'),
            overNumber: const drift.Value(0),
            legalBallNumber: const drift.Value(1),
            eventSequence: const drift.Value(1),
            sequenceInOver: const drift.Value(1),
            strikerId: drift.Value(p1),
            nonStrikerId: drift.Value(p2),
            bowlerId: drift.Value(p4),
            runsBatter: const drift.Value(4),
            extrasType: const drift.Value('none'),
            extrasRuns: const drift.Value(0),
            wideRuns: const drift.Value(0),
            noBallRuns: const drift.Value(0),
            byeRuns: const drift.Value(0),
            legByeRuns: const drift.Value(0),
            penaltyRuns: const drift.Value(0),
            isLegal: const drift.Value(true),
            isBoundaryFour: const drift.Value(true),
            isBoundarySix: const drift.Value(false),
            dismissedPlayerId:
                const drift.Value(''), // empty string should become null
            fielderId: const drift.Value(''), // empty string should become null
            scorerDeviceId: const drift.Value('device_test'),
            previousEventHash: const drift.Value('genesis'),
            clientTimestamp: const drift.Value(1000),
          ));

      // Innings 2 Delivery
      await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion(
            eventId: drift.Value(del2Id),
            matchId: drift.Value(matchId),
            inningsId: drift.Value('${matchId}_inn_2'),
            overNumber: const drift.Value(0),
            legalBallNumber: const drift.Value(1),
            eventSequence: const drift.Value(1),
            sequenceInOver: const drift.Value(1),
            strikerId: drift.Value(p4),
            nonStrikerId: drift.Value(p5),
            bowlerId: drift.Value(p1),
            runsBatter: const drift.Value(6),
            extrasType: const drift.Value('none'),
            extrasRuns: const drift.Value(0),
            wideRuns: const drift.Value(0),
            noBallRuns: const drift.Value(0),
            byeRuns: const drift.Value(0),
            legByeRuns: const drift.Value(0),
            penaltyRuns: const drift.Value(0),
            isLegal: const drift.Value(true),
            isBoundaryFour: const drift.Value(false),
            isBoundarySix: const drift.Value(true),
            scorerDeviceId: const drift.Value('device_test'),
            previousEventHash: const drift.Value('genesis'),
            clientTimestamp: const drift.Value(2000),
          ));

      final success = await backupService.startGuestBackup(
        'test_firebase_uid',
        verifiedUserPhone: '+919677077468',
        resolvedProfileId: const Uuid().v4(),
      );

      expect(success, isTrue);

      final cloudInningsId1 =
          GuestBackupService.cloudInningsUuidFor(matchId, 1);
      final cloudInningsId2 =
          GuestBackupService.cloudInningsUuidFor(matchId, 2);

      // Verify Innings Items in queue
      final inningsItems = syncManager.engine.queue
          .where((i) => i.entityType == 'innings')
          .toList();
      expect(inningsItems.length, equals(2));
      expect(inningsItems[0].entityId, equals(cloudInningsId1));
      expect(inningsItems[1].entityId, equals(cloudInningsId2));

      // Verify Deliveries in queue
      final deliveryItems = syncManager.engine.queue
          .where((i) => i.entityType == 'delivery')
          .toList();
      expect(deliveryItems.length, equals(2));

      // TEST 3 & 7 & 8: Delivery 1 (Innings 1)
      final del1Payload =
          jsonDecode(deliveryItems[0].payloadJson) as Map<String, dynamic>;
      expect(del1Payload['id'], equals(del1Id));
      expect(del1Payload['match_id'], equals(matchId));
      expect(del1Payload['innings_id'], equals(cloudInningsId1));
      expect(del1Payload['dismissed_player_id'], isNull); // TEST 9
      expect(del1Payload['fielder_id'], isNull); // TEST 9

      // TEST 4 & 7 & 8: Delivery 2 (Innings 2)
      final del2Payload =
          jsonDecode(deliveryItems[1].payloadJson) as Map<String, dynamic>;
      expect(del2Payload['id'], equals(del2Id));
      expect(del2Payload['match_id'], equals(matchId));
      expect(del2Payload['innings_id'], equals(cloudInningsId2));

      // TEST 5: Assert delivery payload NEVER contains '_inn_1' or '_inn_2'
      expect(del1Payload['innings_id'].toString().contains('_inn_1'), isFalse);
      expect(del2Payload['innings_id'].toString().contains('_inn_2'), isFalse);
    });

    test('TEST 6: Malformed innings ID fails validation safely', () {
      final matchId = const Uuid().v4();
      expect(GuestBackupService.parseInningsNumber('abc', matchId), isNull);
      expect(GuestBackupService.parseInningsNumber('${matchId}_inn_3', matchId),
          isNull);
      expect(GuestBackupService.parseInningsNumber('', matchId), isNull);
      expect(GuestBackupService.parseInningsNumber('${matchId}_inn_1', matchId),
          equals(1));
      expect(GuestBackupService.parseInningsNumber('${matchId}_inn_2', matchId),
          equals(2));
    });

    test(
        'TEST 10: Deterministic 22P02 error becomes permanent_failure without retry loop',
        () async {
      final engine = CloudSyncEngine();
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
              'PostgrestException(message: invalid input syntax for type uuid, code: 22P02)');
        },
      );

      expect(engine.queue.first.status, equals('permanent_failure'));
      expect(engine.queue.first.isPermanentFailure, isTrue);
      expect(engine.queue.first.nextRetryAt, isNull);
      engine.dispose();
    });
  });

  group(
      'Section 9 — Full 38-Item Guest Migration Integration Test (Deliveries with UUID innings_id)',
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
        'Full 38-Entity Guest Migration Test: 14 Deliveries reference exact cloud innings UUIDs',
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

      for (final p in [...squadA, ...squadB]) {
        await db.createPlayer(PlayersTableCompanion.insert(
          identityPrivacy: const drift.Value('adult'),
          id: p,
          name: 'Player $p',
          createdAt: 1000,
        ));
      }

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

      for (final p in squadA) {
        await db.addPlayerToTeam(teamAId, p);
      }
      for (final p in squadB) {
        await db.addPlayerToTeam(teamBId, p);
      }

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

      // Insert 7 deliveries for Innings 1 and 7 deliveries for Innings 2 (Total = 14)
      for (int i = 1; i <= 7; i++) {
        await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion(
              eventId: drift.Value(const Uuid().v4()),
              matchId: drift.Value(matchId),
              inningsId: drift.Value('${matchId}_inn_1'),
              overNumber: drift.Value(i > 6 ? 1 : 0),
              legalBallNumber: drift.Value(i > 6 ? 1 : i),
              eventSequence: drift.Value(i),
              sequenceInOver: drift.Value(i > 6 ? 1 : i),
              strikerId: drift.Value(p1),
              nonStrikerId: drift.Value(p2),
              bowlerId: drift.Value(p4),
              runsBatter: const drift.Value(1),
              extrasType: const drift.Value('none'),
              extrasRuns: const drift.Value(0),
              wideRuns: const drift.Value(0),
              noBallRuns: const drift.Value(0),
              byeRuns: const drift.Value(0),
              legByeRuns: const drift.Value(0),
              penaltyRuns: const drift.Value(0),
              isLegal: const drift.Value(true),
              isBoundaryFour: const drift.Value(false),
              isBoundarySix: const drift.Value(false),
              scorerDeviceId: const drift.Value('device_test'),
              previousEventHash: const drift.Value('genesis'),
              clientTimestamp: drift.Value(1000 + i),
            ));
      }

      for (int i = 1; i <= 7; i++) {
        await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion(
              eventId: drift.Value(const Uuid().v4()),
              matchId: drift.Value(matchId),
              inningsId: drift.Value('${matchId}_inn_2'),
              overNumber: drift.Value(i > 6 ? 1 : 0),
              legalBallNumber: drift.Value(i > 6 ? 1 : i),
              eventSequence: drift.Value(i),
              sequenceInOver: drift.Value(i > 6 ? 1 : i),
              strikerId: drift.Value(p4),
              nonStrikerId: drift.Value(p5),
              bowlerId: drift.Value(p1),
              runsBatter: const drift.Value(2),
              extrasType: const drift.Value('none'),
              extrasRuns: const drift.Value(0),
              wideRuns: const drift.Value(0),
              noBallRuns: const drift.Value(0),
              byeRuns: const drift.Value(0),
              legByeRuns: const drift.Value(0),
              penaltyRuns: const drift.Value(0),
              isLegal: const drift.Value(true),
              isBoundaryFour: const drift.Value(false),
              isBoundarySix: const drift.Value(false),
              scorerDeviceId: const drift.Value('device_test'),
              previousEventHash: const drift.Value('genesis'),
              clientTimestamp: drift.Value(2000 + i),
            ));
      }

      final profileId = const Uuid().v4();
      final success = await backupService.startGuestBackup(
        'test_firebase_uid',
        verifiedUserPhone: '+919677077468',
        resolvedProfileId: profileId,
      );

      expect(success, isTrue);

      final queue = syncManager.engine.queue;
      expect(queue.length, equals(38));

      final cloudInnings1 = GuestBackupService.cloudInningsUuidFor(matchId, 1);
      final cloudInnings2 = GuestBackupService.cloudInningsUuidFor(matchId, 2);

      final deliveries =
          queue.where((i) => i.entityType == 'delivery').toList();
      expect(deliveries.length, equals(14));

      for (int i = 0; i < 7; i++) {
        final payload =
            jsonDecode(deliveries[i].payloadJson) as Map<String, dynamic>;
        expect(payload['match_id'], equals(matchId));
        expect(payload['innings_id'], equals(cloudInnings1));
      }

      for (int i = 7; i < 14; i++) {
        final payload =
            jsonDecode(deliveries[i].payloadJson) as Map<String, dynamic>;
        expect(payload['match_id'], equals(matchId));
        expect(payload['innings_id'], equals(cloudInnings2));
      }
    });
  });
}
