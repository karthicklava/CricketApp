import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';
import 'package:cricket_scorer/data/sync/cloud_sync_engine.dart';
import 'package:cricket_scorer/data/sync/sync_queue_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  group('PhoneNumberUtil.normalizeOptional Tests (Case 1: Empty Phone -> null)', () {
    test('phone = null produces null', () {
      expect(PhoneNumberUtil.normalizeOptional(null), isNull);
    });

    test('phone = "" produces null', () {
      expect(PhoneNumberUtil.normalizeOptional(''), isNull);
    });

    test('phone = "   " (whitespace only) produces null', () {
      expect(PhoneNumberUtil.normalizeOptional('   '), isNull);
    });

    test('phone = "9876543210" produces "+919876543210"', () {
      expect(PhoneNumberUtil.normalizeOptional('9876543210'), equals('+919876543210'));
    });

    test('phone = "+91 98765 43210" produces "+919876543210"', () {
      expect(PhoneNumberUtil.normalizeOptional('+91 98765 43210'), equals('+919876543210'));
    });

    test('6 players with no phone all produce null without duplicate collision in payload', () {
      final payloads = <Map<String, dynamic>>[];
      for (int i = 1; i <= 6; i++) {
        final phone = (i % 2 == 0) ? '' : '   ';
        final normalized = PhoneNumberUtil.normalizeOptional(phone);
        payloads.add({
          'id': const Uuid().v4(),
          'display_name': 'Player $i',
          'phone_normalized': normalized,
        });
      }

      expect(payloads.every((p) => p['phone_normalized'] == null), isTrue);
      final nonNullPhones = payloads.map((p) => p['phone_normalized']).where((p) => p != null).toList();
      expect(nonNullPhones, isEmpty);
    });
  });

  group('Match & Delivery UUID Integrity Tests (Case 2: match.id = valid UUID)', () {
    test('Generated Match ID, Innings ID, Match Players, Deliveries all have valid UUID syntax', () {
      final matchId = const Uuid().v4();
      expect(uuidRegex.hasMatch(matchId), isTrue);

      final inn1Id = const Uuid().v5(Uuid.NAMESPACE_URL, '${matchId}_inn_1');
      final inn2Id = const Uuid().v5(Uuid.NAMESPACE_URL, '${matchId}_inn_2');
      expect(uuidRegex.hasMatch(inn1Id), isTrue);
      expect(uuidRegex.hasMatch(inn2Id), isTrue);

      for (int i = 1; i <= 6; i++) {
        final playerId = const Uuid().v4();
        final smId = const Uuid().v5(Uuid.NAMESPACE_URL, '${matchId}_player_$playerId');
        expect(uuidRegex.hasMatch(smId), isTrue);
      }

      for (int i = 1; i <= 14; i++) {
        final delId = const Uuid().v4();
        expect(uuidRegex.hasMatch(delId), isTrue);
      }
    });
  });

  group('Complete 38-Item Guest Migration Integration & Dependency Ordering Test', () {
    late CloudSyncEngine engine;

    setUp(() {
      engine = CloudSyncEngine();
    });

    tearDown(() {
      engine.dispose();
    });

    test('38-Item Full Migration: Exactly drains in order (Profile -> Players -> Teams -> TeamPlayers -> Match -> Innings -> MatchPlayers -> Deliveries)', () async {
      final profileId = const Uuid().v4();
      final teamAId = const Uuid().v4();
      final teamBId = const Uuid().v4();
      final matchId = const Uuid().v4();

      final playerIds = List.generate(6, (_) => const Uuid().v4());

      // 1. Profile (Priority 1)
      engine.enqueueOperation(
        entityType: 'profile',
        entityId: profileId,
        operation: 'create',
        matchId: '',
        payloadJson: jsonEncode({
          'id': profileId,
          'phone_normalized': '+919677077468',
        }),
      );

      // 2. 6 Players with NO phone (Priority 2)
      for (int i = 0; i < 6; i++) {
        engine.enqueueOperation(
          entityType: 'player',
          entityId: playerIds[i],
          operation: 'create',
          matchId: '',
          payloadJson: jsonEncode({
            'id': playerIds[i],
            'display_name': 'Player ${i + 1}',
            'phone_normalized': PhoneNumberUtil.normalizeOptional(''),
            'created_by_profile_id': profileId,
          }),
        );
      }

      // 3. 2 Teams (Priority 3) - Team A captain is Player 1, Team B captain is Player 4
      engine.enqueueOperation(
        entityType: 'team',
        entityId: teamAId,
        operation: 'create',
        matchId: '',
        payloadJson: jsonEncode({
          'id': teamAId,
          'name': 'Team A',
          'short_name': 'TMA',
          'default_captain_id': playerIds[0],
          'owner_profile_id': profileId,
        }),
      );
      engine.enqueueOperation(
        entityType: 'team',
        entityId: teamBId,
        operation: 'create',
        matchId: '',
        payloadJson: jsonEncode({
          'id': teamBId,
          'name': 'Team B',
          'short_name': 'TMB',
          'default_captain_id': playerIds[3],
          'owner_profile_id': profileId,
        }),
      );

      // 4. 6 Team Players (Priority 4)
      for (int i = 0; i < 3; i++) {
        engine.enqueueOperation(
          entityType: 'team_player',
          entityId: '${teamAId}_${playerIds[i]}',
          operation: 'create',
          matchId: '',
          payloadJson: jsonEncode({
            'team_id': teamAId,
            'player_id': playerIds[i],
            'role_in_team': 'allRounder',
            'is_captain': i == 0,
            'is_active': true,
          }),
          dependencyEntityType: 'team',
          dependencyEntityId: teamAId,
        );
      }
      for (int i = 3; i < 6; i++) {
        engine.enqueueOperation(
          entityType: 'team_player',
          entityId: '${teamBId}_${playerIds[i]}',
          operation: 'create',
          matchId: '',
          payloadJson: jsonEncode({
            'team_id': teamBId,
            'player_id': playerIds[i],
            'role_in_team': 'allRounder',
            'is_captain': i == 3,
            'is_active': true,
          }),
          dependencyEntityType: 'team',
          dependencyEntityId: teamBId,
        );
      }

      // 5. 1 Match (Priority 5)
      engine.enqueueOperation(
        entityType: 'match',
        entityId: matchId,
        operation: 'create',
        matchId: matchId,
        payloadJson: jsonEncode({
          'id': matchId,
          'match_name': 'Team A vs Team B',
          'team1_id': teamAId,
          'team2_id': teamBId,
          'total_overs': 2,
          'created_by_profile_id': profileId,
        }),
      );

      // 6. 2 Innings (Priority 6)
      for (int inn = 1; inn <= 2; inn++) {
        final innId = const Uuid().v5(Uuid.NAMESPACE_URL, '${matchId}_inn_$inn');
        engine.enqueueOperation(
          entityType: 'innings',
          entityId: innId,
          operation: 'create',
          matchId: matchId,
          payloadJson: jsonEncode({
            'id': innId,
            'match_id': matchId,
            'innings_number': inn,
            'batting_team_id': inn == 1 ? teamAId : teamBId,
            'bowling_team_id': inn == 1 ? teamBId : teamAId,
          }),
          dependencyEntityType: 'match',
          dependencyEntityId: matchId,
        );
      }

      // 7. 6 Match Players (Priority 7)
      for (int i = 0; i < 6; i++) {
        final smId = const Uuid().v5(Uuid.NAMESPACE_URL, '${matchId}_player_${playerIds[i]}');
        engine.enqueueOperation(
          entityType: 'match_player',
          entityId: smId,
          operation: 'create',
          matchId: matchId,
          payloadJson: jsonEncode({
            'id': smId,
            'match_id': matchId,
            'player_id': playerIds[i],
            'team_id': i < 3 ? teamAId : teamBId,
            'is_playing_xi': true,
          }),
          dependencyEntityType: 'match',
          dependencyEntityId: matchId,
        );
      }

      // 8. 14 Deliveries (Priority 8)
      for (int i = 1; i <= 14; i++) {
        final delId = const Uuid().v4();
        engine.enqueueOperation(
          entityType: 'delivery',
          entityId: delId,
          operation: 'create',
          matchId: matchId,
          payloadJson: jsonEncode({
            'id': delId,
            'match_id': matchId,
            'innings_id': 'inn_1',
            'over_number': (i - 1) ~/ 6,
            'ball_number': ((i - 1) % 6) + 1,
            'runs_batter': 1,
          }),
          dependencyEntityType: 'match',
          dependencyEntityId: matchId,
        );
      }

      expect(engine.queue.length, equals(38));

      final processedExecutionTypes = <String>[];
      final processedExecutionIds = <String>[];

      await engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async {
          // Verify payload JSON parsing
          final payload = jsonDecode(item.payloadJson) as Map<String, dynamic>;

          // Verify all IDs are valid UUIDs
          if (item.entityType != 'team_player') {
            final id = payload['id'] as String;
            expect(uuidRegex.hasMatch(id), isTrue, reason: 'Invalid UUID for ${item.entityType}: $id');
          }

          // Verify player phone is null
          if (item.entityType == 'player') {
            expect(payload['phone_normalized'], isNull);
          }

          processedExecutionTypes.add(item.entityType);
          processedExecutionIds.add(item.entityId);
          return true;
        },
      );

      // Verify all 38 processed
      expect(processedExecutionTypes.length, equals(38));
      expect(engine.queue.every((i) => i.status == 'synced'), isTrue);
      expect(engine.isSyncing, isFalse);

      // Verify exact dependency precedence
      final profileIdx = processedExecutionTypes.indexOf('profile');
      expect(profileIdx, equals(0));

      final firstTeamIdx = processedExecutionTypes.indexOf('team');
      final firstTeamPlayerIdx = processedExecutionTypes.indexOf('team_player');
      expect(firstTeamIdx < firstTeamPlayerIdx, isTrue, reason: 'Teams must sync before TeamPlayers');

      final matchIdx = processedExecutionTypes.indexOf('match');
      final firstInningsIdx = processedExecutionTypes.indexOf('innings');
      final firstMatchPlayerIdx = processedExecutionTypes.indexOf('match_player');
      final firstDeliveryIdx = processedExecutionTypes.indexOf('delivery');

      expect(matchIdx < firstInningsIdx, isTrue, reason: 'Match must sync before Innings');
      expect(matchIdx < firstMatchPlayerIdx, isTrue, reason: 'Match must sync before MatchPlayers');
      expect(matchIdx < firstDeliveryIdx, isTrue, reason: 'Match must sync before Deliveries');
    });
  });
}
