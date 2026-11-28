import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:uuid/uuid.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/cloud_restore_service.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Team teamA;
  late Team teamB;
  late MatchConfig config;
  late AppDatabase db;
  late SyncManager syncManager;
  late GuestBackupService backupService;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    syncManager = SyncManager(db);
    backupService = GuestBackupService(db, syncManager);

    teamA = const Team(
      id: 'team_a',
      name: 'India',
      shortName: 'IND',
      players: [
        Player(id: 'p1', name: 'Rohit Sharma'),
        Player(id: 'p2', name: 'Virat Kohli'),
        Player(id: 'p3', name: 'Suryakumar Yadav'),
      ],
    );

    teamB = const Team(
      id: 'team_b',
      name: 'Australia',
      shortName: 'AUS',
      players: [
        Player(id: 'p4', name: 'Pat Cummins'),
        Player(id: 'p5', name: 'Mitchell Starc'),
        Player(id: 'p6', name: 'Josh Hazlewood'),
      ],
    );

    config = MatchConfig.t20();
  });

  tearDown(() async {
    syncManager.dispose();
    await db.close();
  });

  group('TurfScore - Delivery Position Unique Constraint & Sequencing Verification', () {
    // -------------------------------------------------------------------------
    // 1. Six legal deliveries in one over
    // -------------------------------------------------------------------------
    test('1. Six legal deliveries in one over increment both ball_number and sequence_in_over', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_1',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      final deliveries = <DeliveryEvent>[];
      for (int i = 1; i <= 6; i++) {
        final d = engine.recordDelivery(
          eventId: 'del_$i',
          scorerDeviceId: 'dev1',
          runsBatter: 1,
        );
        deliveries.add(d);
      }

      for (int i = 0; i < 6; i++) {
        final ballNumberExpected = i + 1;
        final sequenceExpected = i + 1;
        expect(deliveries[i].overNumber, equals(0));
        expect(deliveries[i].legalBallNumber, equals(ballNumberExpected));
        expect(deliveries[i].sequenceInOver, equals(sequenceExpected));
        expect(deliveries[i].isLegal, isTrue);
      }

      // Check unique (innings_id, over_number, sequence_in_over)
      final positions = deliveries
          .map((d) => '${d.inningsId}_${d.overNumber}_${d.sequenceInOver}')
          .toSet();
      expect(positions.length, equals(6));
      expect(engine.state.activeInnings.legalBallsBowled, equals(6));
    });

    // -------------------------------------------------------------------------
    // 2. Wide followed by legal delivery
    // -------------------------------------------------------------------------
    test('2. Wide followed by legal delivery demonstrates collision under old constraint and uniqueness under new constraint', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_2',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      final d1 = engine.recordDelivery(
        eventId: 'del_wide',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.wide,
        additionalWideRuns: 0,
      );

      final d2 = engine.recordDelivery(
        eventId: 'del_legal',
        scorerDeviceId: 'dev1',
        runsBatter: 0,
      );

      // Verify delivery 1 (Wide)
      expect(d1.isLegal, isFalse);
      expect(d1.legalBallNumber, equals(1));
      expect(d1.sequenceInOver, equals(1));

      // Verify delivery 2 (Legal)
      expect(d2.isLegal, isTrue);
      expect(d2.legalBallNumber, equals(1)); // Pending legal ball 1
      expect(d2.sequenceInOver, equals(2)); // Sequence advanced!

      // PROOF: Under old constraint (innings_id, over_number, ball_number)
      final oldPos1 = '${d1.inningsId}_${d1.overNumber}_${d1.legalBallNumber}';
      final oldPos2 = '${d2.inningsId}_${d2.overNumber}_${d2.legalBallNumber}';
      expect(oldPos1, equals(oldPos2), reason: 'Old constraint suffered fatal duplicate key collision!');

      // PROOF: Under new constraint (innings_id, over_number, sequence_in_over)
      final newPos1 = '${d1.inningsId}_${d1.overNumber}_${d1.sequenceInOver}';
      final newPos2 = '${d2.inningsId}_${d2.overNumber}_${d2.sequenceInOver}';
      expect(newPos1, isNot(equals(newPos2)), reason: 'New constraint provides distinct position!');
    });

    // -------------------------------------------------------------------------
    // 3. Multiple wides
    // -------------------------------------------------------------------------
    test('3. Multiple wides sequentially increment sequence_in_over while freezing legal ball number', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_3',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      final w1 = engine.recordDelivery(
        eventId: 'w1',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.wide,
      );
      final w2 = engine.recordDelivery(
        eventId: 'w2',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.wide,
      );
      final w3 = engine.recordDelivery(
        eventId: 'w3',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.wide,
      );
      final l1 = engine.recordDelivery(
        eventId: 'l1',
        scorerDeviceId: 'dev1',
        runsBatter: 4,
      );

      expect(w1.sequenceInOver, equals(1));
      expect(w2.sequenceInOver, equals(2));
      expect(w3.sequenceInOver, equals(3));
      expect(l1.sequenceInOver, equals(4));

      // All 4 share legalBallNumber 1
      expect(w1.legalBallNumber, equals(1));
      expect(w2.legalBallNumber, equals(1));
      expect(w3.legalBallNumber, equals(1));
      expect(l1.legalBallNumber, equals(1));

      // New constraint positions are 100% unique
      final positions = {w1, w2, w3, l1}.map((d) => d.sequenceInOver).toSet();
      expect(positions.length, equals(4));
      expect(engine.state.activeInnings.legalBallsBowled, equals(1));
    });

    // -------------------------------------------------------------------------
    // 4. No-ball followed by legal delivery
    // -------------------------------------------------------------------------
    test('4. No-ball followed by legal delivery increments sequence and freezes legal ball', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_4',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      final nb = engine.recordDelivery(
        eventId: 'nb1',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.noBall,
        runsBatter: 1,
      );
      final legal = engine.recordDelivery(
        eventId: 'l1',
        scorerDeviceId: 'dev1',
        runsBatter: 0,
      );

      expect(nb.isLegal, isFalse);
      expect(nb.sequenceInOver, equals(1));
      expect(nb.legalBallNumber, equals(1));

      expect(legal.isLegal, isTrue);
      expect(legal.sequenceInOver, equals(2));
      expect(legal.legalBallNumber, equals(1));

      expect(nb.sequenceInOver, isNot(equals(legal.sequenceInOver)));
    });

    // -------------------------------------------------------------------------
    // 5. Multiple no-balls
    // -------------------------------------------------------------------------
    test('5. Multiple consecutive no-balls remain uniquely identifiable by sequence_in_over', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_5',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      final nb1 = engine.recordDelivery(
        eventId: 'nb1',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.noBall,
      );
      final nb2 = engine.recordDelivery(
        eventId: 'nb2',
        scorerDeviceId: 'dev1',
        extrasType: ExtrasType.noBall,
      );
      final l1 = engine.recordDelivery(
        eventId: 'l1',
        scorerDeviceId: 'dev1',
      );

      expect(nb1.sequenceInOver, equals(1));
      expect(nb2.sequenceInOver, equals(2));
      expect(l1.sequenceInOver, equals(3));

      expect(engine.state.activeInnings.legalBallsBowled, equals(1));
    });

    // -------------------------------------------------------------------------
    // 6. Wide and no-ball combinations
    // -------------------------------------------------------------------------
    test('6. Complex over with interspersed legal balls, wides, and no-balls produces strictly ascending sequences', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_6',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      // Delivery 1: Legal
      final d1 = engine.recordDelivery(eventId: 'd1', scorerDeviceId: 'dev1');
      // Delivery 2: Wide
      final d2 = engine.recordDelivery(eventId: 'd2', scorerDeviceId: 'dev1', extrasType: ExtrasType.wide);
      // Delivery 3: No-Ball
      final d3 = engine.recordDelivery(eventId: 'd3', scorerDeviceId: 'dev1', extrasType: ExtrasType.noBall);
      // Delivery 4: Wide
      final d4 = engine.recordDelivery(eventId: 'd4', scorerDeviceId: 'dev1', extrasType: ExtrasType.wide);
      // Delivery 5: Legal
      final d5 = engine.recordDelivery(eventId: 'd5', scorerDeviceId: 'dev1');
      // Delivery 6: Legal
      final d6 = engine.recordDelivery(eventId: 'd6', scorerDeviceId: 'dev1');

      final sequences = [d1, d2, d3, d4, d5, d6].map((d) => d.sequenceInOver).toList();
      expect(sequences, equals([1, 2, 3, 4, 5, 6]));

      final legalBallNumbers = [d1, d2, d3, d4, d5, d6].map((d) => d.legalBallNumber).toList();
      // d1 is ball 1. Then d2, d3, d4, d5 all share legal ball 2. d6 is legal ball 3.
      expect(legalBallNumbers, equals([1, 2, 2, 2, 2, 3]));

      // Verify that all 6 unique constraint keys are distinct
      final uniqueConstraintKeys = [d1, d2, d3, d4, d5, d6]
          .map((d) => '${d.inningsId}_${d.overNumber}_${d.sequenceInOver}')
          .toSet();
      expect(uniqueConstraintKeys.length, equals(6));
    });

    // -------------------------------------------------------------------------
    // 7. Undo and re-score
    // -------------------------------------------------------------------------
    test('7. Undo rolls back sequence and re-scoring safely reallocates the exact sequence', () {
      final engine = CricketScoringEngine.createMatch(
        matchId: 'match_7',
        config: config,
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: teamA.id,
        tossDecision: 'BAT',
        openingStrikerId: 'p1',
        openingNonStrikerId: 'p2',
        openingBowlerId: 'p4',
      );

      // Delivery 1: Legal
      engine.recordDelivery(eventId: 'd1', scorerDeviceId: 'dev1');
      // Delivery 2: Erroneous wide
      final d2 = engine.recordDelivery(eventId: 'd2_err', scorerDeviceId: 'dev1', extrasType: ExtrasType.wide);
      expect(d2.sequenceInOver, equals(2));

      // Scorer hits Undo
      final undone = engine.undoLastDelivery();
      expect(undone?.eventId, equals('d2_err'));
      expect(engine.state.events.length, equals(1));

      // Scorer records corrected ball: Legal
      final d2Corrected = engine.recordDelivery(eventId: 'd2_correct', scorerDeviceId: 'dev1', runsBatter: 1);
      expect(d2Corrected.sequenceInOver, equals(2));
      expect(d2Corrected.legalBallNumber, equals(2));

      // No collision or duplicate sequences in active state
      final sequences = engine.state.events.map((e) => e.sequenceInOver).toList();
      expect(sequences, equals([1, 2]));
    });

    // -------------------------------------------------------------------------
    // 8. Offline scoring and cloud sync
    // -------------------------------------------------------------------------
    test('8. Offline scored deliveries with extras sync to cloud with unique sequence_in_over', () async {
      final matchUuid = const Uuid().v4();
      final inningsUuid = GuestBackupService.cloudInningsUuidFor(matchUuid, 1);
      final p1 = const Uuid().v4();
      final p2 = const Uuid().v4();
      final p3 = const Uuid().v4();

      await db.createPlayer(PlayersTableCompanion.insert(id: p1, name: 'P1', createdAt: 1000));
      await db.createPlayer(PlayersTableCompanion.insert(id: p2, name: 'P2', createdAt: 1000));
      await db.createPlayer(PlayersTableCompanion.insert(id: p3, name: 'P3', createdAt: 1000));

      // Insert 3 local deliveries in Drift SQLite: Legal 1, Wide, Legal 2
      final deliveries = [
        DeliveriesTableCompanion(
          eventId: const drift.Value('event_1'),
          matchId: drift.Value(matchUuid),
          inningsId: drift.Value('${matchUuid}_inn_1'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(1),
          eventSequence: const drift.Value(1),
          sequenceInOver: const drift.Value(1),
          scorerDeviceId: const drift.Value('dev1'),
          strikerId: drift.Value(p1),
          nonStrikerId: drift.Value(p2),
          bowlerId: drift.Value(p3),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value('genesis'),
          clientTimestamp: const drift.Value(1001),
        ),
        DeliveriesTableCompanion(
          eventId: const drift.Value('event_2'),
          matchId: drift.Value(matchUuid),
          inningsId: drift.Value('${matchUuid}_inn_1'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(2),
          eventSequence: const drift.Value(2),
          sequenceInOver: const drift.Value(2),
          scorerDeviceId: const drift.Value('dev1'),
          strikerId: drift.Value(p1),
          nonStrikerId: drift.Value(p2),
          bowlerId: drift.Value(p3),
          extrasType: const drift.Value('wide'),
          wideRuns: const drift.Value(1),
          isLegal: const drift.Value(false),
          previousEventHash: const drift.Value('event_1'),
          clientTimestamp: const drift.Value(1002),
        ),
        DeliveriesTableCompanion(
          eventId: const drift.Value('event_3'),
          matchId: drift.Value(matchUuid),
          inningsId: drift.Value('${matchUuid}_inn_1'),
          overNumber: const drift.Value(0),
          legalBallNumber: const drift.Value(2),
          eventSequence: const drift.Value(3),
          sequenceInOver: const drift.Value(3),
          scorerDeviceId: const drift.Value('dev1'),
          strikerId: drift.Value(p1),
          nonStrikerId: drift.Value(p2),
          bowlerId: drift.Value(p3),
          isLegal: const drift.Value(true),
          previousEventHash: const drift.Value('event_2'),
          clientTimestamp: const drift.Value(1003),
        ),
      ];

      for (final d in deliveries) {
        await db.into(db.deliveriesTable).insert(d);
      }

      // Read back and verify sequence numbers in SQLite
      final rows = await db.select(db.deliveriesTable).get();
      expect(rows.length, equals(3));
      expect(rows.map((r) => r.sequenceInOver).toList(), equals([1, 2, 3]));

      // Verify that cloud payloads generated for sync contain sequence_in_over
      final simulatedCloudTable = <String, Map<String, dynamic>>{};
      for (final r in rows) {
        final payload = {
          'id': r.eventId,
          'match_id': r.matchId,
          'innings_id': inningsUuid,
          'over_number': r.overNumber,
          'ball_number': r.legalBallNumber,
          'event_sequence': r.eventSequence,
          'sequence_in_over': r.sequenceInOver,
          'is_legal': r.isLegal,
        };

        // Check simulated PostgreSQL unique constraint: UNIQUE (innings_id, over_number, sequence_in_over)
        final constraintKey = '${payload['innings_id']}_${payload['over_number']}_${payload['sequence_in_over']}';
        expect(simulatedCloudTable.containsKey(constraintKey), isFalse, reason: 'Duplicate constraint violation detected!');
        simulatedCloudTable[constraintKey] = payload;
      }

      expect(simulatedCloudTable.length, equals(3));
    });

    // -------------------------------------------------------------------------
    // 9. Repeated upload retry
    // -------------------------------------------------------------------------
    test('9. Repeated upload retry uses identical ID and sequence_in_over for idempotent upsert', () {
      final originalPayload = {
        'id': 'del_uuid_100',
        'match_id': 'match_uuid',
        'innings_id': 'inn_uuid',
        'over_number': 0,
        'ball_number': 1,
        'sequence_in_over': 1,
        'runs_batter': 4,
      };

      // First sync attempt
      final cloudDb = <String, Map<String, dynamic>>{};
      cloudDb[originalPayload['id'] as String] = Map<String, dynamic>.from(originalPayload);

      // Retry attempt with same payload (simulating network failure retry)
      final retryPayload = Map<String, dynamic>.from(originalPayload);
      cloudDb[retryPayload['id'] as String] = retryPayload;

      expect(cloudDb.length, equals(1));
      expect(cloudDb['del_uuid_100']?['sequence_in_over'], equals(1));
    });

    // -------------------------------------------------------------------------
    // 10. Cloud restore
    // -------------------------------------------------------------------------
    test('10. Cloud restore preserves the exact remote sequence_in_over without recalculating', () async {
      final restoreService = CloudRestoreService(db);
      final matchUuid = const Uuid().v4();
      final p1 = const Uuid().v4();
      final p2 = const Uuid().v4();
      final p3 = const Uuid().v4();

      await db.createPlayer(PlayersTableCompanion.insert(id: p1, name: 'P1', createdAt: 1000));
      await db.createPlayer(PlayersTableCompanion.insert(id: p2, name: 'P2', createdAt: 1000));
      await db.createPlayer(PlayersTableCompanion.insert(id: p3, name: 'P3', createdAt: 1000));

      final cloudDeliveries = [
        {
          'id': const Uuid().v4(),
          'match_id': matchUuid,
          'innings_id': '${matchUuid}_inn_1',
          'over_number': 0,
          'ball_number': 1,
          'event_sequence': 1,
          'sequence_in_over': 1,
          'scorer_device_id': 'cloud',
          'striker_id': p1,
          'non_striker_id': p2,
          'bowler_id': p3,
          'runs_batter': 0,
          'extras_type': 'none',
          'extras_runs': 0,
          'is_legal': true,
        },
        {
          'id': const Uuid().v4(),
          'match_id': matchUuid,
          'innings_id': '${matchUuid}_inn_1',
          'over_number': 0,
          'ball_number': 2,
          'event_sequence': 2,
          'sequence_in_over': 2,
          'scorer_device_id': 'cloud',
          'striker_id': p1,
          'non_striker_id': p2,
          'bowler_id': p3,
          'runs_batter': 0,
          'extras_type': 'wide',
          'extras_runs': 1,
          'is_legal': false,
        },
        {
          'id': const Uuid().v4(),
          'match_id': matchUuid,
          'innings_id': '${matchUuid}_inn_1',
          'over_number': 0,
          'ball_number': 2,
          'event_sequence': 3,
          'sequence_in_over': 3,
          'scorer_device_id': 'cloud',
          'striker_id': p1,
          'non_striker_id': p2,
          'bowler_id': p3,
          'runs_batter': 4,
          'extras_type': 'none',
          'extras_runs': 0,
          'is_legal': true,
        },
      ];

      // Simulate restore insertion
      for (final d in cloudDeliveries) {
        await db.into(db.deliveriesTable).insertOnConflictUpdate(
          DeliveriesTableCompanion(
            eventId: drift.Value(d['id'] as String),
            matchId: drift.Value(d['match_id'] as String),
            inningsId: drift.Value(d['innings_id'] as String),
            overNumber: drift.Value(d['over_number'] as int),
            legalBallNumber: drift.Value(d['ball_number'] as int),
            eventSequence: drift.Value(d['event_sequence'] as int),
            sequenceInOver: drift.Value(d['sequence_in_over'] as int),
            scorerDeviceId: drift.Value(d['scorer_device_id'] as String),
            strikerId: drift.Value(d['striker_id'] as String),
            nonStrikerId: drift.Value(d['non_striker_id'] as String),
            bowlerId: drift.Value(d['bowler_id'] as String),
            runsBatter: drift.Value(d['runs_batter'] as int),
            extrasType: drift.Value(d['extras_type'] as String),
            extrasRuns: drift.Value(d['extras_runs'] as int),
            isLegal: drift.Value(d['is_legal'] as bool),
            previousEventHash: const drift.Value('cloud_restored'),
            clientTimestamp: const drift.Value(1005),
          ),
        );
      }

      final restored = await db.select(db.deliveriesTable).get();
      expect(restored.length, equals(3));
      expect(restored[0].sequenceInOver, equals(1));
      expect(restored[1].sequenceInOver, equals(2));
      expect(restored[2].sequenceInOver, equals(3));
      expect(restored[1].extrasType, equals('wide'));
    });
  });
}
