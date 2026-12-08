import 'dart:convert';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/auth/auth_notifier.dart';
import '../../core/config/env_config.dart';
import '../../core/privacy/player_identity_privacy.dart';
import '../../core/services/analytics_service.dart';
import '../../core/services/crashlytics_service.dart';
import '../../core/services/supabase_service.dart';
import '../../main.dart';
import '../local/database.dart';
import '../repositories/match_repository.dart';
import 'guest_backup_service.dart';
import 'sync_manager.dart';

final cloudRestoreServiceProvider = Provider<CloudRestoreService>((ref) {
  final db = ref.watch(databaseProvider);
  return CloudRestoreService(db);
});

final matchesAwaitingCloudReconciliationProvider =
    StateProvider<int>((ref) => 0);

/// Refreshes this signed-in account's cloud data into local Drift storage.
/// Shared match visibility is still enforced by the existing RLS policies.
Future<CloudRestoreResult?> refreshAuthenticatedCloudData(
  ProviderContainer container,
) async {
  final initialAuth = container.read(authNotifierProvider);
  final uid = initialAuth.isAuthenticated ? initialAuth.user?.id : null;
  if (uid == null || uid.isEmpty || !SupabaseService.isInitialized) return null;

  bool isCurrentAccount() {
    final current = container.read(authNotifierProvider);
    return current.isAuthenticated && current.user?.id == uid;
  }

  final profileId =
      await SupabaseService.resolveCurrentProfileId(forceRefresh: true);
  if (!isCurrentAccount() || profileId == null || profileId.isEmpty)
    return null;

  try {
    await container
        .read(syncManagerProvider)
        .triggerSync(reason: 'manual_account_refresh');
  } catch (error) {
    debugPrint(
      '[TurfScore:AccountRefresh] Outbound sync unavailable: ${error.runtimeType}',
    );
  }
  if (!isCurrentAccount()) return null;

  try {
    final reconciled = await SupabaseService.client
        ?.rpc('reconcile_my_historical_players_rpc');
    if (isCurrentAccount() &&
        reconciled is Map &&
        reconciled['historical_player_ids'] is List) {
      final historicalIds =
          List<String>.from(reconciled['historical_player_ids'] as List);
      final canonicalId = reconciled['canonical_player_id'] as String?;
      final authority = Uri.parse(EnvConfig.supabaseUrl).authority;
      await container.read(sharedPrefsProvider).setStringList(
        'historical_player_ids_${authority}_$uid',
        [if (canonicalId != null) canonicalId, ...historicalIds],
      );
    }
  } catch (error) {
    debugPrint(
      '[TurfScore:AccountRefresh] Identity reconciliation unavailable: ${error.runtimeType}',
    );
  }
  if (!isCurrentAccount()) return null;

  final result =
      await container.read(cloudRestoreServiceProvider).restoreUserData(
            profileId,
            isCurrentAccount: isCurrentAccount,
          );
  if (!isCurrentAccount()) return result;
  if (result.isSuccess || result.isPartial) {
    container.read(matchesAwaitingCloudReconciliationProvider.notifier).state =
        result.skippedMatches.length;
    container.invalidate(matchHistoryStreamProvider);
    container.invalidate(activeMatchStreamProvider);
  }
  return result;
}

class CloudRestoreResult {
  final bool isSuccess;
  final int profilesRestored;
  final int playersRestored;
  final int teamsRestored;
  final int teamMembersRestored;
  final int matchesRestored;
  final int inningsRestored;
  final int matchPlayersRestored;
  final int deliveriesRestored;
  final String? errorMessage;
  final Map<String, String> skippedMatches;

  bool get isPartial => skippedMatches.isNotEmpty;

  const CloudRestoreResult({
    required this.isSuccess,
    this.profilesRestored = 0,
    this.playersRestored = 0,
    this.teamsRestored = 0,
    this.teamMembersRestored = 0,
    this.matchesRestored = 0,
    this.inningsRestored = 0,
    this.matchPlayersRestored = 0,
    this.deliveriesRestored = 0,
    this.errorMessage,
    this.skippedMatches = const {},
  });

  @override
  String toString() =>
      'CloudRestoreResult(success=$isSuccess, profiles=$profilesRestored, players=$playersRestored, teams=$teamsRestored, teamMembers=$teamMembersRestored, matches=$matchesRestored, innings=$inningsRestored, matchPlayers=$matchPlayersRestored, deliveries=$deliveriesRestored, error=$errorMessage)';
}

class CloudRestoreService {
  final AppDatabase _db;
  final SupabaseClient? _supabaseClient;

  CloudRestoreService(this._db, {SupabaseClient? client})
      : _supabaseClient = client;

  SupabaseClient? get _client => _supabaseClient ?? SupabaseService.client;

  /// Restores all cloud data owned by/associated with the authenticated user into local SQLite.
  Future<CloudRestoreResult> restoreUserData(
    String profileId, {
    void Function(String message)? onProgress,
    bool Function()? isCurrentAccount,
  }) async {
    final client = _client;
    if (client == null ||
        (_supabaseClient == null && !SupabaseService.isInitialized)) {
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][ABORT] Supabase client not initialized');
      return const CloudRestoreResult(
        isSuccess: false,
        errorMessage: 'Supabase client is offline or not initialized',
      );
    }

    debugPrint('[TurfScore][CLOUD_RESTORE][START]');
    debugPrint('[TurfScore][CLOUD_RESTORE][PROFILE] profileId=$profileId');
    onProgress?.call('Connecting to cloud backup...');

    try {
      // 1. Fetch Players
      onProgress?.call('Restoring players...');
      final playersResponse = await client
          .from('players')
          .select()
          .or('created_by_profile_id.eq.$profileId,claimed_by_profile_id.eq.$profileId')
          .filter('deleted_at', 'is', null);
      final cloudPlayers =
          List<Map<String, dynamic>>.from(playersResponse as List);
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][FETCH] table=players count=${cloudPlayers.length}');

      // 2. Fetch Teams
      onProgress?.call('Restoring teams...');
      final teamsResponse = await client
          .from('teams')
          .select()
          .eq('owner_profile_id', profileId)
          .filter('deleted_at', 'is', null);
      final cloudTeams = List<Map<String, dynamic>>.from(teamsResponse as List);
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][FETCH] table=teams count=${cloudTeams.length}');

      final teamIds = cloudTeams.map((t) => t['id'] as String).toList();

      // 3. Fetch Team Memberships
      List<Map<String, dynamic>> cloudTeamPlayers = [];
      if (teamIds.isNotEmpty) {
        final tpResponse = await client
            .from('team_players')
            .select()
            .inFilter('team_id', teamIds);
        cloudTeamPlayers = List<Map<String, dynamic>>.from(tpResponse as List);
      }
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][FETCH] table=team_players count=${cloudTeamPlayers.length}');

      // RLS exposes owned matches plus authenticated participants' live and
      // completed scorecards. Shared live rows are cached read-only below.
      onProgress?.call('Restoring matches...');
      final matchesResponse = await client
          .from('matches')
          .select()
          .or('created_by_profile_id.eq.$profileId,status.in.(completed,live,inProgress,inningsBreak,inningsReview,matchReview,awaitingNextBatter,awaitingNextBowler,paused,secondInnings,secondInningsSetup,resultPending)')
          .filter('deleted_at', 'is', null);
      final cloudMatches =
          List<Map<String, dynamic>>.from(matchesResponse as List);
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][FETCH] table=matches count=${cloudMatches.length}');

      final matchIds = cloudMatches.map((m) => m['id'] as String).toList();
      final sharedMatchIds = cloudMatches
          .where((match) => match['created_by_profile_id'] != profileId)
          .map((match) => match['id'] as String)
          .toList();
      final scorecardTeams = {for (final team in cloudTeams) team['id']: team};
      final scorecardPlayers = {
        for (final player in cloudPlayers) player['id']: player
      };
      if (sharedMatchIds.isNotEmpty) {
        final directory = await client.rpc(
          'get_participant_scorecard_directory_rpc',
          params: {'p_match_ids': sharedMatchIds},
        ) as Map;
        for (final team
            in List<Map<String, dynamic>>.from(directory['teams'] as List)) {
          scorecardTeams.putIfAbsent(team['id'], () => team);
        }
        for (final player
            in List<Map<String, dynamic>>.from(directory['players'] as List)) {
          if (scorecardPlayers.containsKey(player['id'])) continue;
          scorecardPlayers[player['id']] = player;
          // Only the signed-in user's own historical aliases belong in their
          // local player directory. Other names stay inside the scorecard.
          if (player['phone_normalized'] != null) cloudPlayers.add(player);
        }
      }

      final scorecardPlayerRows = scorecardPlayers.values.toList();
      final scorecardTeamRows = scorecardTeams.values.toList();

      // 5. Fetch Innings
      List<Map<String, dynamic>> cloudInnings = [];
      if (matchIds.isNotEmpty) {
        final innResponse = await client
            .from('innings')
            .select()
            .inFilter('match_id', matchIds)
            .filter('deleted_at', 'is', null);
        cloudInnings = List<Map<String, dynamic>>.from(innResponse as List);
      }
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][FETCH] table=innings count=${cloudInnings.length}');

      // 6. Fetch Match Players
      List<Map<String, dynamic>> cloudMatchPlayers = [];
      if (matchIds.isNotEmpty) {
        final mpResponse = await client
            .from('match_players')
            .select()
            .inFilter('match_id', matchIds);
        cloudMatchPlayers = List<Map<String, dynamic>>.from(mpResponse as List);
      }
      debugPrint(
          '[TurfScore][CLOUD_RESTORE][FETCH] table=match_players count=${cloudMatchPlayers.length}');

      // 7. Fetch Deliveries
      final cloudDeliveries = <Map<String, dynamic>>[];
      final deletedDeliveries = <Map<String, dynamic>>[];
      if (matchIds.isNotEmpty) {
        onProgress?.call('Restoring ball-by-ball scorecards...');
        const pageSize = 100;
        for (var offset = 0;; offset += pageSize) {
          final page = await client
              .from('deliveries')
              .select()
              .inFilter('match_id', matchIds)
              .order('id', ascending: true)
              .range(offset, offset + pageSize - 1);
          cloudDeliveries.addAll(page);
          if (page.length < pageSize) break;
        }
        deletedDeliveries
            .addAll(cloudDeliveries.where((d) => d['deleted_at'] != null));
        cloudDeliveries.removeWhere((d) => d['deleted_at'] != null);
        cloudDeliveries.sort((a, b) => (a['event_sequence'] as int? ?? 0)
            .compareTo(b['event_sequence'] as int? ?? 0));
      }

      final skippedMatches = <String, String>{};
      final snapshots = <String, String?>{};
      final inningsIdMap = <String, String>{};
      for (final innings in cloudInnings) {
        inningsIdMap[innings['id'] as String] =
            '${innings['match_id']}_inn_${innings['innings_number'] as int? ?? 1}';
      }

      for (final match in cloudMatches) {
        final id = match['id'] as String;
        final deliveries =
            cloudDeliveries.where((d) => d['match_id'] == id).toList();
        final innings = cloudInnings
            .where((inn) => inn['match_id'] == id)
            .toList()
          ..sort((a, b) => (a['innings_number'] as int? ?? 1)
              .compareTo(b['innings_number'] as int? ?? 1));
        try {
          final lastInOver = <(String, int), int>{};
          for (final (index, delivery) in deliveries.indexed) {
            final inningsId = delivery['innings_id'] as String;
            final over = (inningsId, delivery['over_number'] as int);
            final expectedInOver = (lastInOver[over] ?? 0) + 1;
            if (delivery['event_sequence'] is! int ||
                delivery['event_sequence'] != index + 1 ||
                delivery['sequence_in_over'] is! int ||
                delivery['sequence_in_over'] != expectedInOver) {
              throw StateError(
                'Cloud restore found a gap, duplicate, or inconsistent delivery order '
                'for match=$id innings=$inningsId. Reconcile the cloud delivery ledger first.',
              );
            }
            lastInOver[over] = expectedInOver;
          }
          snapshots[id] = _buildReconstructedStateJson(
            match: match,
            innings: innings,
            cloudPlayers: scorecardPlayerRows,
            cloudTeams: scorecardTeamRows,
            matchPlayers: cloudMatchPlayers.where((p) => p['match_id'] == id),
            cloudDeliveries: deliveries,
          );
        } on StateError catch (error) {
          skippedMatches[id] = error.toString();
        }
      }

      onProgress?.call('Saving restored data locally...');
      final locallyDeletedDrafts = <String>{};
      await _db.transaction(() async {
        if (isCurrentAccount?.call() == false) {
          throw StateError('Account changed during cloud restore.');
        }
        final deletedDraftIds = await _db.deletedDraftIds(matchIds);
        locallyDeletedDrafts.addAll(
          cloudMatches
              .where((row) =>
                  AppDatabase.draftStatuses
                      .contains(row['status'] ?? 'draft') &&
                  deletedDraftIds.contains(row['id']))
              .map((row) => row['id'] as String),
        );
        cloudMatches
            .removeWhere((row) => locallyDeletedDrafts.contains(row['id']));
        skippedMatches
            .removeWhere((id, _) => locallyDeletedDrafts.contains(id));

        final pending = await (_db.select(_db.syncQueueTable)
              ..where((q) =>
                  q.matchId.isIn(matchIds) &
                  q.status.equals('synced').not() &
                  (q.entityType.equals('match') & q.operation.equals('delete'))
                      .not()))
            .get();
        for (final item in pending) {
          skippedMatches.putIfAbsent(
              item.matchId,
              () =>
                  'Sync pending changes before restoring match=${item.matchId}.');
        }

        final knownCloudEvents = {
          ...deletedDeliveries.map((d) => (d['match_id'], d['id'])),
          ...cloudDeliveries.map((d) => (d['match_id'], d['id'])),
        };
        final localDeliveries = await (_db.select(_db.deliveriesTable)
              ..where((d) => d.matchId.isIn(matchIds)))
            .get();
        final matchesWithMissingLocalEvents = <String>{};
        for (final event in localDeliveries) {
          if (locallyDeletedDrafts.contains(event.matchId)) continue;
          if (!knownCloudEvents.contains((event.matchId, event.eventId)) &&
              matchesWithMissingLocalEvents.add(event.matchId)) {
            // Identify the local evidence that needs to be preserved.
            skippedMatches[event.matchId] =
                'Cloud ledger is missing local delivery '
                '${event.eventId} for match=${event.matchId} '
                'innings=${event.inningsId}. Restore preserved local scoring data.';
          }
        }
        final localActive = await _db.getActiveMatch();
        final restorable = cloudMatches
            .where(
              (match) => !skippedMatches.containsKey(match['id']),
            )
            .toList();
        bool isActive(Map<String, dynamic> match) =>
            AppDatabase.isActiveMatchStatus(
                match['status'] as String? ?? 'draft');
        final activeCandidates = restorable
            .where((match) =>
                isActive(match) && match['created_by_profile_id'] == profileId)
            .toList();
        final replacesLocalActive = localActive != null &&
            restorable.any(
                (match) => match['id'] == localActive.id && !isActive(match));
        final retainedActiveId = replacesLocalActive ? null : localActive?.id;
        for (final match in activeCandidates) {
          final id = match['id'] as String;
          if (retainedActiveId != null
              ? id != retainedActiveId
              : activeCandidates.length > 1) {
            skippedMatches[id] =
                'Multiple active matches prevent restoring match=$id. '
                'Other account data can still be restored.';
          }
        }

        for (final row in deletedDeliveries) {
          final matchId = row['match_id'] as String;
          if (skippedMatches.containsKey(matchId) ||
              locallyDeletedDrafts.contains(matchId)) continue;
          await (_db.delete(_db.deliveriesTable)
                ..where((d) =>
                    d.matchId.equals(matchId) &
                    d.eventId.equals(row['id'] as String)))
              .go();
        }

        // Step 1: Upsert Players
        for (final p in cloudPlayers) {
          final pId = p['id'] as String;
          await _db.into(_db.playersTable).insert(
                PlayersTableCompanion(
                  id: Value(pId),
                  name: Value(p['display_name'] as String? ?? 'Player'),
                  phone: Value(p['phone_normalized'] as String?),
                  role: Value(p['role'] as String? ?? 'allRounder'),
                  battingStyle:
                      Value(p['batting_style'] as String? ?? 'rightHanded'),
                  bowlingStyle:
                      Value(p['bowling_style'] as String? ?? 'notSet'),
                  identityPrivacy: Value(
                    p['identity_privacy'] as String? ??
                        PlayerIdentityPrivacy.standard,
                  ),
                  jerseyNumber: Value(p['jersey_number'] as String?),
                  isCaptain: Value(p['is_captain'] as bool? ?? false),
                  isWicketKeeper:
                      Value(p['is_wicket_keeper'] as bool? ?? false),
                  createdAt: Value(_parseEpochMs(p['created_at'])),
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }
        debugPrint(
            '[TurfScore][CLOUD_RESTORE][LOCAL_UPSERT] table=players count=${cloudPlayers.length}');

        // Step 2: Upsert Teams
        for (final t in cloudTeams) {
          final tId = t['id'] as String;
          await _db.into(_db.teamsTable).insert(
                TeamsTableCompanion(
                  id: Value(tId),
                  name: Value(t['name'] as String),
                  shortName: Value(t['short_name'] as String? ?? ''),
                  city: Value(t['city'] as String?),
                  color: Value(t['color'] as String?),
                  logoUrl: Value(t['logo_url'] as String?),
                  defaultCaptainId: Value(t['default_captain_id'] as String?),
                  createdAt: Value(_parseEpochMs(t['created_at'])),
                  syncStatus: const Value('synced'),
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }
        debugPrint(
            '[TurfScore][CLOUD_RESTORE][LOCAL_UPSERT] table=teams count=${cloudTeams.length}');

        // Step 3: Upsert Team Players
        for (final tm in cloudTeamPlayers) {
          await _db.into(_db.teamMembersTable).insert(
                TeamMembersTableCompanion(
                  teamId: Value(tm['team_id'] as String),
                  playerId: Value(tm['player_id'] as String),
                  joinedAt: Value(_parseEpochMs(tm['created_at'])),
                  isActive: Value(tm['is_active'] as bool? ?? true),
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }
        debugPrint(
            '[TurfScore][CLOUD_RESTORE][LOCAL_UPSERT] table=team_players count=${cloudTeamPlayers.length}');

        // Step 4: Upsert Deliveries
        for (final d in cloudDeliveries) {
          if (skippedMatches.containsKey(d['match_id']) ||
              locallyDeletedDrafts.contains(d['match_id'])) continue;
          final cloudInnId = d['innings_id'] as String;
          final localInnId = inningsIdMap[cloudInnId] ?? cloudInnId;
          final matchId = d['match_id'] as String;

          await _db.into(_db.deliveriesTable).insertOnConflictUpdate(
                DeliveriesTableCompanion(
                  eventId: Value(d['id'] as String),
                  matchId: Value(matchId),
                  inningsId: Value(localInnId),
                  overNumber: Value(d['over_number'] as int? ?? 0),
                  legalBallNumber: Value(d['ball_number'] as int? ?? 0),
                  eventSequence: Value(d['event_sequence'] as int? ?? 0),
                  // Validation above makes a missing/invalid sequence a restore
                  // failure. Never invent 0 (or a legal-ball number) here.
                  sequenceInOver: Value(d['sequence_in_over'] as int),
                  scorerDeviceId: Value(
                      d['scorer_device_id'] as String? ?? 'cloud_restore'),
                  strikerId: Value(d['striker_id'] as String),
                  nonStrikerId: Value(d['non_striker_id'] as String),
                  bowlerId: Value(d['bowler_id'] as String),
                  runsBatter: Value(d['runs_batter'] as int? ?? 0),
                  extrasType: Value(d['extras_type'] as String? ?? 'none'),
                  extrasRuns: Value(d['extras_runs'] as int? ?? 0),
                  wideRuns: Value(d['wide_runs'] as int? ?? 0),
                  additionalWideRuns:
                      Value(((d['wide_runs'] as int? ?? 0) - 1).clamp(0, 999)),
                  noBallRuns: Value(d['no_ball_runs'] as int? ?? 0),
                  byeRuns: Value(d['bye_runs'] as int? ?? 0),
                  legByeRuns: Value(d['leg_bye_runs'] as int? ?? 0),
                  penaltyRuns: Value(d['penalty_runs'] as int? ?? 0),
                  isLegal: Value(d['is_legal'] as bool? ?? true),
                  isBoundaryFour:
                      Value(d['is_boundary_four'] as bool? ?? false),
                  isBoundarySix: Value(d['is_boundary_six'] as bool? ?? false),
                  wicketType: Value(d['wicket_type'] as String?),
                  dismissedPlayerId: Value(d['dismissed_player_id'] as String?),
                  fielderId: Value(d['fielder_id'] as String?),
                  previousEventHash: Value(
                      d['previous_event_hash'] as String? ?? 'cloud_restored'),
                  clientTimestamp: Value(_parseEpochMs(d['created_at'])),
                ),
              );
        }

        // Step 5: Upsert Match Squad Members
        for (final sm in cloudMatchPlayers) {
          final matchId = sm['match_id'] as String;
          if (skippedMatches.containsKey(matchId) ||
              locallyDeletedDrafts.contains(matchId)) continue;
          final playerId = sm['player_id'] as String;
          await _db.into(_db.matchSquadMembersTable).insertOnConflictUpdate(
                MatchSquadMembersTableCompanion(
                  id: Value('${matchId}_$playerId'),
                  matchId: Value(matchId),
                  teamId: Value(sm['team_id'] as String),
                  playerId: Value(playerId),
                  playerNameSnapshot: const Value(''),
                  addedAfterMatchStart: const Value(false),
                  joinedAt: Value(DateTime.now().millisecondsSinceEpoch),
                  isEligibleBowler: const Value(true),
                  isAvailable: const Value(true),
                  addedToPermanentTeam: const Value(false),
                  isActive: Value(sm['is_playing_xi'] as bool? ?? true),
                ),
              );
        }

        // Release the single active slot before applying its replacement.
        final orderedMatches = [
          ...cloudMatches.where((match) => !isActive(match)),
          ...cloudMatches.where(isActive),
        ];
        for (final m in orderedMatches) {
          final mId = m['id'] as String;
          if (skippedMatches.containsKey(mId)) continue;
          final isSharedLiveMatch =
              m['created_by_profile_id'] != profileId && isActive(m);
          final team1Id = m['team1_id'] as String;
          final team2Id = m['team2_id'] as String;

          final squadA = cloudMatchPlayers
              .where((sm) => sm['match_id'] == mId && sm['team_id'] == team1Id)
              .map((sm) => sm['player_id'] as String)
              .toList();
          final squadB = cloudMatchPlayers
              .where((sm) => sm['match_id'] == mId && sm['team_id'] == team2Id)
              .map((sm) => sm['player_id'] as String)
              .toList();

          await _db.into(_db.matchesTable).insertOnConflictUpdate(
                MatchesTableCompanion(
                  id: Value(mId),
                  matchName: Value(m['match_name'] as String),
                  tournamentId: Value(m['tournament_id'] as String?),
                  teamAId: Value(team1Id),
                  teamBId: Value(team2Id),
                  format: Value(m['format'] as String? ?? 'custom'),
                  totalOvers: Value(m['total_overs'] as int? ?? 0),
                  ballsPerOver: Value(m['balls_per_over'] as int? ?? 6),
                  maxOversPerBowler: Value(m['max_overs_per_bowler'] as int?),
                  allowConsecutiveOvers:
                      Value(m['allow_consecutive_overs'] as bool? ?? false),
                  venueName: Value(m['venue_name'] as String?),
                  scheduledAt:
                      Value(_parseEpochMs(m['match_date'] ?? m['created_at'])),
                  startedAt: Value(_parseEpochMsNullable(m['started_at'])),
                  endedAt: Value(_parseEpochMsNullable(m['ended_at'])),
                  status: Value(m['status'] as String? ?? 'draft'),
                  tossWinnerTeamId: Value(m['toss_winner_team_id'] as String?),
                  tossDecision: Value(m['toss_decision'] as String?),
                  tossCallingTeamId:
                      Value(m['toss_calling_team_id'] as String?),
                  tossCall: Value(m['toss_call'] as String?),
                  coinResult: Value(m['coin_result'] as String?),
                  teamACaptainId: Value(m['team_a_captain_id'] as String?),
                  teamBCaptainId: Value(m['team_b_captain_id'] as String?),
                  teamAWicketkeeperId:
                      Value(m['team_a_wicketkeeper_id'] as String?),
                  teamBWicketkeeperId:
                      Value(m['team_b_wicketkeeper_id'] as String?),
                  winnerTeamId: Value(m['winner_team_id'] as String?),
                  loserTeamId: Value(m['loser_team_id'] as String?),
                  resultType: Value(m['result_type'] as String?),
                  resultText: Value(m['result_text'] as String?),
                  endedManually: Value(m['ended_manually'] as bool? ?? false),
                  endReasonCode: Value(m['end_reason_code'] as String?),
                  endReasonText: Value(m['end_reason_text'] as String?),
                  endNote: Value(m['end_note'] as String?),
                  teamASquadJson:
                      Value(squadA.isNotEmpty ? jsonEncode(squadA) : null),
                  teamBSquadJson:
                      Value(squadB.isNotEmpty ? jsonEncode(squadB) : null),
                  stateJson: Value(snapshots[mId]),
                  currentScorerDeviceId: Value(isSharedLiveMatch
                      ? AppDatabase.participantReadOnlyScorerDeviceId
                      : m['current_scorer_device_id'] as String? ??
                          'cloud_restore'),
                  createdAt: Value(_parseEpochMs(m['created_at'])),
                  updatedAt: Value(_parseEpochMsNullable(m['updated_at']) ??
                      _parseEpochMs(m['created_at'])),
                ),
              );
        }
        if (isCurrentAccount?.call() == false) {
          throw StateError('Account changed during cloud restore.');
        }
      });

      for (final entry in skippedMatches.entries) {
        debugPrint(
            '[TurfScore][CLOUD_RESTORE][SKIPPED] match=${entry.key} ${entry.value}');
      }
      final complete = skippedMatches.isEmpty;
      onProgress?.call(complete
          ? 'Your TurfScore data is ready.'
          : 'Some matches need reconciliation.');
      int restoredRows(List<Map<String, dynamic>> rows) => rows
          .where((row) =>
              !skippedMatches.containsKey(row['match_id']) &&
              !locallyDeletedDrafts.contains(row['match_id']))
          .length;
      debugPrint('[TurfScore][CLOUD_RESTORE][RESULT] '
          'matchesRestored=${cloudMatches.length - skippedMatches.length} '
          'matchesSkipped=${skippedMatches.length} '
          'deliveriesRestored=${restoredRows(cloudDeliveries)}');
      AnalyticsService.logCloudRestoreCompleted(
        result: complete ? 'success' : 'partial',
        matchesRestored: cloudMatches.length - skippedMatches.length,
      );
      return CloudRestoreResult(
        isSuccess: complete,
        profilesRestored: 1,
        playersRestored: cloudPlayers.length,
        teamsRestored: cloudTeams.length,
        teamMembersRestored: cloudTeamPlayers.length,
        matchesRestored: cloudMatches.length - skippedMatches.length,
        inningsRestored: restoredRows(cloudInnings),
        matchPlayersRestored: restoredRows(cloudMatchPlayers),
        deliveriesRestored: restoredRows(cloudDeliveries),
        skippedMatches: Map.unmodifiable(skippedMatches),
        errorMessage: complete ? null : skippedMatches.values.first,
      );
    } catch (e, stack) {
      debugPrint('[TurfScore][CLOUD_RESTORE][ERROR] $e\n$stack');
      CrashlyticsService.recordCloudBackupError(e, stack,
          stage: 'cloud_restore');
      return CloudRestoreResult(
        isSuccess: false,
        errorMessage: e.toString(),
      );
    }
  }

  static int _parseEpochMs(dynamic raw) {
    if (raw == null) return DateTime.now().millisecondsSinceEpoch;
    if (raw is int) return raw;
    final parsed = DateTime.tryParse(raw.toString());
    return parsed?.millisecondsSinceEpoch ??
        DateTime.now().millisecondsSinceEpoch;
  }

  static int? _parseEpochMsNullable(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    final parsed = DateTime.tryParse(raw.toString());
    return parsed?.millisecondsSinceEpoch;
  }

  static String? _buildReconstructedStateJson({
    required Map<String, dynamic> match,
    required List<Map<String, dynamic>> innings,
    required List<Map<String, dynamic>> cloudPlayers,
    required List<Map<String, dynamic>> cloudTeams,
    required Iterable<Map<String, dynamic>> matchPlayers,
    required List<Map<String, dynamic>> cloudDeliveries,
  }) {
    try {
      final mId = match['id'] as String;
      final teamAId = match['team1_id'] as String;
      final teamBId = match['team2_id'] as String;

      final teamAData = cloudTeams.firstWhere((t) => t['id'] == teamAId,
          orElse: () => {'id': teamAId, 'name': 'Team 1', 'short_name': 'T1'});
      final teamBData = cloudTeams.firstWhere((t) => t['id'] == teamBId,
          orElse: () => {'id': teamBId, 'name': 'Team 2', 'short_name': 'T2'});

      List<Map<String, dynamic>> roster(String teamId) => [
            for (final member
                in matchPlayers.where((p) => p['team_id'] == teamId))
              {
                'id': member['player_id'],
                'name': cloudPlayers.firstWhere(
                        (p) => p['id'] == member['player_id'],
                        orElse: () => const {})['display_name'] ??
                    '',
              },
          ];

      final events = <DeliveryEvent>[];
      final inningsStates = <Map<String, dynamic>>[];
      final ballsPerOver = match['balls_per_over'] as int? ?? 6;
      for (final inn in innings) {
        final innNum = inn['innings_number'] as int? ?? 1;
        final localInningsId = '${mId}_inn_$innNum';
        final inningsEvents = cloudDeliveries
            .where((d) =>
                d['innings_id'] == inn['id'] ||
                d['innings_id'] == localInningsId)
            .map((d) => DeliveryEvent.fromJson({
                  'eventId': d['id'],
                  'matchId': mId,
                  'inningsId': localInningsId,
                  'overNumber': d['over_number'],
                  'legalBallNumber': d['ball_number'],
                  'eventSequence': d['event_sequence'],
                  'sequenceInOver': d['sequence_in_over'],
                  'scorerDeviceId': d['scorer_device_id'] ?? 'cloud_restore',
                  'strikerId': d['striker_id'],
                  'nonStrikerId': d['non_striker_id'],
                  'bowlerId': d['bowler_id'],
                  'runsBatter': d['runs_batter'],
                  'extrasType': d['extras_type'],
                  'extrasRuns': d['extras_runs'],
                  'wideRuns': d['wide_runs'],
                  'noBallRuns': d['no_ball_runs'],
                  'byeRuns': d['bye_runs'],
                  'legByeRuns': d['leg_bye_runs'],
                  'penaltyRuns': d['penalty_runs'],
                  'isLegal': d['is_legal'],
                  'isBoundaryFour': d['is_boundary_four'],
                  'isBoundarySix': d['is_boundary_six'],
                  'previousEventHash':
                      d['previous_event_hash'] ?? 'cloud_restored',
                  'clientTimestamp': _parseEpochMs(d['created_at']),
                  if (d['wicket_type'] != null)
                    'wicket': {
                      'type': d['wicket_type'],
                      'dismissedPlayerId': d['dismissed_player_id'],
                      'fielderId': d['fielder_id'],
                    },
                }))
            .toList();
        events.addAll(inningsEvents);

        final legalBalls = inningsEvents.where((d) => d.isLegal).length;
        final totalRuns =
            inningsEvents.fold<int>(0, (sum, d) => sum + d.totalRuns);
        final totalWickets = inningsEvents
            .where((d) =>
                d.wicket != null &&
                WicketHandler.countsAsTeamWicket(d.wicket!.type))
            .length;
        final storedBalls = inn['total_balls'];
        final storedOvers = inn['total_overs'] as num?;
        final ledgerOvers =
            legalBalls ~/ ballsPerOver + (legalBalls % ballsPerOver) / 10;
        if (inn['total_runs'] != totalRuns ||
            inn['total_wickets'] != totalWickets ||
            (storedBalls != null && storedBalls != legalBalls) ||
            (storedOvers == null ||
                (storedOvers - ledgerOvers).abs() > 0.0001)) {
          throw StateError('Cloud ledger totals disagree for match=$mId '
              'innings=${inn['id']}. Stored runs/wickets/balls/overs '
              '${inn['total_runs']}/${inn['total_wickets']}/$storedBalls/$storedOvers, '
              'ledger $totalRuns/$totalWickets/$legalBalls/$ledgerOvers. '
              'Restore preserved local scoring data.');
        }
        final last = inningsEvents.lastOrNull;
        final overEnded = last != null &&
            legalBalls > 0 &&
            last.isLegal &&
            legalBalls % ballsPerOver == 0;
        final completed = inn['status'] == 'completed';
        final positions = last == null
            ? null
            : StrikeRotationRule.calculatePositions(
                currentStrikerId: last.strikerId,
                currentNonStrikerId: last.nonStrikerId,
                event: last,
                isEndOfOver: overEnded,
              );

        final battingTeamId =
            inn['batting_team_id'] ?? (innNum == 1 ? teamAId : teamBId);
        final bowlingTeamId =
            inn['bowling_team_id'] ?? (innNum == 1 ? teamBId : teamAId);
        final openingStriker = inn['opening_striker_id'] as String?;
        final openingNonStriker = inn['opening_non_striker_id'] as String?;
        final openingBowler = inn['opening_bowler_id'] as String?;
        bool isPlaying(String? playerId, Object teamId) =>
            playerId != null &&
            matchPlayers.any((member) =>
                member['player_id'] == playerId &&
                member['team_id'] == teamId &&
                member['is_playing_xi'] != false &&
                member['deleted_at'] == null);
        final hasOpeningSetup = last == null &&
            openingStriker != openingNonStriker &&
            isPlaying(openingStriker, battingTeamId) &&
            isPlaying(openingNonStriker, battingTeamId) &&
            isPlaying(openingBowler, bowlingTeamId);

        inningsStates.add({
          'inningsId': localInningsId,
          'battingTeamId': battingTeamId,
          'bowlingTeamId': bowlingTeamId,
          'inningsNumber': innNum,
          'totalRuns': totalRuns,
          'totalWickets': totalWickets,
          'legalBallsBowled': legalBalls,
          'strikerId':
              positions?.strikerId ?? (hasOpeningSetup ? openingStriker : ''),
          'nonStrikerId': positions?.nonStrikerId ??
              (hasOpeningSetup ? openingNonStriker : ''),
          'currentBowlerId': overEnded
              ? null
              : last?.bowlerId ?? (hasOpeningSetup ? openingBowler : null),
          if (hasOpeningSetup)
            'battingOrder': [openingStriker, openingNonStriker],
          'previousOverBowlerId': overEnded ? last?.bowlerId : null,
          'activeOverId': hasOpeningSetup
              ? '${localInningsId}_over_0'
              : last == null || overEnded
                  ? null
                  : '${localInningsId}_over_${last.overNumber}',
          'nextOverNumber': legalBalls ~/ ballsPerOver,
          'isCompleted': completed,
          'targetRuns': innNum == 2 && inningsStates.isNotEmpty
              ? (inningsStates.first['totalRuns'] as int) + 1
              : null,
          'flowState': completed
              ? 'inningsCompleted'
              : last?.wicket != null
                  ? 'awaitingNextBatter'
                  : overEnded
                      ? 'awaitingNextBowler'
                      : 'scoring',
        });
      }
      if (events.length != cloudDeliveries.length) {
        throw StateError('A delivery does not map to its restored innings.');
      }
      events.sort((a, b) => a.eventSequence.compareTo(b.eventSequence));

      // Legacy backup pre-created a zero-score second innings even while
      // the first was still being scored. Only omit an unplayed placeholder.
      if (match['status'] == 'live' &&
          inningsStates.length == 2 &&
          innings[0]['innings_number'] == 1 &&
          innings[1]['innings_number'] == 2 &&
          inningsStates.first['isCompleted'] == false &&
          inningsStates.last['isCompleted'] == false &&
          inningsStates.last['strikerId'] == '' &&
          !events.any(
              (event) => event.inningsId == inningsStates.last['inningsId'])) {
        inningsStates.removeLast();
      }

      if (match['status'] == 'live' &&
          (inningsStates.isEmpty || inningsStates.last['strikerId'] == '')) {
        throw StateError(
          'Cloud data for live match=$mId has no saved opening players for '
          'the active innings. Restore preserved any local scoring state.',
        );
      }

      final resultText = match['result_text'] as String? ?? 'Match completed';
      final recordedMargin =
          RegExp(r'\bwon by (\d+) (runs?|wickets?)\b', caseSensitive: false)
              .firstMatch(resultText);
      final margin = int.tryParse(recordedMargin?.group(1) ?? '') ?? 0;
      final marginUnit = recordedMargin?.group(2)?.toLowerCase();
      final stateMap = {
        'matchId': mId,
        'config': {
          'format': match['format'] ?? 'custom',
          'totalOvers': match['total_overs'] ?? 0,
          'ballsPerOver': match['balls_per_over'] ?? 6,
          'maxOversPerBowler': match['max_overs_per_bowler'],
          'allowConsecutiveOvers': match['allow_consecutive_overs'] ?? false,
        },
        'teamA': {
          'id': teamAId,
          'name': teamAData['name'],
          'shortName': teamAData['short_name'],
          'players': roster(teamAId),
          'captainId': match['team_a_captain_id'],
          'wicketKeeperId': match['team_a_wicketkeeper_id'],
        },
        'teamB': {
          'id': teamBId,
          'name': teamBData['name'],
          'shortName': teamBData['short_name'],
          'players': roster(teamBId),
          'captainId': match['team_b_captain_id'],
          'wicketKeeperId': match['team_b_wicketkeeper_id'],
        },
        'tossWinnerTeamId': match['toss_winner_team_id'] as String? ?? '',
        'tossDecision': match['toss_decision'] as String? ?? '',
        'tossCallingTeamId': match['toss_calling_team_id'],
        'tossCall': match['toss_call'],
        'coinResult': match['coin_result'],
        'status': match['status'] ?? 'draft',
        'currentInningsIndex':
            inningsStates.isNotEmpty ? inningsStates.length - 1 : 0,
        'innings': inningsStates,
        'events': events.map((event) => event.toJson()).toList(),
        'result': match['winner_team_id'] != null &&
                const {
                  'matchReview',
                  'completed',
                  'abandoned',
                  'noResult',
                  'cancelled'
                }.contains(match['status'])
            ? {
                'winnerTeamId': match['winner_team_id'],
                'resultString': resultText,
                'winByRuns': marginUnit?.startsWith('run') == true ? margin : 0,
                'winByWickets':
                    marginUnit?.startsWith('wicket') == true ? margin : 0,
                'isTie': false,
              }
            : null,
        'loserTeamId': match['loser_team_id'],
        'resultType': match['result_type'],
        'endedManually': match['ended_manually'] ?? false,
        'endReasonCode': match['end_reason_code'],
        'endReasonText': match['end_reason_text'],
        'endNote': match['end_note'],
        if (match['ended_manually'] == true)
          'manualResultText': match['result_text'],
        'endedAt': _parseEpochMsNullable(match['ended_at']),
      };

      return jsonEncode(stateMap);
    } catch (e) {
      debugPrint(
          '[TurfScore:CloudRestore] Warning reconstructing stateJson: $e');
      rethrow;
    }
  }
}
