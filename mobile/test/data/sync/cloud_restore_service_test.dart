import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/match_repository.dart';
import 'package:cricket_scorer/data/repositories/team_repository.dart';
import 'package:cricket_scorer/data/stats/player_stats_calculator.dart';
import 'package:cricket_scorer/data/sync/cloud_restore_service.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';

class MockSupabaseClient extends Fake implements SupabaseClient {
  final Map<String, List<Map<String, dynamic>>> tables;

  final Map<String, dynamic>? participantDirectory;
  List<String>? requestedParticipantMatchIds;

  MockSupabaseClient(this.tables, {this.participantDirectory});

  @override
  PostgrestFilterBuilder<T> rpc<T>(String fn, {
    Map<String, dynamic>? params,
    get = false,
  }) {
    expect(fn, 'get_participant_scorecard_directory_rpc');
    requestedParticipantMatchIds = params!['p_match_ids'] as List<String>;
    return _MockRpcResult<T>(participantDirectory as T);
  }

  @override
  SupabaseQueryBuilder from(String table) {
    return MockSupabaseQueryBuilder(tables[table] ?? []);
  }
}

class _MockRpcResult<T> extends Fake implements PostgrestFilterBuilder<T> {
  final T value;

  _MockRpcResult(this.value);

  @override
  Future<R> then<R>(FutureOr<R> Function(T value) onValue, {Function? onError}) =>
      Future.value(value).then(onValue, onError: onError);
}

class MockSupabaseQueryBuilder extends Fake implements SupabaseQueryBuilder {
  final List<Map<String, dynamic>> data;

  MockSupabaseQueryBuilder(this.data);

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> select([String columns = '*']) {
    return MockPostgrestFilterBuilder(data);
  }
}

class MockPostgrestFilterBuilder extends Fake
    implements PostgrestFilterBuilder<List<Map<String, dynamic>>> {
  final List<Map<String, dynamic>> data;

  MockPostgrestFilterBuilder(this.data);

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> or(String filters, {String? referencedTable}) {
    return this;
  }

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> eq(String column, Object value) {
    final filtered = data.where((row) => row[column] == value).toList();
    return MockPostgrestFilterBuilder(filtered);
  }

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> filter(String column, String operator, Object? value) {
    return this;
  }

  @override
  PostgrestFilterBuilder<List<Map<String, dynamic>>> inFilter(String column, List values) {
    final strValues = values.map((v) => v.toString()).toSet();
    final filtered = data.where((row) => strValues.contains(row[column]?.toString())).toList();
    return MockPostgrestFilterBuilder(filtered);
  }

  @override
  PostgrestTransformBuilder<List<Map<String, dynamic>>> order(String column, {bool ascending = true, bool nullsFirst = false, String? referencedTable}) {
    return this;
  }

  @override
  PostgrestTransformBuilder<List<Map<String, dynamic>>> range(
    int from, int to, {String? referencedTable}
  ) {
    return MockPostgrestFilterBuilder(data.skip(from).take(to - from + 1).toList());
  }

  @override
  Future<R> then<R>(
    FutureOr<R> Function(List<Map<String, dynamic>> value) onValue, {
    Function? onError,
  }) {
    return Future.value(data).then(onValue, onError: onError);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CloudRestoreService Tests — Clean Device Restore & Pull Sync', () {
    late AppDatabase db;
    final profileId = const Uuid().v4();
    final teamAId = const Uuid().v4();
    final teamBId = const Uuid().v4();
    final matchId = const Uuid().v4();

    final p1 = const Uuid().v4();
    final p2 = const Uuid().v4();
    final p3 = const Uuid().v4();
    final p4 = const Uuid().v4();
    final p5 = const Uuid().v4();
    final p6 = const Uuid().v4();

    final cloudInningsId1 = GuestBackupService.cloudInningsUuidFor(matchId, 1);
    final cloudInningsId2 = GuestBackupService.cloudInningsUuidFor(matchId, 2);

    late Map<String, List<Map<String, dynamic>>> mockCloudTables;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());

      mockCloudTables = {
        'players': [
          {
            'id': p1,
            'display_name': 'Dhoni',
            'phone_normalized': '+919876543210',
            'role': 'wicketKeeperBatter',
            'batting_style': 'rightHanded',
            'bowling_style': 'rightArmMedium',
            'jersey_number': '7',
            'is_captain': true,
            'is_wicket_keeper': true,
            'created_by_profile_id': profileId,
            'claimed_by_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
          {
            'id': p2,
            'display_name': 'Virat',
            'phone_normalized': '+919876543211',
            'role': 'batter',
            'batting_style': 'rightHanded',
            'bowling_style': 'notSet',
            'jersey_number': '18',
            'is_captain': false,
            'is_wicket_keeper': false,
            'created_by_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
          {
            'id': p3,
            'display_name': 'Bumrah',
            'phone_normalized': null,
            'role': 'bowler',
            'batting_style': 'rightHanded',
            'bowling_style': 'rightArmFast',
            'jersey_number': '93',
            'is_captain': false,
            'is_wicket_keeper': false,
            'created_by_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
          {
            'id': p4,
            'display_name': 'Rohit',
            'phone_normalized': '+919876543212',
            'role': 'batter',
            'batting_style': 'rightHanded',
            'bowling_style': 'rightArmOffSpin',
            'jersey_number': '45',
            'is_captain': true,
            'is_wicket_keeper': false,
            'created_by_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
          {
            'id': p5,
            'display_name': 'Pant',
            'phone_normalized': '+919876543213',
            'role': 'wicketKeeperBatter',
            'batting_style': 'leftHanded',
            'bowling_style': 'notSet',
            'jersey_number': '17',
            'is_captain': false,
            'is_wicket_keeper': true,
            'created_by_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
          {
            'id': p6,
            'display_name': 'Shami',
            'phone_normalized': null,
            'role': 'bowler',
            'batting_style': 'rightHanded',
            'bowling_style': 'rightArmFast',
            'jersey_number': '11',
            'is_captain': false,
            'is_wicket_keeper': false,
            'created_by_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
        ],
        'teams': [
          {
            'id': teamAId,
            'name': 'Chennai Kings',
            'short_name': 'CSK',
            'city': 'Chennai',
            'color': '#FFFF00',
            'logo_url': null,
            'default_captain_id': p1,
            'owner_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
          {
            'id': teamBId,
            'name': 'Mumbai Stars',
            'short_name': 'MI',
            'city': 'Mumbai',
            'color': '#0000FF',
            'logo_url': null,
            'default_captain_id': p4,
            'owner_profile_id': profileId,
            'created_at': '2026-08-30T10:00:00.000Z',
          },
        ],
        'team_players': [
          {'team_id': teamAId, 'player_id': p1, 'is_active': true, 'created_at': '2026-08-30T10:00:00.000Z'},
          {'team_id': teamAId, 'player_id': p2, 'is_active': true, 'created_at': '2026-08-30T10:00:00.000Z'},
          {'team_id': teamAId, 'player_id': p3, 'is_active': true, 'created_at': '2026-08-30T10:00:00.000Z'},
          {'team_id': teamBId, 'player_id': p4, 'is_active': true, 'created_at': '2026-08-30T10:00:00.000Z'},
          {'team_id': teamBId, 'player_id': p5, 'is_active': true, 'created_at': '2026-08-30T10:00:00.000Z'},
          {'team_id': teamBId, 'player_id': p6, 'is_active': true, 'created_at': '2026-08-30T10:00:00.000Z'},
        ],
        'matches': [
          {
            'id': matchId,
            'match_name': 'CSK vs MI',
            'tournament_id': null,
            'team1_id': teamAId,
            'team2_id': teamBId,
            'format': 't20',
            'total_overs': 2,
            'balls_per_over': 6,
            'max_overs_per_bowler': 1,
            'allow_consecutive_overs': false,
            'venue_name': 'Chepauk Stadium',
            'match_date': '2026-08-30T10:30:00.000Z',
            'started_at': '2026-08-30T10:31:00.000Z',
            'ended_at': '2026-08-30T10:50:00.000Z',
            'status': 'completed',
            'created_by_profile_id': profileId,
            'toss_calling_team_id': teamBId,
            'toss_winner_team_id': teamAId,
            'toss_decision': 'BAT',
            'toss_call': 'HEADS',
            'coin_result': 'HEADS',
            'batting_first_team_id': teamAId,
            'team_a_captain_id': p1,
            'team_b_captain_id': p4,
            'team_a_wicketkeeper_id': p1,
            'team_b_wicketkeeper_id': p5,
            'winner_team_id': teamAId,
            'loser_team_id': teamBId,
            'result_type': 'winByRuns',
            'result_text': 'Chennai Kings won by 4 runs',
            'ended_manually': false,
            'created_at': '2026-08-30T10:00:00.000Z',
          }
        ],
        'innings': [
          {
            'id': cloudInningsId1,
            'match_id': matchId,
            'innings_number': 1,
            'batting_team_id': teamAId,
            'bowling_team_id': teamBId,
            'total_runs': 15,
            'total_wickets': 1,
            'total_overs': 1.1,
            'status': 'completed',
            'created_at': '2026-08-30T10:31:00.000Z',
          },
          {
            'id': cloudInningsId2,
            'match_id': matchId,
            'innings_number': 2,
            'batting_team_id': teamBId,
            'bowling_team_id': teamAId,
            'total_runs': 7,
            'total_wickets': 1,
            'total_overs': 1.1,
            'status': 'completed',
            'created_at': '2026-08-30T10:40:00.000Z',
          }
        ],
        'match_players': [
          {'match_id': matchId, 'player_id': p1, 'team_id': teamAId, 'is_playing_xi': true, 'is_captain': true, 'is_wicket_keeper': true},
          {'match_id': matchId, 'player_id': p2, 'team_id': teamAId, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': false},
          {'match_id': matchId, 'player_id': p3, 'team_id': teamAId, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': false},
          {'match_id': matchId, 'player_id': p4, 'team_id': teamBId, 'is_playing_xi': true, 'is_captain': true, 'is_wicket_keeper': false},
          {'match_id': matchId, 'player_id': p5, 'team_id': teamBId, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': true},
          {'match_id': matchId, 'player_id': p6, 'team_id': teamBId, 'is_playing_xi': true, 'is_captain': false, 'is_wicket_keeper': false},
        ],
        'deliveries': List.generate(
          14,
          (index) => {
            'id': 'del_uuid_$index',
            'match_id': matchId,
            'innings_id': index < 7 ? cloudInningsId1 : cloudInningsId2,
            'over_number': 0,
            'ball_number': (index % 7) + 1,
            'event_sequence': index + 1,
            'sequence_in_over': (index % 7) + 1,
            'striker_id': index < 7 ? p1 : p4,
            'non_striker_id': index < 7 ? p2 : p5,
            'bowler_id': index < 7 ? p6 : p3,
            'runs_batter': index == 0 ? 4 : (index == 1 ? 6 : 1),
            'extras_type': 'none',
            'extras_runs': 0,
            'wide_runs': 0,
            'no_ball_runs': 0,
            'bye_runs': 0,
            'leg_bye_runs': 0,
            'penalty_runs': 0,
            'is_legal': true,
            'is_boundary_four': index == 0,
            'is_boundary_six': index == 1,
            'wicket_type': index == 6 ? 'bowled' : (index == 13 ? 'caught' : null),
            'dismissed_player_id': index == 6 ? p1 : (index == 13 ? p4 : null),
            'fielder_id': index == 13 ? p2 : null,
            'scorer_device_id': 'cloud_device',
            'created_at': '2026-08-30T10:32:00.000Z',
          },
        ),
      };
    });

    tearDown(() async {
      await db.close();
    });

    test('TEST 1: Empty device restore successfully writes all 38 cloud entities into SQLite', () async {
      final mockClient = MockSupabaseClient(mockCloudTables);
      final restoreService = CloudRestoreService(db, client: mockClient);

      // Verify local database starts completely empty
      expect(await db.getAllPlayers(), isEmpty);
      expect(await db.getAllTeams(), isEmpty);
      expect(await db.getAllMatches(), isEmpty);

      // Execute Restore
      final result = await restoreService.restoreUserData(profileId);

      expect(result.isSuccess, isTrue);
      expect(result.playersRestored, equals(6));
      expect(result.teamsRestored, equals(2));
      expect(result.teamMembersRestored, equals(6));
      expect(result.matchesRestored, equals(1));
      expect(result.inningsRestored, equals(2));
      expect(result.matchPlayersRestored, equals(6));
      expect(result.deliveriesRestored, equals(14));

      // Verify Local SQLite Content
      final localPlayers = await db.getAllPlayers();
      expect(localPlayers.length, equals(6));
      expect(localPlayers.firstWhere((p) => p.id == p1).name, equals('Dhoni'));
      expect(localPlayers.firstWhere((p) => p.id == p1).role, equals('wicketKeeperBatter'));
      expect(localPlayers.firstWhere((p) => p.id == p1).phone, equals('+919876543210'));

      final localTeams = await db.getAllTeams();
      expect(localTeams.length, equals(2));
      expect(localTeams.firstWhere((t) => t.id == teamAId).name, equals('Chennai Kings'));
      expect(localTeams.firstWhere((t) => t.id == teamAId).shortName, equals('CSK'));
      expect(localTeams.firstWhere((t) => t.id == teamAId).defaultCaptainId, equals(p1));

      final teamAMembers = await db.getTeamMembers(teamAId);
      expect(teamAMembers.length, equals(3));

      final localMatches = await db.getAllMatches();
      expect(localMatches.length, equals(1));
      final m = localMatches.first;
      expect(m.id, equals(matchId));
      expect(m.matchName, equals('CSK vs MI'));
      expect(m.tossWinnerTeamId, equals(teamAId));
      expect(m.tossDecision, equals('BAT'));
      expect(m.winnerTeamId, equals(teamAId));
      expect(m.resultText, equals('Chennai Kings won by 4 runs'));
      expect(m.venueName, equals('Chepauk Stadium'));

      final matchSquad = await db.getMatchSquadMembers(matchId);
      expect(matchSquad.length, equals(6));

      final localDeliveries = await (db.select(db.deliveriesTable)..where((d) => d.matchId.equals(matchId))).get();
      expect(localDeliveries.length, equals(14));

      // TEST 3: Verify compound local innings ID mapping for deliveries
      final localInn1Id = '${matchId}_inn_1';
      final localInn2Id = '${matchId}_inn_2';
      final inn1Deliveries = localDeliveries.where((d) => d.inningsId == localInn1Id).toList();
      final inn2Deliveries = localDeliveries.where((d) => d.inningsId == localInn2Id).toList();

      expect(inn1Deliveries.length, equals(7));
      expect(inn2Deliveries.length, equals(7));

      // Verify that NO deliveries contain raw cloud UUID in their inningsId column
      expect(localDeliveries.any((d) => d.inningsId == cloudInningsId1), isFalse);
      expect(localDeliveries.any((d) => d.inningsId == cloudInningsId2), isFalse);
    });

    test('TEST 2: Repeated restore is idempotent and does not duplicate records', () async {
      final mockClient = MockSupabaseClient(mockCloudTables);
      final restoreService = CloudRestoreService(db, client: mockClient);

      // Run 1
      final res1 = await restoreService.restoreUserData(profileId);
      expect(res1.isSuccess, isTrue);

      // Run 2
      final res2 = await restoreService.restoreUserData(profileId);
      expect(res2.isSuccess, isTrue);

      // Counts must remain exact
      expect((await db.getAllPlayers()).length, equals(6));
      expect((await db.getAllTeams()).length, equals(2));
      expect((await db.getAllMatches()).length, equals(1));
      expect((await db.getMatchSquadMembers(matchId)).length, equals(6));
      expect((await db.select(db.deliveriesTable).get()).length, equals(14));
    });
    test('refresh adds a new cloud team to a populated device', () async {
      final service = CloudRestoreService(
        db,
        client: MockSupabaseClient(mockCloudTables),
      );
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final teams = mockCloudTables['teams']!;
      teams.add({...teams.first, 'id': 'new-cloud-team', 'name': 'Away XI'});

      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final restored = (await db.getAllTeams())
          .singleWhere((team) => team.id == 'new-cloud-team');
      expect(restored.name, 'Away XI');
      expect(restored.syncStatus, 'synced');
      expect(await db.getAllMatches(), hasLength(1));
    });

    test('locally deleted draft is skipped even when cloud restore still returns it', () async {
      const deletedDraftId = 'deleted-draft';
      final matches = mockCloudTables['matches']!;
      matches.add({
        ...matches.first,
        'id': deletedDraftId,
        'match_name': 'Draft to remove',
        'status': 'draft',
      });
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      expect(await db.getMatchById(deletedDraftId), isNotNull);

      await db.deleteDraftMatch(deletedDraftId, syncDeletion: true);
      final deletion = (await db.getPendingSyncItems()).single;
      expect(deletion.entityType, 'match');
      expect(deletion.operation, 'delete');
      expect(deletion.matchId, deletedDraftId);

      final pendingRestore = await service.restoreUserData(profileId);
      expect(pendingRestore.isSuccess, isTrue);
      expect(pendingRestore.matchesRestored, 1);
      expect(await db.getMatchById(deletedDraftId), isNull);

      await db.updateSyncItemStatus(deletion.id, 'synced');
      final staleRestore = await service.restoreUserData(profileId);
      expect(staleRestore.isSuccess, isTrue);
      expect(await db.getMatchById(deletedDraftId), isNull);
      expect(await db.getMatchById(matchId), isNotNull);
    });

    test('participant restores a completed scorecard without importing other teams or private players', () async {
      const verifiedPhone = '+15550000003';
      final directory = {
        'teams': [
          for (final team in mockCloudTables['teams']!)
            {'id': team['id'], 'name': team['name'], 'short_name': team['short_name']},
        ],
        'players': [
          for (final player in mockCloudTables['players']!)
            {
              'id': player['id'],
              'display_name': player['display_name'],
              if (player['id'] == p1) 'phone_normalized': verifiedPhone,
            },
        ],
      };
      final expectedTeamA = mockCloudTables['teams']!.first['name'];
      final expectedPlayer = mockCloudTables['players']!.firstWhere((p) => p['id'] == p1)['display_name'];
      mockCloudTables['matches']!.single['created_by_profile_id'] = 'scorer-account';
      for (final team in mockCloudTables['teams']!) {
        team['owner_profile_id'] = 'scorer-account';
      }
      mockCloudTables['players']!.clear();

      final client = MockSupabaseClient(
        mockCloudTables,
        participantDirectory: directory,
      );
      final result = await CloudRestoreService(db, client: client).restoreUserData(profileId);

      expect(result.isSuccess, isTrue);
      expect(result.matchesRestored, 1);
      expect(client.requestedParticipantMatchIds, [matchId]);
      expect(await db.getAllTeams(), isEmpty);
      final localPlayer = (await db.getAllPlayers()).single;
      expect(localPlayer.id, p1);
      expect(localPlayer.phone, verifiedPhone);
      final scorecard = await MatchRepository(db).getMatchState(matchId);
      expect(scorecard!.teamA.name, expectedTeamA);
      expect(scorecard.teamA.players.firstWhere((player) => player.id == p1).name, expectedPlayer);
      expect((await db.getRecentMatches()).single.id, matchId);
      expect(await db.hasActiveMatch(), isFalse);
    });

    test('account change during restore rolls back the SQLite snapshot', () async {
      final service = CloudRestoreService(
        db,
        client: MockSupabaseClient(mockCloudTables),
      );
      var accountChecks = 0;
      final result = await service.restoreUserData(
        profileId,
        isCurrentAccount: () => ++accountChecks == 1,
      );

      expect(result.isSuccess, isFalse);
      expect(accountChecks, 2);
      expect(await db.getAllTeams(), isEmpty);
      expect(await db.getAllMatches(), isEmpty);
      expect(await db.select(db.deliveriesTable).get(), isEmpty);
    });

    test('restore removes an undone event and retains its replacement position', () async {
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final remote = mockCloudTables['deliveries']!;
      final undone = remote.last;
      undone['deleted_at'] = '2026-08-30T11:00:00Z';
      remote.add({
        ...undone,
        'id': 'replacement',
        'deleted_at': null,
        'wicket_type': null,
        'dismissed_player_id': null,
        'runs_batter': 0,
        'extras_type': 'wide',
        'extras_runs': 2,
        'wide_runs': 2,
        'is_legal': false,
      });

      mockCloudTables['innings']!.last.addAll({
        'total_runs': 8, 'total_wickets': 0, 'total_overs': 1.0,
      });
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final local = await db.getMatchDeliveries(matchId);
      expect(local.any((event) => event.eventId == undone['id']), isFalse);
      expect(local.last.eventId, 'replacement');
      expect(local.last.sequenceInOver, undone['sequence_in_over']);
      final state = (await MatchRepository(db).getMatchState(matchId))!;
      expect(state.events.last.eventId, 'replacement');
      expect(state.events.last.additionalWideRuns, 1);
      expect(state.activeInnings.totalRuns, 8);
      expect(state.activeInnings.legalBallsBowled, 6);
      expect(state.activeInnings.totalWickets, 0);
    });
    test('empty cloud chase cannot replace a saved local match snapshot', () async {
      final service = CloudRestoreService(
        db,
        client: MockSupabaseClient(mockCloudTables),
      );
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final saved = await db.getMatchById(matchId);
      expect(saved?.stateJson, isNotNull);

      mockCloudTables['matches']!.single['status'] = 'live';
      mockCloudTables['deliveries']!.clear();
      for (final innings in mockCloudTables['innings']!) {
        innings.addAll({
          'status': 'in_progress',
          'total_runs': 0,
          'total_wickets': 0,
          'total_balls': 0,
          'total_overs': 0.0,
        });
      }

      final result = await service.restoreUserData(profileId);
      expect(result.skippedMatches, contains(matchId));
      expect(await db.getMatchById(matchId), saved);

      await db.clearAllData();
      final freshRestore = await service.restoreUserData(profileId);
      expect(freshRestore.skippedMatches[matchId], contains('opening players'));
      expect(await db.getMatchById(matchId), isNull);
    });

    test('restores the selected openers before the first ball', () async {
      mockCloudTables['matches']!.single['status'] = 'live';
      mockCloudTables['deliveries']!.clear();
      final innings = mockCloudTables['innings']!;
      for (final row in innings) {
        row.addAll({
          'status': 'in_progress',
          'total_runs': 0,
          'total_wickets': 0,
          'total_balls': 0,
          'total_overs': 0.0,
        });
      }
      innings.first.addAll({
        'opening_striker_id': p1,
        'opening_non_striker_id': p2,
        'opening_bowler_id': p6,
      });
      final service = CloudRestoreService(
        db,
        client: MockSupabaseClient(mockCloudTables),
      );

      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final state = (await MatchRepository(db).getMatchState(matchId))!;
      expect(state.innings, hasLength(1));
      final delivery = CricketScoringEngine(state).recordDelivery(
        eventId: 'first-ball',
        scorerDeviceId: 'second-device',
        runsBatter: 0,
      );
      expect(delivery.strikerId, p1);
      expect(delivery.nonStrikerId, p2);
      expect(delivery.bowlerId, p6);
      expect(delivery.eventSequence, 1);
    });

    test('restores chase target and opening players before the chase starts', () async {
      mockCloudTables['matches']!.single['status'] = 'live';
      mockCloudTables['deliveries']!
          .removeWhere((row) => row['innings_id'] == cloudInningsId2);
      mockCloudTables['innings']!.last.addAll({
        'status': 'in_progress',
        'total_runs': 0,
        'total_wickets': 0,
        'total_balls': 0,
        'total_overs': 0.0,
        'opening_striker_id': p4,
        'opening_non_striker_id': p5,
        'opening_bowler_id': p1,
      });
      final service = CloudRestoreService(
        db,
        client: MockSupabaseClient(mockCloudTables),
      );

      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final state = (await MatchRepository(db).getMatchState(matchId))!;
      expect(state.innings.first.isCompleted, isTrue);
      expect(state.activeInnings.inningsNumber, 2);
      expect(state.activeInnings.targetRuns, 16);
      final delivery = CricketScoringEngine(state).recordDelivery(
        eventId: 'first-chase-ball',
        scorerDeviceId: 'second-device',
        runsBatter: 0,
      );
      expect(delivery.strikerId, p4);
      expect(delivery.nonStrikerId, p5);
      expect(delivery.bowlerId, p1);
      expect(delivery.eventSequence, state.events.length + 1);
    });

    test('continues the first innings despite an empty legacy second innings', () async {
      mockCloudTables['matches']!.single['status'] = 'live';
      final innings = mockCloudTables['innings']!;
      innings.first.addAll({
        'status': 'in_progress', 'total_runs': 2, 'total_wickets': 0, 'total_overs': 0.0,
      });
      innings.last.addAll({
        'status': 'in_progress', 'total_runs': 0, 'total_wickets': 0,
        'total_balls': 0, 'total_overs': 0.0,
      });
      final deliveries = mockCloudTables['deliveries']!;
      deliveries.removeRange(2, deliveries.length);
      deliveries.first.addAll({
        'ball_number': 1,
        'runs_batter': 0,
        'extras_type': 'wide',
        'extras_runs': 1,
        'wide_runs': 1,
        'is_legal': false,
      });
      deliveries.last.addAll({
        'ball_number': 1,
        'runs_batter': 0,
        'extras_type': 'noBall',
        'extras_runs': 1,
        'no_ball_runs': 1,
        'is_legal': false,
      });
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final state = (await MatchRepository(db).getMatchState(matchId))!;
      expect(state.innings, hasLength(1));
      expect(state.activeInnings.inningsNumber, 1);
      final engine = CricketScoringEngine(state);
      final continued = engine.recordDelivery(
        eventId: 'continued',
        scorerDeviceId: 'second-device',
        runsBatter: 1,
      );
      expect(continued.eventSequence, 3);
      expect(continued.sequenceInOver, 3);
      expect(continued.legalBallNumber, 1);
      expect(engine.state.activeInnings.totalRuns, 3);
    });
    test('multiple live matches do not roll back completed history', () async {
      final matches = mockCloudTables['matches']!;
      final innings = mockCloudTables['innings']!;
      final squads = mockCloudTables['match_players']!;
      for (final id in ['live-one', 'live-two']) {
        matches.add({...matches.first, 'id': id, 'status': 'live'});
        innings.add({
          ...innings.first,
          'id': '$id-innings',
          'match_id': id,
          'status': 'in_progress',
          'total_runs': 0,
          'total_wickets': 0,
          'total_overs': 0.0,
          'total_balls': 0,
          'opening_striker_id': p1,
          'opening_non_striker_id': p2,
          'opening_bowler_id': p6,
        });
        squads.addAll(squads.where((row) => row['match_id'] == matchId)
            .map((row) => {...row, 'match_id': id}).toList());
      }
      final service = CloudRestoreService(
        db,
        client: MockSupabaseClient(mockCloudTables),
      );

      final result = await service.restoreUserData(profileId);
      expect(result.isPartial, isTrue);
      expect(result.skippedMatches.keys, containsAll(['live-one', 'live-two']));
      expect(result.skippedMatches['live-one'], contains('Multiple active matches'));
      expect((await db.getAllMatches()).single.id, matchId);
      expect(await db.getAllTeams(), hasLength(2));
    });

    test('restores teams and an independent match when another ledger has a gap', () async {
      const healthyId = 'healthy-match';
      String healthyKey(Object? key) => 'healthy-$key';
      mockCloudTables['matches']!.add({
        ...mockCloudTables['matches']!.single, 'id': healthyId,
      });
      final innings = mockCloudTables['innings']!;
      innings.addAll(innings.toList().map((row) => {
        ...row, 'id': healthyKey(row['id']), 'match_id': healthyId,
      }));
      final players = mockCloudTables['match_players']!;
      players.addAll(players.toList().map((row) => {...row, 'match_id': healthyId}));
      final deliveries = mockCloudTables['deliveries']!;
      deliveries.addAll(deliveries.toList().map((row) => {
        ...row, 'id': healthyKey(row['id']), 'match_id': healthyId,
        'innings_id': healthyKey(row['innings_id']),
      }));
      final original = deliveries.removeAt(6);
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));

      final result = await service.restoreUserData(profileId);
      expect(result.isPartial, isTrue);
      expect(result.skippedMatches.keys, [matchId]);
      expect(result.teamsRestored, 2);
      expect(result.matchesRestored, 1);
      expect(await db.getMatchById(matchId), isNull);
      expect(await db.getMatchDeliveries(matchId), isEmpty);
      expect(await db.getMatchDeliveries(healthyId), hasLength(14));

      deliveries.add(original);
      final retry = await service.restoreUserData(profileId);
      expect(retry.isSuccess, isTrue);
      expect(await db.getMatchDeliveries(matchId), hasLength(14));
      expect(await db.getMatchDeliveries(healthyId), hasLength(14));
    });

    test('missing tail delivery cannot overwrite a restored local score', () async {
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final original = (await db.getMatchById(matchId))!.stateJson;
      mockCloudTables['deliveries']!.removeLast();
      final result = await service.restoreUserData(profileId);
      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, contains('match=$matchId'));
      expect(result.errorMessage, contains('innings='));
      expect((await db.getMatchById(matchId))!.stateJson, original);
      expect(await db.getMatchDeliveries(matchId), hasLength(14));
    });

    test('clean restore detects an incomplete tail from persisted innings totals', () async {
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));
      mockCloudTables['deliveries']!.removeLast();
      final result = await service.restoreUserData(profileId);
      expect(result.isSuccess, isFalse);
      expect(result.errorMessage, contains('Cloud ledger totals disagree'));
      expect(result.errorMessage, contains(cloudInningsId2));
      expect(await db.getMatchById(matchId), isNull);
    });
    test('historical zero balls and event 7 gap block restore until reconciled', () async {
      final service = CloudRestoreService(db, client: MockSupabaseClient(mockCloudTables));
      final remote = mockCloudTables['deliveries']!;
      final template = Map<String, dynamic>.from(remote.first);
      const runs = [4, 1, 2, 0, 4, 0, 0, 6, 0, 1, 0, 1, 4, 4, 1, 2, 0, 1];
      mockCloudTables['matches']!.single.addAll({
        'match_name': 'Team1 vs Teas2',
        'format': 'custom',
        'match_date': '2026-09-05T00:00:00Z',
        'result_text': 'Team1 won by 16 runs',
        'toss_winner_team_id': null,
        'toss_decision': null,
      });
      remote
        ..clear()
        ..addAll(List.generate(18, (index) {
          final sequence = index + 1;
          final first = sequence <= 13;
          final over = first && sequence >= 8 ? 1 : 0;
          final position = first ? (over == 0 ? sequence : sequence - 7) : sequence - 13;
          final wide = sequence == 6;
          return {
            ...template,
            'id': wide ? '1144c74c-6c3b-4acd-8b7d-530be0555fd6' : 'historical-$sequence',
            'innings_id': first ? cloudInningsId1 : cloudInningsId2,
            'over_number': over,
            'ball_number': sequence == 7 ? 6 : position,
            'event_sequence': sequence,
            'sequence_in_over': position,
            'striker_id': first ? p1 : p4,
            'non_striker_id': first ? p2 : p5,
            'bowler_id': first ? p6 : p3,
            'runs_batter': runs[index],
            'is_boundary_four': runs[index] == 4,
            'is_boundary_six': runs[index] == 6,
            'is_legal': !wide,
            'extras_type': wide ? 'wide' : 'none',
            'wide_runs': wide ? 1 : 0,
            'extras_runs': wide ? 1 : 0,
          };
        }));
      final innings = mockCloudTables['innings']!;
      innings.first.addAll({
        'total_runs': 24, 'total_wickets': 0, 'total_overs': 2.0, 'total_balls': 0,
      });
      innings.last.addAll({
        'total_runs': 8, 'total_wickets': 0, 'total_overs': 0.5, 'total_balls': 5,
      });
      final zeroBalls = await service.restoreUserData(profileId);
      expect(zeroBalls.errorMessage, contains('Cloud ledger totals disagree'));

      final original = remote.removeAt(6);
      final gap = await service.restoreUserData(profileId);
      expect(gap.errorMessage, contains('inconsistent delivery order'));
      expect(await db.getMatchDeliveries(matchId), isEmpty);

      remote.add(original);
      innings.first['total_balls'] = 12;
      expect((await service.restoreUserData(profileId)).isSuccess, isTrue);
      final ledger = await db.getMatchDeliveries(matchId);
      expect(ledger[6].eventId, original['id']);
      expect(ledger[6].eventSequence, 7);
      expect(ledger.where((ball) => ball.inningsId == '${matchId}_inn_1' && ball.isLegal),
        hasLength(12));
      final state = (await MatchRepository(db).getMatchState(matchId))!;
      expect(state.tossWinnerTeamId, isEmpty);
      expect(state.tossDecision, isEmpty);
      expect(state.innings.first.totalRuns, 24);
      expect(state.innings.first.legalBallsBowled, 12);
      expect(state.innings.last.totalRuns, 8);
      expect(state.result?.winnerTeamId, teamAId);
      expect(state.result?.resultString, 'Team1 won by 16 runs');
      expect(state.result?.winByRuns, 16);

      final engine = CricketScoringEngine(state);
      final firstId = state.innings.first.inningsId;
      final batter = engine.getBatterScorecards(state.teamA, inningsId: firstId)
          .singleWhere((player) => player.playerId == p1);
      expect(batter.runs, 23);
      expect(batter.ballsFaced, 12);
      final bowler = engine.getBowlerScorecards(state.teamB, inningsId: firstId)
          .singleWhere((player) => player.playerId == p6);
      expect(bowler.oversFormatted, '2.0');
      expect(bowler.legalBallsBowled, 12);
      expect(bowler.runsConceded, 24);
      expect(bowler.wides, 1);
      final career = await PlayerStatsCalculator.loadCareerStatsForUser(
        db: db, teamRepo: TeamRepository(db), explicitPlayerId: p1,
      );
      expect(career.batting.runs, 23);
      expect(career.batting.ballsFaced, 12);

    });
  });
}
