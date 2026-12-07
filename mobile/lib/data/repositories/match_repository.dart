import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import '../local/database.dart';
import '../sync/sync_manager.dart';
import '../sync/guest_backup_service.dart';
import '../../main.dart';
import '../../core/services/supabase_service.dart';
import '../../core/services/analytics_service.dart';
import '../../core/validation/match_setup_validation.dart';
import '../../core/privacy/player_identity_privacy.dart';

enum LatePlayerAddMode { currentMatchOnly, teamAndCurrentMatch }

final matchRepositoryProvider = Provider<MatchRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final syncManager = ref.watch(syncManagerProvider);
  return MatchRepository(db, syncManager: syncManager);
});

final activeMatchStreamProvider = StreamProvider<MatchesTableData?>((ref) {
  final repo = ref.watch(matchRepositoryProvider);
  return repo.watchActiveMatch();
});

final matchHistoryStreamProvider =
    StreamProvider.autoDispose<List<MatchesTableData>>(
  (ref) => ref.watch(matchRepositoryProvider).watchAllMatches(),
);

final draftMatchesStreamProvider =
    StreamProvider<List<MatchesTableData>>((ref) {
  final repo = ref.watch(matchRepositoryProvider);
  return repo.watchDraftMatches();
});

final recentMatchesStreamProvider =
    StreamProvider<List<MatchesTableData>>((ref) {
  final repo = ref.watch(matchRepositoryProvider);
  return repo.watchRecentMatches();
});

final matchAwardsProvider =
    FutureProvider.family<List<MatchAward>, String>((ref, matchId) {
  return ref.read(matchRepositoryProvider).loadMatchAwards(matchId);
});

class MatchRepository {
  final AppDatabase _db;
  final SyncManager? _syncManager;

  MatchRepository(this._db, {SyncManager? syncManager})
      : _syncManager = syncManager;

  Stream<List<MatchesTableData>> watchAllMatches() => _db.watchAllMatches();

  Stream<MatchesTableData?> watchActiveMatch() => _db.watchActiveMatch();

  Stream<List<MatchesTableData>> watchDraftMatches() => _db.watchDraftMatches();

  Stream<List<MatchesTableData>> watchRecentMatches() =>
      _db.watchRecentMatches();

  Future<void> saveMatch({
    required String id,
    String? matchName,
    required String teamAId,
    required String teamBId,
    required String format,
    int? totalOvers,
    int? ballsPerOver,
    int? maxOversPerBowler,
    bool? allowConsecutiveOvers,
    bool? maxOversWasManuallyEdited,
    String? venueName,
    required int scheduledAt,
    int? startedAt,
    String? matchTimeZone,
    String? tossWinnerTeamId,
    String? tossDecision,
    String? tossCallingTeamId,
    String? tossCall,
    String? coinResult,
    String? teamASquadJson,
    String? teamBSquadJson,
    String? teamACaptainId,
    String? teamBCaptainId,
    String? teamAWicketkeeperId,
    String? teamBWicketkeeperId,
    String? setupDraftJson,
    String status = 'draft',
    required String currentScorerDeviceId,
  }) async {
    if (status == 'live') {
      final teamAPlayers = await _db.getTeamPlayers(teamAId);
      final teamBPlayers = await _db.getTeamPlayers(teamBId);
      final selectedA = teamASquadJson == null
          ? teamAPlayers.map((player) => player.id).toSet()
          : (jsonDecode(teamASquadJson) as List<dynamic>)
              .map((id) => id as String)
              .toSet();
      final selectedB = teamBSquadJson == null
          ? teamBPlayers.map((player) => player.id).toSet()
          : (jsonDecode(teamBSquadJson) as List<dynamic>)
              .map((id) => id as String)
              .toSet();
      final validA = teamAPlayers
          .where((player) => selectedA.contains(player.id))
          .toList();
      final validB = teamBPlayers
          .where((player) => selectedB.contains(player.id))
          .toList();
      if (validA.length < 2 || validB.length < 2) {
        throw const MatchSetupValidationException(
          'Both selected teams need at least two playing members.',
        );
      }
      if (teamACaptainId == null ||
          teamBCaptainId == null ||
          !selectedA.contains(teamACaptainId) ||
          !selectedB.contains(teamBCaptainId)) {
        throw const MatchSetupValidationException(
          'Select exactly one captain for each team before starting the match.',
        );
      }
    }
    final existing = await _db.getMatchById(id);
    final selectedIds = <String>{
      if (teamASquadJson != null)
        ...(jsonDecode(teamASquadJson) as List<dynamic>)
            .map((e) => e.toString()),
      if (teamBSquadJson != null)
        ...(jsonDecode(teamBSquadJson) as List<dynamic>)
            .map((e) => e.toString()),
    };
    final selectedPlayers = (await _db.getAllPlayers())
        .where((player) => selectedIds.contains(player.id))
        .toList();
    final privacyLocalOnly = existing?.privacyLocalOnly == true ||
        selectedPlayers.any((player) =>
            !PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy));
    final now = DateTime.now().millisecondsSinceEpoch;
    final createdAtValue = existing?.createdAt ?? now;
    final startedAtValue = startedAt ??
        (status == 'live' ? (existing?.startedAt ?? now) : existing?.startedAt);

    await _db.createMatch(MatchesTableCompanion(
      id: Value(id),
      matchName: Value(matchName),
      teamAId: Value(teamAId),
      teamBId: Value(teamBId),
      format: Value(format),
      totalOvers: Value(totalOvers),
      ballsPerOver: Value(ballsPerOver),
      maxOversPerBowler: Value(maxOversPerBowler),
      allowConsecutiveOvers: Value(allowConsecutiveOvers),
      maxOversWasManuallyEdited: Value(maxOversWasManuallyEdited),
      venueName: Value(venueName),
      scheduledAt: Value(scheduledAt),
      startedAt: Value(startedAtValue),
      matchTimeZone: Value(matchTimeZone ?? DateTime.now().timeZoneName),
      tossWinnerTeamId: Value(tossWinnerTeamId),
      tossDecision: Value(tossDecision),
      tossCallingTeamId: Value(tossCallingTeamId),
      tossCall: Value(tossCall),
      coinResult: Value(coinResult),
      teamASquadJson: Value(teamASquadJson),
      teamBSquadJson: Value(teamBSquadJson),
      teamACaptainId: Value(teamACaptainId),
      teamBCaptainId: Value(teamBCaptainId),
      teamAWicketkeeperId: Value(teamAWicketkeeperId),
      teamBWicketkeeperId: Value(teamBWicketkeeperId),
      setupDraftJson: Value(setupDraftJson),
      status: Value(status),
      privacyLocalOnly: Value(privacyLocalOnly),
      currentScorerDeviceId: Value(currentScorerDeviceId),
      createdAt: Value(createdAtValue),
      updatedAt: Value(now),
    ));

    // Save starting squad members and their names as match-local snapshots.
    // The team roster can later change or be unavailable during an offline
    // restore, so the scorecard should retain the names used for this match.
    final playerNamesById = <String, String>{};
    void addMatchLocalNames(List<String> playerIds, String teamLabel) {
      var privateIndex = 0;
      for (final playerId in playerIds) {
        final player =
            selectedPlayers.where((p) => p.id == playerId).firstOrNull;
        if (player == null) continue;
        playerNamesById[playerId] =
            PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy)
                ? player.name
                : PlayerIdentityPrivacy.matchLabel(teamLabel, ++privateIndex);
      }
    }

    if (teamASquadJson != null) {
      try {
        final listA = (jsonDecode(teamASquadJson) as List<dynamic>)
            .map((e) => e.toString())
            .toList();
        addMatchLocalNames(listA, 'Team A');
        for (final pId in listA) {
          await _db.into(_db.matchSquadMembersTable).insertOnConflictUpdate(
                MatchSquadMembersTableCompanion(
                  id: Value('${id}_$pId'),
                  matchId: Value(id),
                  teamId: Value(teamAId),
                  playerId: Value(pId),
                  playerNameSnapshot: Value(playerNamesById[pId] ?? ''),
                  addedAfterMatchStart: const Value(false),
                  joinedAt: Value(now),
                  isEligibleBowler: const Value(true),
                  isAvailable: const Value(true),
                  addedToPermanentTeam: const Value(false),
                  isActive: const Value(true),
                ),
              );
        }
      } catch (e) {
        debugPrint(
            '[TurfScore:MatchRepository] Error persisting starting Team A squad: $e');
      }
    }
    if (teamBSquadJson != null) {
      try {
        final listB = (jsonDecode(teamBSquadJson) as List<dynamic>)
            .map((e) => e.toString())
            .toList();
        addMatchLocalNames(listB, 'Team B');
        for (final pId in listB) {
          await _db.into(_db.matchSquadMembersTable).insertOnConflictUpdate(
                MatchSquadMembersTableCompanion(
                  id: Value('${id}_$pId'),
                  matchId: Value(id),
                  teamId: Value(teamBId),
                  playerId: Value(pId),
                  playerNameSnapshot: Value(playerNamesById[pId] ?? ''),
                  addedAfterMatchStart: const Value(false),
                  joinedAt: Value(now),
                  isEligibleBowler: const Value(true),
                  isAvailable: const Value(true),
                  addedToPermanentTeam: const Value(false),
                  isActive: const Value(true),
                ),
              );
        }
      } catch (e) {
        debugPrint(
            '[TurfScore:MatchRepository] Error persisting starting Team B squad: $e');
      }
    }

    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    debugPrint('''[TurfScore][LOCAL]
entityType=match
entityId=$id
operation=create
profileId=${fbUser?.uid ?? 'guest'}''');

    if (existing == null) {
      if (status == 'draft') {
        AnalyticsService.logMatchSavedAsDraft(format: format);
      } else {
        AnalyticsService.logMatchSetupCompleted(
            format: format, totalOvers: totalOvers);
      }
    }
    if (status == 'live' && existing?.status != 'live') {
      AnalyticsService.logMatchStarted(matchId: id, totalOvers: totalOvers);
    }

    if (fbUser != null && _syncManager != null && !privacyLocalOnly) {
      final profileId = await SupabaseService.resolveCurrentProfileId();
      final matchPayloadJson = jsonEncode({
        'id': id,
        'match_name': matchName,
        'team1_id': teamAId,
        'team2_id': teamBId,
        'format': format,
        'total_overs': totalOvers,
        'balls_per_over': ballsPerOver,
        'max_overs_per_bowler': maxOversPerBowler,
        'allow_consecutive_overs': allowConsecutiveOvers,
        if (tossWinnerTeamId != null) 'toss_winner_team_id': tossWinnerTeamId,
        if (tossDecision != null) 'toss_decision': tossDecision,
        'venue_name': venueName,
        'status': status,
        'created_by_profile_id': profileId,
      });

      _syncManager!.enqueueOperation(
        entityType: 'match',
        entityId: id,
        operation: 'create',
        matchId: id,
        payloadJson: matchPayloadJson,
      );
    }
  }

  Future<MatchesTableData?> getActiveMatch() => _db.getActiveMatch();

  Future<bool> hasActiveMatch({String? excludingMatchId}) =>
      _db.hasActiveMatch(excludingMatchId: excludingMatchId);

  Future<List<MatchesTableData>> getDraftMatches() => _db.getDraftMatches();

  Future<void> deleteDraftMatch(String matchId) async {
    User? firebaseUser;
    try {
      firebaseUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    final syncDeletion = firebaseUser != null && _syncManager != null;
    await _db.deleteDraftMatch(matchId, syncDeletion: syncDeletion);
    if (syncDeletion) {
      unawaited(_syncManager!.triggerSync(reason: 'delete_match_draft'));
    }
  }

  Future<List<MatchesTableData>> getRecentMatches() => _db.getRecentMatches();

  Future<List<MatchesTableData>> getAllMatches() => _db.getAllMatches();

  Future<MatchesTableData?> getMatchRecord(String matchId) =>
      _db.getMatchById(matchId);

  Future<void> validateCanRecordDelivery(String matchId) async {
    final record = await _db.getMatchById(matchId);
    if (record == null || record.stateJson == null) {
      throw StateError('No active scoring state exists for this match.');
    }
    final state = MatchState.fromJson(
      jsonDecode(record.stateJson!) as Map<String, dynamic>,
    );
    CricketScoringEngine(state).validateCanRecordDelivery();
  }

  Future<int> updateMatchStatus(String matchId, String status) =>
      _db.updateMatchStatus(matchId, status);

  Future<void> persistState(MatchState state) async {
    if (state.status == MatchStatus.completed) {
      var completedState = state;
      if (!completedState.endedManually && completedState.awards.isEmpty) {
        final calculated =
            const MatchAwardsService().calculateAwards(completedState);
        completedState = completedState.copyWith(awards: calculated.awards);
      }
      await _db.saveCompletedSnapshotAndAwards(
        completedState.matchId,
        jsonEncode(completedState.toJson()),
        completedState.endedAt,
        completedState.awards.map(_awardCompanion).toList(),
        queueScoringCompletion: true,
      );
      final manager = _syncManager;
      if (manager != null)
        unawaited(manager.triggerSync(reason: 'match_completed'));
      AnalyticsService.logMatchCompleted(
        matchId: state.matchId,
        resultType: state.resultType,
      );
      return;
    }
    final snapshot = jsonEncode(state.toJson());
    final syncManager = _syncManager;
    User? user;
    if (syncManager != null) {
      try {
        user = FirebaseAuth.instance.currentUser;
      } catch (_) {}
    }
    if (syncManager == null ||
        user == null ||
        state.status != MatchStatus.live ||
        state.innings.isEmpty ||
        state.events.any((event) =>
            !event.isReversed &&
            event.inningsId == state.activeInnings.inningsId) ||
        (state.currentInningsIndex == 1 && !state.innings.first.isCompleted)) {
      await _db.updateMatchSnapshot(state.matchId, state.status.name, snapshot);
      return;
    }

    final innings = state.activeInnings;
    final matchId = state.matchId;
    final cloudInningsId = GuestBackupService.cloudInningsUuidFor(
      matchId,
      innings.inningsNumber,
    );
    final setupEventId = 'opening_players_$cloudInningsId';
    await _db.transaction(() async {
      await _db.updateMatchSnapshot(matchId, state.status.name, snapshot);
      final existing = await (_db.select(_db.syncQueueTable)
            ..where((row) => row.eventId.equals(setupEventId))
            ..limit(1))
          .getSingleOrNull();
      if (existing != null) return;

      final now = DateTime.now().millisecondsSinceEpoch;
      for (final team in [
        if (innings.inningsNumber == 1) ...[state.teamA, state.teamB],
      ]) {
        for (final player in team.players) {
          final memberId = '${matchId}_${player.id}';
          await _db
              .into(_db.syncQueueTable)
              .insert(SyncQueueTableCompanion.insert(
                entityType: const Value('match_player'),
                entityId: Value(memberId),
                eventId: Value(memberId),
                matchId: Value(matchId),
                priority: const Value(7),
                dependencyEntityType: const Value('match'),
                dependencyEntityId: Value(matchId),
                payloadJson: Value(jsonEncode({
                  'match_id': matchId,
                  'team_id': team.id,
                  'player_id': player.id,
                  'is_playing_xi': true,
                })),
                createdAt: Value(now),
                updatedAt: Value(now),
              ));
        }
      }
      await _db.into(_db.syncQueueTable).insert(SyncQueueTableCompanion.insert(
            entityType: const Value('innings_opening'),
            entityId: Value(cloudInningsId),
            eventId: Value(setupEventId),
            matchId: Value(matchId),
            priority: const Value(8),
            dependencyEntityType: const Value('match'),
            dependencyEntityId: Value(matchId),
            payloadJson: Value(jsonEncode({
              'match_id': matchId,
              'innings_id': cloudInningsId,
              'innings_number': innings.inningsNumber,
              if (innings.inningsNumber == 2)
                'previous_delivery_ids': state.events
                    .where((event) =>
                        !event.isReversed &&
                        event.inningsId == state.innings.first.inningsId)
                    .map((event) => event.eventId)
                    .toList(),
              'batting_team_id': innings.battingTeamId,
              'bowling_team_id': innings.bowlingTeamId,
              'opening_striker_id': innings.strikerId,
              'opening_non_striker_id': innings.nonStrikerId,
              'opening_bowler_id': innings.currentBowlerId,
            })),
            createdAt: Value(now),
            updatedAt: Value(now),
          ));
    });
    unawaited(syncManager.triggerSync(reason: 'innings_opening_saved'));
  }

  Future<void> persistManualEnd(MatchState state) async {
    if (!state.endedManually || state.endedAt == null) {
      throw ArgumentError('The match does not contain a manual end outcome.');
    }
    final eventId = 'manual_end_${state.matchId}_${state.endedAt}';
    final payload = {
      'type': 'MATCH_ENDED_MANUALLY',
      'eventId': eventId,
      'matchId': state.matchId,
      'outcome': state.manualEndOutcome?.name,
      'reason': state.endReasonCode?.name,
      'reasonText': state.endReasonText,
      'note': state.endNote,
      'score': state.activeInnings.totalRuns,
      'wickets': state.activeInnings.totalWickets,
      'innings': state.activeInnings.inningsNumber,
      'legalBalls': state.activeInnings.legalBallsBowled,
      'endedBy': state.endedBy,
      'endedAt': state.endedAt,
    };
    await _db.endMatchTransaction(
      matchId: state.matchId,
      terminalFields: MatchesTableCompanion(
        status: Value(state.status.name),
        endReasonCode: Value(state.endReasonCode?.name),
        endReasonText: Value(state.endReasonText),
        endNote: Value(state.endNote),
        endedManually: const Value(true),
        endedAt: Value(state.endedAt),
        endedBy: Value(state.endedBy),
        winnerTeamId: Value(state.result?.winnerTeamId),
        loserTeamId: Value(state.loserTeamId),
        resultType: Value(state.resultType),
        resultText: Value(state.manualResultText),
      ),
      stateJson: jsonEncode(state.toJson()),
      audit: ScoringAuditTableCompanion.insert(
        id: 'audit_$eventId',
        matchId: state.matchId,
        inningsId: state.activeInnings.inningsId,
        action: 'MATCH_ENDED_MANUALLY',
        payloadJson: jsonEncode(payload),
        createdAt: state.endedAt!,
      ),
      syncItem: SyncQueueTableCompanion.insert(
        entityType: const Value('match_end'),
        entityId: Value(eventId),
        eventId: Value(eventId),
        matchId: Value(state.matchId),
        priority: const Value(9),
        dependencyEntityType: const Value('match'),
        dependencyEntityId: Value(state.matchId),
        payloadJson: Value(
          jsonEncode(AppDatabase.manualMatchEndPayload(state.toJson())),
        ),
        createdAt: Value(state.endedAt!),
        updatedAt: Value(state.endedAt!),
      ),
    );
    final manager = _syncManager;
    if (manager != null) unawaited(manager.triggerSync(reason: 'match_ended'));
  }

  Future<void> persistManualReopen({
    required MatchState state,
    required String reason,
    required String reopenedBy,
  }) async {
    if (await hasActiveMatch(excludingMatchId: state.matchId)) {
      throw StateError('Another match is already active.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final eventId = 'manual_reopen_${state.matchId}_$now';
    final payload = {
      'type': 'MATCH_REOPENED',
      'eventId': eventId,
      'matchId': state.matchId,
      'reason': reason,
      'reopenedBy': reopenedBy,
      'reopenedAt': now,
    };
    await _db.endMatchTransaction(
      matchId: state.matchId,
      terminalFields: MatchesTableCompanion(
        status: Value(state.status.name),
        endReasonCode: const Value(null),
        endReasonText: const Value(null),
        endNote: const Value(null),
        endedManually: const Value(false),
        endedAt: const Value(null),
        endedBy: const Value(null),
        winnerTeamId: const Value(null),
        loserTeamId: const Value(null),
        resultType: const Value(null),
        resultText: const Value(null),
      ),
      stateJson: jsonEncode(state.toJson()),
      audit: ScoringAuditTableCompanion.insert(
        id: 'audit_$eventId',
        matchId: state.matchId,
        inningsId: state.activeInnings.inningsId,
        action: 'MATCH_REOPENED',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
      syncItem: SyncQueueTableCompanion.insert(
        eventId: Value(eventId),
        matchId: Value(state.matchId),
        payloadJson: Value(jsonEncode(payload)),
      ),
    );
  }

  MatchAwardsTableCompanion _awardCompanion(MatchAward award) =>
      MatchAwardsTableCompanion.insert(
        id: award.id,
        matchId: award.matchId,
        type: award.type.name,
        playerId: award.playerId,
        teamId: award.teamId,
        playerNameSnapshot: award.playerNameSnapshot,
        teamNameSnapshot: award.teamNameSnapshot,
        summary: award.summary,
        secondarySummary: Value(award.secondarySummary),
        rankingScore: award.rankingScore,
        createdAt: award.createdAt,
        isManualOverride: Value(award.isManualOverride),
        overrideReason: Value(award.overrideReason),
      );

  Future<List<MatchAward>> loadMatchAwards(String matchId) async {
    final rows = await _db.getMatchAwards(matchId);
    return rows
        .map((row) => MatchAward(
              id: row.id,
              matchId: row.matchId,
              type: MatchAwardType.values.firstWhere(
                (type) => type.name == row.type,
              ),
              playerId: row.playerId,
              teamId: row.teamId,
              playerNameSnapshot: row.playerNameSnapshot,
              teamNameSnapshot: row.teamNameSnapshot,
              summary: row.summary,
              secondarySummary: row.secondarySummary,
              rankingScore: row.rankingScore,
              createdAt: row.createdAt,
              isManualOverride: row.isManualOverride,
              overrideReason: row.overrideReason,
            ))
        .toList();
  }

  Future<MatchAwardsResult> recalculateMatchAwards(String matchId) async {
    final state = await getMatchState(matchId);
    if (state == null || state.status != MatchStatus.completed) {
      return const MatchAwardsResult();
    }
    final result = const MatchAwardsService().calculateAwards(state);
    final updated = state.copyWith(awards: result.awards);
    await _db.saveCompletedSnapshotAndAwards(
      matchId,
      jsonEncode(updated.toJson()),
      updated.endedAt,
      result.awards.map(_awardCompanion).toList(),
    );
    return result;
  }

  Future<void> persistDelivery(
    DeliveryEvent event,
    MatchState state,
  ) async {
    final privacyLocalOnly =
        (await _db.getMatchById(event.matchId))?.privacyLocalOnly == true;
    final payload = jsonEncode(_cloudDeliveryPayload(event, state));
    await _db.saveDeliveryTransaction(
      DeliveriesTableCompanion.insert(
        eventId: event.eventId,
        matchId: event.matchId,
        inningsId: event.inningsId,
        overNumber: event.overNumber,
        legalBallNumber: event.legalBallNumber,
        eventSequence: event.eventSequence,
        sequenceInOver: Value(event.sequenceInOver),
        scorerDeviceId: event.scorerDeviceId,
        strikerId: event.strikerId,
        nonStrikerId: event.nonStrikerId,
        bowlerId: event.bowlerId,
        runsBatter: Value(event.runsBatter),
        extrasType: Value(event.extrasType.name),
        extrasRuns: Value(event.extrasRuns),
        wideRuns: Value(event.wideRuns),
        additionalWideRuns: Value(event.additionalWideRuns),
        noBallRuns: Value(event.noBallRuns),
        byeRuns: Value(event.byeRuns),
        legByeRuns: Value(event.legByeRuns),
        penaltyRuns: Value(event.penaltyRuns),
        isLegal: Value(event.isLegal),
        isBoundaryFour: Value(event.isBoundaryFour),
        isBoundarySix: Value(event.isBoundarySix),
        wicketType: Value(event.wicket?.type.name),
        dismissedPlayerId: Value(event.wicket?.dismissedPlayerId),
        fielderId: Value(event.wicket?.fielderId),
        previousEventHash: event.previousEventHash,
        clientTimestamp: event.clientTimestamp,
      ),
      SyncQueueTableCompanion.insert(
        entityType: const Value('delivery'),
        entityId: Value(event.eventId),
        operation: const Value('create'),
        priority: const Value(8),
        dependencyEntityType: const Value('match'),
        dependencyEntityId: Value(event.matchId),
        eventId: Value(event.eventId),
        matchId: Value(event.matchId),
        payloadJson: Value(payload),
        status: Value(privacyLocalOnly ? 'blocked' : 'pending'),
        errorMessage: Value(privacyLocalOnly ? 'privacy_local_only' : null),
        createdAt: Value(DateTime.now().millisecondsSinceEpoch),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
      state.matchId,
      state.status.name,
      jsonEncode(state.toJson()),
    );
    await persistState(state);
    _syncManager?.triggerSync(reason: 'delivery_scored');
  }

  Future<void> undoDelivery(
    String eventId,
    MatchState state,
  ) async {
    final tombstonePayload = jsonEncode({
      'id': eventId,
      'match_id': state.matchId,
      'operation': 'delivery_tombstone',
    });
    await _db.undoDeliveryTransaction(
      eventId: eventId,
      matchId: state.matchId,
      tombstonePayloadJson: tombstonePayload,
      matchStatus: state.status.name,
      stateJson: jsonEncode(state.toJson()),
    );
    if (state.status == MatchStatus.completed) await persistState(state);
    _syncManager?.triggerSync(reason: 'delivery_undo');
  }

  Map<String, dynamic> _cloudDeliveryPayload(
    DeliveryEvent event,
    MatchState state,
  ) {
    final inningsNumber =
        GuestBackupService.parseInningsNumber(event.inningsId, event.matchId);
    final cloudInningsId = inningsNumber == null
        ? event.inningsId
        : GuestBackupService.cloudInningsUuidFor(event.matchId, inningsNumber);
    final innings = state.innings.firstWhere(
      (innings) => innings.inningsId == event.inningsId,
      orElse: () => state.activeInnings,
    );
    return {
      'id': event.eventId,
      'match_id': event.matchId,
      'innings_id': cloudInningsId,
      if (innings.inningsId == event.inningsId && inningsNumber != null)
        'innings_number': inningsNumber,
      if (innings.inningsId == event.inningsId)
        'batting_team_id': innings.battingTeamId,
      if (innings.inningsId == event.inningsId)
        'bowling_team_id': innings.bowlingTeamId,
      'over_number': event.overNumber,
      'ball_number': event.legalBallNumber,
      'event_sequence': event.eventSequence,
      'sequence_in_over': event.sequenceInOver,
      'striker_id': event.strikerId,
      'non_striker_id': event.nonStrikerId,
      'bowler_id': event.bowlerId,
      'runs_batter': event.runsBatter,
      'extras_type': event.extrasType.name,
      'extras_runs': event.extrasRuns,
      'wide_runs': event.wideRuns,
      'no_ball_runs': event.noBallRuns,
      'bye_runs': event.byeRuns,
      'leg_bye_runs': event.legByeRuns,
      'penalty_runs': event.penaltyRuns,
      'is_legal': event.isLegal,
      'is_boundary_four': event.isBoundaryFour,
      'is_boundary_six': event.isBoundarySix,
      'wicket_type': event.wicket?.type.name,
      'dismissed_player_id': event.wicket?.dismissedPlayerId,
      'fielder_id': event.wicket?.fielderId,
      'scorer_device_id': event.scorerDeviceId,
    };
  }

  Future<void> persistAudit({
    required MatchState state,
    required String action,
    required Map<String, dynamic> payload,
  }) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    await _db.saveScoringAudit(
      ScoringAuditTableCompanion.insert(
        id: 'audit_$now',
        matchId: state.matchId,
        inningsId: state.activeInnings.inningsId,
        action: action,
        payloadJson: jsonEncode(payload),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    await persistState(state);
  }

  Future<void> persistLatePlayer({
    required MatchState state,
    required String teamId,
    required Player player,
    required LatePlayerAddMode mode,
    required String addedBy,
    String? reason,
  }) async {
    final selectedPlayer = await _db.getPlayerById(player.id);
    final privatePlayer = selectedPlayer == null ||
        !PlayerIdentityPrivacy.isCloudEligible(selectedPlayer.identityPrivacy);
    if (privatePlayer) await _db.markMatchPrivacyLocalOnly(state.matchId);
    final privacyLocalOnly = privatePlayer ||
        (await _db.getMatchById(state.matchId))?.privacyLocalOnly == true;
    final active = state.activeInnings;
    final eventId = 'late_player_${state.matchId}_${player.id}';
    final payload = <String, dynamic>{
      'type': 'PLAYER_ADDED_DURING_MATCH',
      'matchId': state.matchId,
      'inningsId': active.inningsId,
      'teamId': teamId,
      'playerId': player.id,
      'playerName': player.name,
      'addedMode': mode.name,
      'addedBy': addedBy,
      'addedAt': player.joinedAt,
      'currentScore': active.totalRuns,
      'currentOver': active.legalBallsBowled ~/ state.config.ballsPerOver,
      'joinedDeliverySequence': player.joinedDeliverySequence,
      'reason': reason,
    };
    await _db.saveLateSquadMemberTransaction(
      MatchSquadMembersTableCompanion.insert(
        id: eventId,
        matchId: state.matchId,
        teamId: teamId,
        playerId: player.id,
        playerNameSnapshot: player.name,
        addedAfterMatchStart: const Value(true),
        joinedAt: player.joinedAt ?? DateTime.now().millisecondsSinceEpoch,
        joinedInningsId: Value(player.joinedInningsId),
        joinedOverNumber: Value(player.joinedOverNumber),
        joinedDeliverySequence: Value(player.joinedDeliverySequence),
        isEligibleBowler: Value(player.isEligibleBowler),
        isAvailable: Value(player.isAvailable),
        addedToPermanentTeam:
            Value(mode == LatePlayerAddMode.teamAndCurrentMatch),
      ),
      ScoringAuditTableCompanion.insert(
        id: 'audit_$eventId',
        matchId: state.matchId,
        inningsId: active.inningsId,
        action: 'PLAYER_ADDED_DURING_MATCH',
        payloadJson: jsonEncode(payload),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
      SyncQueueTableCompanion.insert(
        status: Value(privacyLocalOnly ? 'blocked' : 'pending'),
        errorMessage: Value(privacyLocalOnly ? 'privacy_local_only' : null),
        eventId: Value(eventId),
        matchId: Value(state.matchId),
        payloadJson: Value(jsonEncode(payload)),
      ),
    );
    await persistState(state);
  }

  Future<List<MatchSquadMembersTableData>> getLiveSquadChanges(
    String matchId,
  ) =>
      _db.getMatchSquadMembers(matchId);

  Future<void> persistSquadPlayerState({
    required MatchState state,
    required String teamId,
    required String playerId,
    required bool isActive,
    required bool isAvailable,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final eventId =
        'squad_state_${state.matchId}_${playerId}_${now.toString()}';
    final action = isActive
        ? (isAvailable ? 'PLAYER_MARKED_AVAILABLE' : 'PLAYER_UNAVAILABLE')
        : 'MATCH_SQUAD_PLAYER_REMOVED';
    final payload = {
      'type': action,
      'matchId': state.matchId,
      'teamId': teamId,
      'playerId': playerId,
      'isActive': isActive,
      'isAvailable': isAvailable,
      'changedAt': now,
    };
    await _db.saveSquadMemberStateTransaction(
      matchId: state.matchId,
      playerId: playerId,
      isActive: isActive,
      isAvailable: isAvailable,
      removedAt: isActive ? null : now,
      audit: ScoringAuditTableCompanion.insert(
        id: 'audit_$eventId',
        matchId: state.matchId,
        inningsId: state.activeInnings.inningsId,
        action: action,
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
      syncItem: SyncQueueTableCompanion.insert(
        eventId: Value(eventId),
        matchId: Value(state.matchId),
        payloadJson: Value(jsonEncode(payload)),
      ),
      matchStatus: state.status.name,
      stateJson: jsonEncode(state.toJson()),
    );
  }

  Future<MatchState?> getMatchState(String matchId) async {
    final m = await _db.getMatchById(matchId);
    if (m == null) return null;

    if (m.stateJson != null && m.stateJson!.isNotEmpty) {
      try {
        final restored = MatchState.fromJson(
          jsonDecode(m.stateJson!) as Map<String, dynamic>,
        );
        final stateWithNames = await _restoreMissingPlayerNames(
          restored,
          matchId,
        );
        return stateWithNames.copyWith(
          scheduledAt: restored.scheduledAt ?? m.scheduledAt,
          startedAt: restored.startedAt ?? m.startedAt,
          createdAt: restored.createdAt ?? m.createdAt,
          venueName: restored.venueName ?? m.venueName,
          matchTimeZone: restored.matchTimeZone ?? m.matchTimeZone,
          endedAt: restored.endedAt ?? m.endedAt,
        );
      } catch (_) {
        // Older/corrupt snapshots fall back to delivery reconstruction below.
      }
    }

    final teamAData = await _db.getTeamById(m.teamAId);
    final teamBData = await _db.getTeamById(m.teamBId);
    if (teamAData == null || teamBData == null) return null;

    final playersAData = await _db.getTeamPlayers(m.teamAId);
    final playersBData = await _db.getTeamPlayers(m.teamBId);

    final selectedA = m.teamASquadJson == null
        ? playersAData.map((player) => player.id).toSet()
        : (jsonDecode(m.teamASquadJson!) as List<dynamic>)
            .map((id) => id as String)
            .toSet();
    final selectedB = m.teamBSquadJson == null
        ? playersBData.map((player) => player.id).toSet()
        : (jsonDecode(m.teamBSquadJson!) as List<dynamic>)
            .map((id) => id as String)
            .toSet();
    final playersA = playersAData
        .where((player) => selectedA.contains(player.id))
        .map((p) => Player(id: p.id, name: p.name))
        .toList();
    final playersB = playersBData
        .where((player) => selectedB.contains(player.id))
        .map((p) => Player(id: p.id, name: p.name))
        .toList();

    final teamA = Team(
        id: teamAData.id,
        name: teamAData.name,
        shortName: teamAData.shortName,
        players: playersA);
    final teamB = Team(
        id: teamBData.id,
        name: teamBData.name,
        shortName: teamBData.shortName,
        players: playersB);

    final config = const MatchConfig(
        format: MatchFormat.t20,
        totalOvers: 20,
        ballsPerOver: 6,
        maxOversPerBowler: 4);
    final tossWinner = m.tossWinnerTeamId ?? teamA.id;
    final tossDecision = m.tossDecision ?? 'BAT';

    final deliveries = await _db.getMatchDeliveries(matchId);

    String p1 = playersA.isNotEmpty ? playersA[0].id : 'p1';
    String p2 = playersA.length > 1 ? playersA[1].id : 'p2';
    String b1 = playersB.isNotEmpty ? playersB[0].id : 'b1';

    if (deliveries.isNotEmpty) {
      p1 = deliveries.first.strikerId;
      p2 = deliveries.first.nonStrikerId;
      b1 = deliveries.first.bowlerId;
    }

    final engine = CricketScoringEngine.createMatch(
      matchId: m.id,
      config: config,
      teamA: teamA,
      teamB: teamB,
      tossWinnerTeamId: tossWinner,
      tossDecision: tossDecision,
      tossCallingTeamId: m.tossCallingTeamId,
      tossCall: m.tossCall,
      coinResult: m.coinResult,
      openingStrikerId: p1,
      openingNonStrikerId: p2,
      openingBowlerId: b1,
      teamRoleSnapshots: [
        if (m.teamACaptainId != null)
          MatchTeamRoleSnapshot(
            teamId: teamA.id,
            captainPlayerId: m.teamACaptainId!,
            wicketkeeperPlayerId: m.teamAWicketkeeperId,
          ),
        if (m.teamBCaptainId != null)
          MatchTeamRoleSnapshot(
            teamId: teamB.id,
            captainPlayerId: m.teamBCaptainId!,
            wicketkeeperPlayerId: m.teamBWicketkeeperId,
          ),
      ],
      scheduledAt: m.scheduledAt,
      startedAt: m.startedAt,
      createdAt: m.createdAt,
      venueName: m.venueName,
      matchTimeZone: m.matchTimeZone,
    );

    for (final d in deliveries) {
      if (engine.state.status == MatchStatus.completed) break;

      ExtrasType extras = ExtrasType.none;
      if (d.extrasType == 'wide') extras = ExtrasType.wide;
      if (d.extrasType == 'noBall') extras = ExtrasType.noBall;
      if (d.extrasType == 'bye') extras = ExtrasType.bye;
      if (d.extrasType == 'legBye') extras = ExtrasType.legBye;
      if (d.extrasType == 'penalty') extras = ExtrasType.penalty;

      WicketDetail? wicket;
      if (d.wicketType != null) {
        WicketType wt = WicketType.bowled;
        try {
          wt = WicketType.values.firstWhere((e) => e.name == d.wicketType);
        } catch (_) {}

        wicket = WicketDetail(
          type: wt,
          dismissedPlayerId:
              d.dismissedPlayerId ?? engine.state.activeInnings.strikerId,
          fielderId: d.fielderId,
        );
      }

      try {
        engine.recordDelivery(
          eventId: d.eventId,
          scorerDeviceId: d.scorerDeviceId,
          runsBatter: d.runsBatter,
          extrasType: extras,
          extrasRuns: d.extrasRuns,
          wideRuns: d.wideRuns > 0
              ? d.wideRuns
              : (extras == ExtrasType.wide
                  ? (d.extrasRuns > 0 ? d.extrasRuns : 1)
                  : 0),
          additionalWideRuns: d.additionalWideRuns,
          noBallRuns: d.noBallRuns > 0
              ? d.noBallRuns
              : (extras == ExtrasType.noBall ? 1 : 0),
          byeRuns: d.byeRuns > 0
              ? d.byeRuns
              : (extras == ExtrasType.bye ? d.extrasRuns : 0),
          legByeRuns: d.legByeRuns > 0
              ? d.legByeRuns
              : (extras == ExtrasType.legBye ? d.extrasRuns : 0),
          penaltyRuns: d.penaltyRuns > 0
              ? d.penaltyRuns
              : (extras == ExtrasType.penalty ? d.extrasRuns : 0),
          isBoundaryFour: d.isBoundaryFour,
          isBoundarySix: d.isBoundarySix,
          wicket: wicket,
        );
      } catch (_) {}
    }

    MatchStatus status = MatchStatus.live;
    if (m.status == 'inningsReview' ||
        engine.state.status == MatchStatus.inningsReview) {
      status = MatchStatus.inningsReview;
    }
    if (m.status == 'inningsBreak') status = MatchStatus.inningsBreak;
    if (m.status == 'matchReview' ||
        engine.state.status == MatchStatus.matchReview) {
      status = MatchStatus.matchReview;
    }
    if (m.status == 'completed' || engine.state.status == MatchStatus.completed)
      status = MatchStatus.completed;

    return engine.state.copyWith(status: status);
  }

  Future<MatchState> _restoreMissingPlayerNames(
    MatchState state,
    String matchId,
  ) async {
    final hasMissingNames = [
      ...state.teamA.players,
      ...state.teamB.players,
    ].any((player) => player.name.trim().isEmpty);
    if (!hasMissingNames) return state;

    final localPlayers = await _db.getAllPlayers();
    final localNames = {
      for (final player in localPlayers)
        if (player.name.trim().isNotEmpty) player.id: player.name.trim(),
    };
    final squadMembers = await _db.getMatchSquadMembers(matchId);
    final snapshotNames = {
      for (final member in squadMembers)
        if (member.playerNameSnapshot.trim().isNotEmpty)
          member.playerId: member.playerNameSnapshot.trim(),
    };

    List<Player> hydrate(List<Player> players) => players.map((player) {
          if (player.name.trim().isNotEmpty) return player;
          return player.copyWith(
            name: localNames[player.id] ??
                snapshotNames[player.id] ??
                'Unknown player',
          );
        }).toList();

    Team hydrateTeam(Team team) => Team(
          id: team.id,
          name: team.name,
          shortName: team.shortName,
          logoUrl: team.logoUrl,
          players: hydrate(team.players),
        );

    return state.copyWith(
      teamA: hydrateTeam(state.teamA),
      teamB: hydrateTeam(state.teamB),
    );
  }
}
