import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:uuid/uuid.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Complete Guest Migration Data Integrity & Completeness Suite', () {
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
        'All 8 entities preserve complete business metadata without defaults or data loss',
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

      // Insert Players with distinct roles and captaincy
      await db.createPlayer(PlayersTableCompanion.insert(
        identityPrivacy: const drift.Value('adult'),
        id: p1,
        name: 'Dhoni',
        phone: const drift.Value('+919876543210'),
        role: const drift.Value('wicketKeeperBatter'),
        battingStyle: const drift.Value('rightHanded'),
        bowlingStyle: const drift.Value('rightArmMedium'),
        jerseyNumber: const drift.Value('7'),
        isCaptain: const drift.Value(true),
        isWicketKeeper: const drift.Value(true),
        createdAt: 1000,
      ));

      await db.createPlayer(PlayersTableCompanion.insert(
        identityPrivacy: const drift.Value('adult'),
        id: p2,
        name: 'Virat',
        phone: const drift.Value('+919876543211'),
        role: const drift.Value('batter'),
        battingStyle: const drift.Value('rightHanded'),
        bowlingStyle: const drift.Value('notSet'),
        jerseyNumber: const drift.Value('18'),
        isCaptain: const drift.Value(false),
        isWicketKeeper: const drift.Value(false),
        createdAt: 1000,
      ));

      await db.createPlayer(PlayersTableCompanion.insert(
        identityPrivacy: const drift.Value('adult'),
        id: p3,
        name: 'Bumrah',
        phone: const drift.Value(null),
        role: const drift.Value('bowler'),
        battingStyle: const drift.Value('rightHanded'),
        bowlingStyle: const drift.Value('rightArmFast'),
        jerseyNumber: const drift.Value('93'),
        isCaptain: const drift.Value(false),
        isWicketKeeper: const drift.Value(false),
        createdAt: 1000,
      ));

      await db.createPlayer(PlayersTableCompanion.insert(
        identityPrivacy: const drift.Value('adult'),
        id: p4,
        name: 'Rohit',
        phone: const drift.Value('+919876543212'),
        role: const drift.Value('batter'),
        battingStyle: const drift.Value('rightHanded'),
        bowlingStyle: const drift.Value('rightArmOffSpin'),
        jerseyNumber: const drift.Value('45'),
        isCaptain: const drift.Value(true),
        isWicketKeeper: const drift.Value(false),
        createdAt: 1000,
      ));

      await db.createPlayer(PlayersTableCompanion.insert(
        identityPrivacy: const drift.Value('adult'),
        id: p5,
        name: 'Pant',
        phone: const drift.Value('+919876543213'),
        role: const drift.Value('wicketKeeperBatter'),
        battingStyle: const drift.Value('leftHanded'),
        bowlingStyle: const drift.Value('notSet'),
        jerseyNumber: const drift.Value('17'),
        isCaptain: const drift.Value(false),
        isWicketKeeper: const drift.Value(true),
        createdAt: 1000,
      ));

      await db.createPlayer(PlayersTableCompanion.insert(
        identityPrivacy: const drift.Value('adult'),
        id: p6,
        name: 'Shami',
        phone: const drift.Value(null),
        role: const drift.Value('bowler'),
        battingStyle: const drift.Value('rightHanded'),
        bowlingStyle: const drift.Value('rightArmFast'),
        jerseyNumber: const drift.Value('11'),
        isCaptain: const drift.Value(false),
        isWicketKeeper: const drift.Value(false),
        createdAt: 1000,
      ));

      // Insert Teams
      await db.createTeam(TeamsTableCompanion.insert(
        id: teamAId,
        name: 'Chennai Kings',
        shortName: 'CSK',
        city: const drift.Value('Chennai'),
        color: const drift.Value('#FFFF00'),
        defaultCaptainId: drift.Value(p1),
        createdAt: 1000,
      ));

      await db.createTeam(TeamsTableCompanion.insert(
        id: teamBId,
        name: 'Mumbai Stars',
        shortName: 'MI',
        city: const drift.Value('Mumbai'),
        color: const drift.Value('#0000FF'),
        defaultCaptainId: drift.Value(p4),
        createdAt: 1000,
      ));

      // Add Players to Teams
      for (final p in squadA) {
        await db.addPlayerToTeam(teamAId, p);
      }
      for (final p in squadB) {
        await db.addPlayerToTeam(teamBId, p);
      }

      // Completed match setup state with stateJson
      final stateJsonMap = {
        'matchId': matchId,
        'config': {
          'format': 't20',
          'totalOvers': 2,
          'ballsPerOver': 6,
          'maxOversPerBowler': 1,
          'allowConsecutiveOvers': false,
        },
        'teamA': {
          'id': teamAId,
          'name': 'Chennai Kings',
          'shortName': 'CSK',
          'players': [
            {'id': p1, 'name': 'Dhoni'},
            {'id': p2, 'name': 'Virat'},
            {'id': p3, 'name': 'Bumrah'}
          ],
          'captainId': p1,
          'wicketKeeperId': p1,
        },
        'teamB': {
          'id': teamBId,
          'name': 'Mumbai Stars',
          'shortName': 'MI',
          'players': [
            {'id': p4, 'name': 'Rohit'},
            {'id': p5, 'name': 'Pant'},
            {'id': p6, 'name': 'Shami'}
          ],
          'captainId': p4,
          'wicketKeeperId': p5,
        },
        'tossWinnerTeamId': teamAId,
        'tossDecision': 'BAT',
        'tossCallingTeamId': teamBId,
        'tossCall': 'HEADS',
        'coinResult': 'HEADS',
        'status': 'completed',
        'currentInningsIndex': 1,
        'innings': [
          {
            'inningsId': '${matchId}_inn_1',
            'battingTeamId': teamAId,
            'bowlingTeamId': teamBId,
            'inningsNumber': 1,
            'totalRuns': 18,
            'totalWickets': 1,
            'legalBallsBowled': 6,
            'strikerId': p1,
            'nonStrikerId': p2,
            'isCompleted': true,
            'flowState': 'inningsCompleted',
            'playingMemberCountSnapshot': 3,
            'maximumWickets': 2,
            'battingOrder': [p1, p2],
          },
          {
            'inningsId': '${matchId}_inn_2',
            'battingTeamId': teamBId,
            'bowlingTeamId': teamAId,
            'inningsNumber': 2,
            'totalRuns': 14,
            'totalWickets': 2,
            'legalBallsBowled': 6,
            'strikerId': p4,
            'nonStrikerId': p5,
            'isCompleted': true,
            'flowState': 'inningsCompleted',
            'playingMemberCountSnapshot': 3,
            'maximumWickets': 2,
            'battingOrder': [p4, p5],
          }
        ],
        'events': [],
        'result': {
          'winnerTeamId': teamAId,
          'resultString': 'Chennai Kings won by 4 runs',
          'winByRuns': 4,
          'winByWickets': 0,
          'isTie': false,
        },
        'loserTeamId': teamBId,
        'resultType': 'winByRuns',
        'endedManually': false,
        'endedAt': 1788116800000,
      };

      await db.createMatch(MatchesTableCompanion(
        id: drift.Value(matchId),
        matchName: const drift.Value('CSK vs MI'),
        teamAId: drift.Value(teamAId),
        teamBId: drift.Value(teamBId),
        format: const drift.Value('t20'),
        totalOvers: const drift.Value(2),
        ballsPerOver: const drift.Value(6),
        maxOversPerBowler: const drift.Value(1),
        allowConsecutiveOvers: const drift.Value(false),
        venueName: const drift.Value('Chepauk Stadium'),
        scheduledAt: const drift.Value(1788116700000),
        startedAt: const drift.Value(1788116710000),
        tossWinnerTeamId: drift.Value(teamAId),
        tossDecision: const drift.Value('BAT'),
        tossCallingTeamId: drift.Value(teamBId),
        tossCall: const drift.Value('HEADS'),
        coinResult: const drift.Value('HEADS'),
        teamACaptainId: drift.Value(p1),
        teamBCaptainId: drift.Value(p4),
        teamAWicketkeeperId: drift.Value(p1),
        teamBWicketkeeperId: drift.Value(p5),
        currentScorerDeviceId: const drift.Value('device_001'),
        createdAt: const drift.Value(1788116700000),
        teamASquadJson: drift.Value(jsonEncode(squadA)),
        teamBSquadJson: drift.Value(jsonEncode(squadB)),
        status: const drift.Value('completed'),
        stateJson: drift.Value(jsonEncode(stateJsonMap)),
        endedAt: const drift.Value(1788116800000),
      ));

      // Innings 1: 6 deliveries (Total = 18 runs, 1 wicket)
      for (int i = 1; i <= 6; i++) {
        await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion(
              eventId: drift.Value(const Uuid().v4()),
              matchId: drift.Value(matchId),
              inningsId: drift.Value('${matchId}_inn_1'),
              overNumber: const drift.Value(0),
              legalBallNumber: drift.Value(i),
              eventSequence: drift.Value(i),
              sequenceInOver: drift.Value(i),
              strikerId: drift.Value(p1),
              nonStrikerId: drift.Value(p2),
              bowlerId: drift.Value(p6),
              runsBatter: drift.Value(i == 1 ? 4 : (i == 2 ? 6 : 2)),
              extrasType: const drift.Value('none'),
              extrasRuns: const drift.Value(0),
              wideRuns: const drift.Value(0),
              noBallRuns: const drift.Value(0),
              byeRuns: const drift.Value(0),
              legByeRuns: const drift.Value(0),
              penaltyRuns: const drift.Value(0),
              isLegal: const drift.Value(true),
              isBoundaryFour: drift.Value(i == 1),
              isBoundarySix: drift.Value(i == 2),
              wicketType: drift.Value(i == 6 ? 'bowled' : null),
              dismissedPlayerId: drift.Value(i == 6 ? p1 : null),
              scorerDeviceId: const drift.Value('device_001'),
              previousEventHash: const drift.Value('hash_inn1'),
              clientTimestamp: drift.Value(1788116710000 + i),
            ));
      }

      // Innings 2: 6 deliveries (Total = 14 runs, 2 wickets)
      for (int i = 1; i <= 6; i++) {
        await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion(
              eventId: drift.Value(const Uuid().v4()),
              matchId: drift.Value(matchId),
              inningsId: drift.Value('${matchId}_inn_2'),
              overNumber: const drift.Value(0),
              legalBallNumber: drift.Value(i),
              eventSequence: drift.Value(6 + i),
              sequenceInOver: drift.Value(i),
              strikerId: drift.Value(p4),
              nonStrikerId: drift.Value(p5),
              bowlerId: drift.Value(p3),
              runsBatter: drift.Value(i == 1 ? 6 : 1),
              extrasType: const drift.Value('none'),
              extrasRuns: const drift.Value(0),
              wideRuns: const drift.Value(0),
              noBallRuns: const drift.Value(0),
              byeRuns: const drift.Value(0),
              legByeRuns: const drift.Value(0),
              penaltyRuns: const drift.Value(0),
              isLegal: const drift.Value(true),
              isBoundaryFour: const drift.Value(false),
              isBoundarySix: drift.Value(i == 1),
              wicketType: drift.Value(i == 4 || i == 5 ? 'caught' : null),
              dismissedPlayerId:
                  drift.Value(i == 4 ? p4 : (i == 5 ? p5 : null)),
              fielderId: drift.Value(i == 4 || i == 5 ? p2 : null),
              scorerDeviceId: const drift.Value('device_001'),
              previousEventHash: const drift.Value('hash_inn2'),
              clientTimestamp: drift.Value(1788116750000 + i),
            ));
      }

      final deliveries = await db.getDeliveriesForMatch(matchId);
      stateJsonMap['events'] =
          deliveries.map((delivery) => delivery.toJson()).toList();
      await (db.update(db.matchesTable)..where((m) => m.id.equals(matchId)))
          .write(MatchesTableCompanion(
        stateJson: drift.Value(jsonEncode(stateJsonMap)),
      ));

      final profileId = const Uuid().v4();
      final success = await backupService.startGuestBackup(
        'firebase_user_789',
        verifiedUserPhone: '+919876543210',
        resolvedProfileId: profileId,
      );

      expect(success, isTrue);

      final queue = syncManager.engine.queue;

      // 1. MATCH AUDIT
      final matchItem = queue.firstWhere((i) => i.entityType == 'match');
      final matchPayload =
          jsonDecode(matchItem.payloadJson) as Map<String, dynamic>;

      expect(matchPayload['id'], equals(matchId));
      expect(matchPayload['match_name'], equals('CSK vs MI'));
      expect(matchPayload['team1_id'], equals(teamAId));
      expect(matchPayload['team2_id'], equals(teamBId));
      expect(matchPayload['format'], equals('t20'));
      expect(matchPayload['total_overs'], equals(2));
      expect(matchPayload['balls_per_over'], equals(6));
      expect(matchPayload['max_overs_per_bowler'], equals(1));
      expect(matchPayload['allow_consecutive_overs'], equals(false));
      expect(matchPayload['venue_name'], equals('Chepauk Stadium'));
      expect(matchPayload['created_at'], isNotNull);
      expect(matchPayload.containsKey('match_date'), isFalse);
      expect(matchPayload['status'], equals('live'));
      expect(matchPayload['created_by_profile_id'], equals(profileId));

      // Toss & Roles
      expect(matchPayload['toss_calling_team_id'], equals(teamBId));
      expect(matchPayload['toss_winner_team_id'], equals(teamAId));
      expect(matchPayload['toss_decision'], equals('BAT'));
      expect(matchPayload['toss_call'], equals('HEADS'));
      expect(matchPayload['coin_result'], equals('HEADS'));
      expect(matchPayload.containsKey('batting_first_team_id'), isFalse);
      expect(matchPayload['team_a_captain_id'], equals(p1));
      expect(matchPayload['team_b_captain_id'], equals(p4));
      expect(matchPayload['team_a_wicketkeeper_id'], equals(p1));
      expect(matchPayload['team_b_wicketkeeper_id'], equals(p5));

      // Finalization carries the outcome and the active delivery ledger.
      final endItem = queue.singleWhere((i) => i.entityType == 'match_end');
      final finalization =
          jsonDecode(endItem.payloadJson) as Map<String, dynamic>;
      expect(finalization['status'], 'completed');
      expect(finalization['delivery_ids'], hasLength(12));
      expect(finalization['winner_team_id'], equals(teamAId));
      expect(finalization['loser_team_id'], equals(teamBId));
      expect(finalization['result_type'], equals('winByRuns'));
      expect(
          finalization['result_text'], equals('Chennai Kings won by 4 runs'));
      expect(finalization['ended_at'], isNotNull);

      // 2. INNINGS AUDIT
      final inningsItems =
          queue.where((i) => i.entityType == 'innings').toList();
      expect(inningsItems.length, equals(2));

      final inn1Payload =
          jsonDecode(inningsItems[0].payloadJson) as Map<String, dynamic>;
      expect(inn1Payload['innings_number'], equals(1));
      expect(inn1Payload['batting_team_id'], equals(teamAId));
      expect(inn1Payload['bowling_team_id'], equals(teamBId));
      expect(inn1Payload['total_runs'], equals(18));
      expect(inn1Payload['total_wickets'], equals(1));
      expect(inn1Payload['total_overs'], equals(1.0));
      expect(inn1Payload['status'], equals('completed'));

      final inn2Payload =
          jsonDecode(inningsItems[1].payloadJson) as Map<String, dynamic>;
      expect(inn2Payload['innings_number'], equals(2));
      expect(inn2Payload['batting_team_id'], equals(teamBId));
      expect(inn2Payload['bowling_team_id'], equals(teamAId));
      expect(inn2Payload['total_runs'], equals(14));
      expect(inn2Payload['total_wickets'], equals(2));
      expect(inn2Payload['total_overs'], equals(1.0));
      expect(inn2Payload['status'], equals('completed'));

      // 3. TEAM PLAYERS AUDIT
      final teamPlayerItems =
          queue.where((i) => i.entityType == 'team_player').toList();
      expect(teamPlayerItems.length, equals(6));

      final dhoniTP =
          teamPlayerItems.firstWhere((i) => i.entityId == '${teamAId}_$p1');
      final dhoniPayload =
          jsonDecode(dhoniTP.payloadJson) as Map<String, dynamic>;
      expect(dhoniPayload['role_in_team'], equals('wicketKeeperBatter'));
      expect(dhoniPayload['is_captain'], isTrue);

      final rohitTP =
          teamPlayerItems.firstWhere((i) => i.entityId == '${teamBId}_$p4');
      final rohitPayload =
          jsonDecode(rohitTP.payloadJson) as Map<String, dynamic>;
      expect(rohitPayload['role_in_team'], equals('batter'));
      expect(rohitPayload['is_captain'], isTrue);

      final bumrahTP =
          teamPlayerItems.firstWhere((i) => i.entityId == '${teamAId}_$p3');
      final bumrahPayload =
          jsonDecode(bumrahTP.payloadJson) as Map<String, dynamic>;
      expect(bumrahPayload['role_in_team'], equals('bowler'));
      expect(bumrahPayload['is_captain'], isFalse);

      // 4. MATCH PLAYERS AUDIT
      final matchPlayerItems =
          queue.where((i) => i.entityType == 'match_player').toList();
      expect(matchPlayerItems.length, equals(6));

      final dhoniMP =
          matchPlayerItems.firstWhere((i) => i.entityId == '${matchId}_$p1');
      final dhoniMPPayload =
          jsonDecode(dhoniMP.payloadJson) as Map<String, dynamic>;
      expect(dhoniMPPayload['is_captain'], isTrue);
      expect(dhoniMPPayload['is_wicket_keeper'], isTrue);

      final viratMP =
          matchPlayerItems.firstWhere((i) => i.entityId == '${matchId}_$p2');
      final viratMPPayload =
          jsonDecode(viratMP.payloadJson) as Map<String, dynamic>;
      expect(viratMPPayload['is_captain'], isFalse);
      expect(viratMPPayload['is_wicket_keeper'], isFalse);

      final pantMP =
          matchPlayerItems.firstWhere((i) => i.entityId == '${matchId}_$p5');
      final pantMPPayload =
          jsonDecode(pantMP.payloadJson) as Map<String, dynamic>;
      expect(pantMPPayload['is_captain'], isFalse);
      expect(pantMPPayload['is_wicket_keeper'], isTrue);

      // 5. DELIVERIES AUDIT
      final deliveryItems =
          queue.where((i) => i.entityType == 'delivery').toList();
      expect(deliveryItems.length, equals(12));

      final cloudInnings1 = GuestBackupService.cloudInningsUuidFor(matchId, 1);
      final cloudInnings2 = GuestBackupService.cloudInningsUuidFor(matchId, 2);

      for (int i = 0; i < 6; i++) {
        final payload =
            jsonDecode(deliveryItems[i].payloadJson) as Map<String, dynamic>;
        expect(payload['match_id'], equals(matchId));
        expect(payload['innings_id'], equals(cloudInnings1));
      }

      for (int i = 6; i < 12; i++) {
        final payload =
            jsonDecode(deliveryItems[i].payloadJson) as Map<String, dynamic>;
        expect(payload['match_id'], equals(matchId));
        expect(payload['innings_id'], equals(cloudInnings2));
      }
    });
  });
}
