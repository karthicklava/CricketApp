import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import '../../core/utils/phone_number_util.dart';
import '../../core/privacy/player_identity_privacy.dart';
import '../../core/services/analytics_service.dart';
import '../../core/services/crashlytics_service.dart';
import '../../core/services/supabase_service.dart';
import '../../main.dart';
import '../../core/auth/auth_notifier.dart';
import '../local/scoring_store_scope.dart';
import '../local/database.dart';
import '../cloud/models/cloud_profile.dart';
import '../cloud/repositories/cloud_profile_repository.dart';
import 'guest_backup_repository.dart';
import 'sync_manager.dart';
import 'sync_queue_repository.dart';

final syncManagerProvider = Provider<SyncManager>((ref) {
  final db = ref.watch(databaseProvider);
  final stores = ref.watch(scoringStoreScopeProvider);
  final owner = stores != null
      ? ref.watch(authNotifierProvider.select(
          (state) => state.isAuthenticated ? state.user?.id ?? '' : '',
        ))
      : null;
  final manager = SyncManager(db, null, 'http://localhost:3000/api/v1', owner);
  if (stores != null && owner != null && owner.isNotEmpty) {
    ref.onDispose(stores.registerAccountSync(
      owner,
      pause: manager.pauseAndDrain,
      resume: manager.resume,
    ));
  }
  ref.onDispose(manager.dispose);
  return manager;
});

final guestBackupServiceProvider = Provider.autoDispose.family<GuestBackupService, String>((ref, scope) {
  final db = ref.watch(databaseProvider);
  final syncManager = ref.watch(syncManagerProvider);
  final stores = ref.watch(scoringStoreScopeProvider);
  if (stores == null) return GuestBackupService(db, syncManager);
  final uid = ref.watch(authNotifierProvider.select((state) => state.user?.id));
  if (uid == null || !stores.pendingBackups(uid).containsValue(scope)) {
    throw StateError('Guest backup owner mismatch');
  }
  return GuestBackupService(stores.databaseFor(scope), syncManager, null, db);
});

class DiscoveredGuestData {
  final List<PlayersTableData> players;
  final List<TeamsTableData> teams;
  final List<TeamMembersTableData> teamMembers;
  final List<MatchesTableData> matches;
  final List<MatchSquadMembersTableData> matchSquadMembers;
  final List<DeliveriesTableData> deliveries;

  const DiscoveredGuestData({
    required this.players,
    required this.teams,
    required this.teamMembers,
    required this.matches,
    required this.matchSquadMembers,
    required this.deliveries,
  });

  int get totalCount =>
      1 + // Profile is always entity #1
      players.length +
      teams.length +
      teamMembers.length +
      matches.length +
      (matches.length * 2) + // 2 Innings per match
      matchSquadMembers.length +
      deliveries.length;
}

class GuestBackupService {
  final AppDatabase _db;
  final AppDatabase? backupQueue;
  final SyncManager _syncManager;
  final GuestBackupRepository _repository;
  int lastExcludedPrivateDataCount = 0;

  GuestBackupService(
    this._db,
    this._syncManager, [
    GuestBackupRepository? repository,
    this.backupQueue,
  ]) : _repository = repository ?? GuestBackupRepository();

  GuestBackupRepository get repository => _repository;

  static final _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
  );

  static bool _isValidUuid(String str) => _uuidRegex.hasMatch(str);

  static String? _normalizeUuid(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_isValidUuid(trimmed)) return null;
    return trimmed;
  }

  /// Generates a deterministic cloud innings UUID from the cloud match UUID and innings number
  static String _cloudDeliveryId(String matchId, String eventId) =>
      eventId.startsWith('demo_') || RegExp(r'^\d+$').hasMatch(eventId)
          ? const Uuid().v5(Uuid.NAMESPACE_URL, '${matchId}_del_$eventId')
          : eventId;

  static String cloudMatchUuidFor(String matchId) =>
      matchId.startsWith('draft_')
          ? const Uuid().v5(Uuid.NAMESPACE_URL, 'match_$matchId')
          : matchId;

  static String cloudInningsUuidFor(String matchUuid, int inningsNumber) {
    return const Uuid()
        .v5(Uuid.NAMESPACE_URL, '${matchUuid}_inn_$inningsNumber');
  }

  /// Parses and validates the innings number (1 or 2) from local SQLite inningsId
  static int? parseInningsNumber(String localInningsId, String localMatchId) {
    if (localInningsId.isEmpty) return null;
    if (localInningsId == '${localMatchId}_inn_1' ||
        localInningsId.endsWith('_inn_1') ||
        localInningsId == 'inn_1') {
      return 1;
    }
    if (localInningsId == '${localMatchId}_inn_2' ||
        localInningsId.endsWith('_inn_2') ||
        localInningsId == 'inn_2') {
      return 2;
    }
    return null;
  }

  /// Discovers all local entities from SQLite created during guest mode
  Future<DiscoveredGuestData> discoverLocalGuestData() async {
    final players = await _db.getAllPlayers();
    final teams = await _db.getAllTeams();
    final matches = await _db.getAllMatches();

    final teamMembers = <TeamMembersTableData>[];
    for (final t in teams) {
      final members = await _db.getTeamMembers(t.id);
      teamMembers.addAll(members);
    }

    final matchSquadMembers = <MatchSquadMembersTableData>[];
    final dbSquadMembers = await _db.select(_db.matchSquadMembersTable).get();
    matchSquadMembers.addAll(dbSquadMembers);

    for (final m in matches) {
      final existingPlayerIds = matchSquadMembers
          .where((s) => s.matchId == m.id)
          .map((s) => s.playerId)
          .toSet();

      if (m.teamASquadJson != null && m.teamASquadJson!.isNotEmpty) {
        try {
          final listA = jsonDecode(m.teamASquadJson!) as List<dynamic>;
          for (final pId in listA) {
            final pIdStr = pId.toString();
            if (!existingPlayerIds.contains(pIdStr)) {
              matchSquadMembers.add(MatchSquadMembersTableData(
                id: '${m.id}_$pIdStr',
                matchId: m.id,
                teamId: m.teamAId,
                playerId: pIdStr,
                playerNameSnapshot: '',
                addedAfterMatchStart: false,
                joinedAt: m.createdAt,
                isEligibleBowler: true,
                isAvailable: true,
                addedToPermanentTeam: false,
                isActive: true,
              ));
              existingPlayerIds.add(pIdStr);
            }
          }
        } catch (e) {
          debugPrint(
              '[TurfScore:GuestBackupService] Error parsing teamASquadJson: $e');
        }
      }

      if (m.teamBSquadJson != null && m.teamBSquadJson!.isNotEmpty) {
        try {
          final listB = jsonDecode(m.teamBSquadJson!) as List<dynamic>;
          for (final pId in listB) {
            final pIdStr = pId.toString();
            if (!existingPlayerIds.contains(pIdStr)) {
              matchSquadMembers.add(MatchSquadMembersTableData(
                id: '${m.id}_$pIdStr',
                matchId: m.id,
                teamId: m.teamBId,
                playerId: pIdStr,
                playerNameSnapshot: '',
                addedAfterMatchStart: false,
                joinedAt: m.createdAt,
                isEligibleBowler: true,
                isAvailable: true,
                addedToPermanentTeam: false,
                isActive: true,
              ));
              existingPlayerIds.add(pIdStr);
            }
          }
        } catch (e) {
          debugPrint(
              '[TurfScore:GuestBackupService] Error parsing teamBSquadJson: $e');
        }
      }
    }

    final deliveries = <DeliveriesTableData>[];
    for (final m in matches) {
      final dels = await _db.getDeliveriesForMatch(m.id);
      deliveries.addAll(dels.where((delivery) => !delivery.isReversed));
    }

    return DiscoveredGuestData(
      players: players,
      teams: teams,
      teamMembers: teamMembers,
      matches: matches,
      matchSquadMembers: matchSquadMembers,
      deliveries: deliveries,
    );
  }

  Future<bool> isEligibleForBackup(String firebaseUid) async {
    final discovered = filterForCloudBackup(await discoverLocalGuestData());
    return discovered.totalCount > 1;
  }

  @visibleForTesting
  DiscoveredGuestData filterForCloudBackup(DiscoveredGuestData data) {
    final cloudEligiblePlayerIds = data.players
        .where((player) =>
            PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy))
        .map((player) => player.id)
        .toSet();
    final referencedPlayerIds = <String>{
      ...data.teamMembers.map((member) => member.playerId),
      ...data.matchSquadMembers.map((member) => member.playerId),
      for (final delivery in data.deliveries)
        if (delivery.strikerId != null) delivery.strikerId!,
      for (final delivery in data.deliveries)
        if (delivery.nonStrikerId != null) delivery.nonStrikerId!,
      for (final delivery in data.deliveries)
        if (delivery.bowlerId != null) delivery.bowlerId!,
      for (final delivery in data.deliveries)
        if (delivery.dismissedPlayerId != null) delivery.dismissedPlayerId!,
      for (final delivery in data.deliveries)
        if (delivery.fielderId != null) delivery.fielderId!,
    };
    // A stale reference without a matching local player row cannot establish
    // adult classification. Treat it as private and keep the related records
    // local rather than allowing a dangling identity through backup.
    final privatePlayerIds = referencedPlayerIds
        .difference(cloudEligiblePlayerIds)
        .union(data.players
            .where((player) => !cloudEligiblePlayerIds.contains(player.id))
            .map((player) => player.id)
            .toSet());
    final protectedTeamIds = data.teamMembers
        .where((membership) => privatePlayerIds.contains(membership.playerId))
        .map((membership) => membership.teamId)
        .toSet();
    final protectedMatchIds = <String>{
      ...data.matches
          .where((match) => match.privacyLocalOnly)
          .map((match) => match.id),
      ...data.matchSquadMembers
          .where((member) => privatePlayerIds.contains(member.playerId))
          .map((member) => member.matchId),
      ...data.matches
          .where((match) =>
              protectedTeamIds.contains(match.teamAId) ||
              protectedTeamIds.contains(match.teamBId))
          .map((match) => match.id),
    };

    final players = data.players
        .where((player) => !privatePlayerIds.contains(player.id))
        .toList();
    final teams = data.teams
        .where((team) => !protectedTeamIds.contains(team.id))
        .toList();
    final teamMembers = data.teamMembers
        .where((member) => !protectedTeamIds.contains(member.teamId))
        .toList();
    final matches = data.matches
        .where((match) => !protectedMatchIds.contains(match.id))
        .toList();
    final matchIds = matches.map((match) => match.id).toSet();
    final matchSquadMembers = data.matchSquadMembers
        .where((member) => matchIds.contains(member.matchId))
        .toList();
    final deliveries = data.deliveries
        .where((delivery) => matchIds.contains(delivery.matchId))
        .toList();

    lastExcludedPrivateDataCount = (data.players.length - players.length) +
        (data.teams.length - teams.length) +
        (data.teamMembers.length - teamMembers.length) +
        (data.matches.length - matches.length) +
        (data.matchSquadMembers.length - matchSquadMembers.length) +
        (data.deliveries.length - deliveries.length);
    return DiscoveredGuestData(
      players: players,
      teams: teams,
      teamMembers: teamMembers,
      matches: matches,
      matchSquadMembers: matchSquadMembers,
      deliveries: deliveries,
    );
  }

  Future<bool> startGuestBackup(
    String firebaseUid, {
    String? verifiedUserPhone,
    String? resolvedProfileId,
  }) async {
    final discovered = filterForCloudBackup(await discoverLocalGuestData());
    if (discovered.totalCount == 0 &&
        (backupQueue == null ||
            (await _db.getDraftDeletionMarkers()).isEmpty)) {
      return true;
    }

    final profileId =
        resolvedProfileId ?? await SupabaseService.resolveCurrentProfileId();
    if (profileId == null || profileId.isEmpty) return false;

    _repository.startBackup(firebaseUid, discovered.totalCount);
    AnalyticsService.logBackupStarted(totalItems: discovered.totalCount);
    _syncManager.engine.resetNextRetryTimestamps();

    final normalizedAuthPhone =
        PhoneNumberUtil.normalizeOptional(verifiedUserPhone);

    final operations = <SyncQueueTableCompanion>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    var incomplete = false;

    void enqueue({
      required String entityType,
      required String entityId,
      required String operation,
      required String matchId,
      required String payloadJson,
      String? dependencyEntityType,
      String? dependencyEntityId,
    }) {
      if (backupQueue == null) {
        _syncManager.enqueueOperation(
          entityType: entityType,
          entityId: entityId,
          operation: operation,
          matchId: matchId,
          payloadJson: payloadJson,
          dependencyEntityType: dependencyEntityType,
          dependencyEntityId: dependencyEntityId,
        );
        return;
      }
      final payload = jsonDecode(payloadJson) as Map<String, dynamic>;
      payload['_guest_backup'] = true;
      operations.add(SyncQueueTableCompanion.insert(
        entityType: Value(entityType),
        entityId: Value(entityId),
        operation: Value(operation),
        matchId: Value(matchId),
        payloadJson: Value(jsonEncode(payload)),
        priority: Value(entityType == 'match_end'
            ? 9
            : QueueCoalescer.getPriority(entityType)),
        dependencyEntityType: Value(dependencyEntityType),
        dependencyEntityId: Value(dependencyEntityId),
        createdAt: Value(now),
        updatedAt: Value(now),
      ));
    }

    // 1. Profile (Priority 1)
    enqueue(
      entityType: 'profile',
      entityId: profileId,
      operation: 'create',
      matchId: '',
      payloadJson: jsonEncode({
        'id': profileId,
        'firebase_uid': firebaseUid,
        'phone_normalized': normalizedAuthPhone,
      }),
    );

    // 2. Players (Priority 2)
    for (final p in discovered.players) {
      final playerPhone = PhoneNumberUtil.normalizeOptional(p.phone);
      enqueue(
        entityType: 'player',
        entityId: p.id,
        operation: 'create',
        matchId: '',
        payloadJson: jsonEncode({
          'id': p.id,
          'display_name': p.name,
          'phone_normalized': playerPhone,
          'identity_privacy': p.identityPrivacy,
          'role': p.role,
          'batting_style': p.battingStyle,
          'bowling_style': p.bowlingStyle,
          'jersey_number': p.jerseyNumber,
          'created_by_profile_id': profileId,
        }),
      );
    }

    for (final t in discovered.teams) {
      enqueue(
        entityType: 'team',
        entityId: t.id,
        operation: 'create',
        matchId: '',
        payloadJson: jsonEncode({
          'id': t.id,
          'name': t.name,
          'short_name': t.shortName,
          'city': t.city,
          'color': t.color,
          'logo_url': t.logoUrl,
          'default_captain_id': t.defaultCaptainId,
          'owner_profile_id': profileId,
        }),
      );
    }

    // 4. Team Members (Priority 4)
    for (final tm in discovered.teamMembers) {
      final player =
          discovered.players.where((p) => p.id == tm.playerId).firstOrNull;
      final team = discovered.teams.where((t) => t.id == tm.teamId).firstOrNull;
      final roleInTeam = player?.role ?? 'allRounder';
      final isCaptain = (player?.isCaptain ?? false) ||
          (team?.defaultCaptainId != null &&
              team!.defaultCaptainId == tm.playerId);

      enqueue(
        entityType: 'team_player',
        entityId: '${tm.teamId}_${tm.playerId}',
        operation: 'create',
        matchId: '',
        payloadJson: jsonEncode({
          'team_id': tm.teamId,
          'player_id': tm.playerId,
          'role_in_team': roleInTeam,
          'is_captain': isCaptain,
          'is_active': tm.isActive,
        }),
        dependencyEntityType: 'team',
        dependencyEntityId: tm.teamId,
      );
    }

    // 5. Matches (Priority 5)
    for (final m in discovered.matches) {
      final matchUuid = cloudMatchUuidFor(m.id);

      MatchState? parsedState;
      if (m.stateJson != null && m.stateJson!.isNotEmpty) {
        try {
          parsedState = MatchState.fromJson(
            jsonDecode(m.stateJson!) as Map<String, dynamic>,
          );
        } catch (e) {
          debugPrint(
              '[TurfScore:GuestBackupService] Note: Could not parse stateJson for match ${m.id}: $e');
        }
      }

      // Resolve batting first team deterministically
      String? battingFirstTeamId;
      if (parsedState != null && parsedState.innings.isNotEmpty) {
        battingFirstTeamId = parsedState.innings.first.battingTeamId;
      } else if (m.tossWinnerTeamId != null && m.tossDecision != null) {
        if (m.tossDecision == 'BAT') {
          battingFirstTeamId = m.tossWinnerTeamId;
        } else if (m.tossDecision == 'BOWL') {
          battingFirstTeamId =
              (m.tossWinnerTeamId == m.teamAId) ? m.teamBId : m.teamAId;
        }
      }

      final winnerTeamId =
          _normalizeUuid(parsedState?.result?.winnerTeamId ?? m.winnerTeamId);
      final loserTeamId =
          _normalizeUuid(parsedState?.loserTeamId ?? m.loserTeamId);
      final resultType = parsedState?.resultType ?? m.resultType;
      final resultText = parsedState?.result?.resultString ??
          parsedState?.manualResultText ??
          m.resultText;

      final matchDate = (m.scheduledAt > 0)
          ? DateTime.fromMillisecondsSinceEpoch(m.scheduledAt, isUtc: true)
              .toIso8601String()
          : null;

      final endedAtMs = parsedState?.endedAt ?? m.endedAt;
      final endedAt = (endedAtMs != null && endedAtMs > 0)
          ? DateTime.fromMillisecondsSinceEpoch(endedAtMs, isUtc: true)
              .toIso8601String()
          : null;

      final endedManually = parsedState?.endedManually ?? m.endedManually;
      final endReasonCode = parsedState?.endReasonCode?.name ?? m.endReasonCode;
      final endReasonText = parsedState?.endReasonText ?? m.endReasonText;
      final endNote = parsedState?.endNote ?? m.endNote;

      final terminal = const {'completed', 'abandoned', 'noResult', 'cancelled'}
          .contains(m.status);
      final matchLedger = discovered.deliveries
          .where((delivery) => delivery.matchId == m.id)
          .toList()
        ..sort((a, b) {
          final order = a.eventSequence.compareTo(b.eventSequence);
          return order != 0 ? order : a.eventId.compareTo(b.eventId);
        });
      final ledgerIds = matchLedger
          .map((delivery) => _cloudDeliveryId(matchUuid, delivery.eventId))
          .toList();
      if (terminal) {
        final snapshotLedger = parsedState?.events
            .where((event) => !event.isReversed)
            .map((event) => _cloudDeliveryId(matchUuid, event.eventId))
            .toSet();
        final validLedger = matchLedger.every((delivery) =>
                parseInningsNumber(delivery.inningsId, m.id) != null) &&
            (snapshotLedger == null ||
                (snapshotLedger.length == ledgerIds.length &&
                    snapshotLedger.containsAll(ledgerIds)));
        if (endedAt == null || !validLedger) {
          incomplete = true;
        } else {
          enqueue(
            entityType: 'match_end',
            entityId: 'guest_end_$matchUuid',
            operation: 'create',
            matchId: matchUuid,
            dependencyEntityType: 'match',
            dependencyEntityId: m.id,
            payloadJson: jsonEncode({
              'match_id': matchUuid,
              'status': m.status,
              'ended_at': endedAt,
              'ended_manually': endedManually || m.status != 'completed',
              'end_reason_code': endReasonCode,
              'end_reason_text': endReasonText,
              'end_note': endNote,
              'winner_team_id': winnerTeamId,
              'loser_team_id': loserTeamId,
              'result_type': resultType,
              'result_text': resultText,
              'delivery_ids': ledgerIds,
            }),
          );
        }
      }

      enqueue(
        entityType: 'match',
        entityId: m.id,
        operation: 'create',
        matchId: matchUuid,
        payloadJson: jsonEncode({
          'id': matchUuid,
          'match_name': m.matchName,
          'tournament_id': _normalizeUuid(m.tournamentId),
          'team1_id': m.teamAId,
          'team2_id': m.teamBId,
          'format': m.format,
          'total_overs': m.totalOvers,
          'balls_per_over': m.ballsPerOver ?? 6,
          'max_overs_per_bowler': m.maxOversPerBowler,
          'allow_consecutive_overs': m.allowConsecutiveOvers,
          'venue_name': m.venueName ?? '',
          if (matchDate != null) 'created_at': matchDate,
          'status': terminal ? 'live' : m.status,
          'created_by_profile_id': profileId,
          'toss_calling_team_id': _normalizeUuid(m.tossCallingTeamId),
          'toss_winner_team_id': _normalizeUuid(m.tossWinnerTeamId),
          'toss_decision': m.tossDecision,
          'toss_call': m.tossCall,
          'coin_result': m.coinResult,
          'team_a_captain_id': _normalizeUuid(m.teamACaptainId),
          'team_b_captain_id': _normalizeUuid(m.teamBCaptainId),
          'team_a_wicketkeeper_id': _normalizeUuid(m.teamAWicketkeeperId),
          'team_b_wicketkeeper_id': _normalizeUuid(m.teamBWicketkeeperId),
        }),
      );

      // 6. Innings (Priority 6)
      for (int innNum = 1; innNum <= 2; innNum++) {
        final innId = cloudInningsUuidFor(matchUuid, innNum);

        InningsState? innState;
        if (parsedState != null && parsedState.innings.length >= innNum) {
          innState = parsedState.innings[innNum - 1];
        }

        final matchDeliveries = discovered.deliveries
            .where((d) =>
                d.matchId == m.id &&
                parseInningsNumber(d.inningsId, d.matchId) == innNum)
            .toList();

        String battingTeamId;
        String bowlingTeamId;
        if (innState != null) {
          battingTeamId = innState.battingTeamId;
          bowlingTeamId = innState.bowlingTeamId;
        } else {
          final isTeamABattingFirst = (battingFirstTeamId == m.teamAId);
          battingTeamId = (innNum == 1)
              ? (isTeamABattingFirst ? m.teamAId : m.teamBId)
              : (isTeamABattingFirst ? m.teamBId : m.teamAId);
          bowlingTeamId = (innNum == 1)
              ? (isTeamABattingFirst ? m.teamBId : m.teamAId)
              : (isTeamABattingFirst ? m.teamAId : m.teamBId);
        }

        int totalRuns;
        int totalWickets;
        int totalBalls;
        double totalOvers;

        if (innState != null) {
          totalRuns = innState.totalRuns;
          totalWickets = innState.totalWickets;
          totalBalls = innState.legalBallsBowled;
          final ballsPerOver = m.ballsPerOver ?? 6;
          final completedOvers = totalBalls ~/ ballsPerOver;
          final remainingBalls = totalBalls % ballsPerOver;
          totalOvers = double.parse('$completedOvers.$remainingBalls');
        } else {
          totalRuns = matchDeliveries.fold(
              0, (sum, d) => sum + d.runsBatter + d.extrasRuns);
          totalWickets = matchDeliveries
              .where((d) =>
                  d.wicketType != null &&
                  d.wicketType!.isNotEmpty &&
                  d.wicketType != 'none')
              .length;
          totalBalls = matchDeliveries.where((d) => d.isLegal).length;
          final ballsPerOver = m.ballsPerOver ?? 6;
          final completedOvers = totalBalls ~/ ballsPerOver;
          final remainingBalls = totalBalls % ballsPerOver;
          totalOvers = double.parse('$completedOvers.$remainingBalls');
        }

        final status = (innState?.isCompleted ?? (m.status == 'completed'))
            ? 'completed'
            : 'in_progress';

        enqueue(
          entityType: 'innings',
          entityId: innId,
          operation: 'create',
          matchId: matchUuid,
          payloadJson: jsonEncode({
            'id': innId,
            'match_id': matchUuid,
            'innings_number': innNum,
            'batting_team_id': battingTeamId,
            'bowling_team_id': bowlingTeamId,
            'total_runs': totalRuns,
            'total_wickets': totalWickets,
            'total_balls': totalBalls,
            'total_overs': totalOvers,
            'status': status,
          }),
          dependencyEntityType: 'match',
          dependencyEntityId: m.id,
        );
      }
    }

    // 7. Match Players (Priority 7)
    for (final sm in discovered.matchSquadMembers) {
      final parentMatchUuid = cloudMatchUuidFor(sm.matchId);

      final parentMatch =
          discovered.matches.where((m) => m.id == sm.matchId).firstOrNull;
      final isCaptain = parentMatch != null &&
          (sm.playerId == parentMatch.teamACaptainId ||
              sm.playerId == parentMatch.teamBCaptainId);
      final isWicketKeeper = parentMatch != null &&
          (sm.playerId == parentMatch.teamAWicketkeeperId ||
              sm.playerId == parentMatch.teamBWicketkeeperId);

      enqueue(
        entityType: 'match_player',
        entityId: '${sm.matchId}_${sm.playerId}',
        operation: 'create',
        matchId: parentMatchUuid,
        payloadJson: jsonEncode({
          'match_id': parentMatchUuid,
          'player_id': sm.playerId,
          'team_id': sm.teamId,
          'is_playing_xi': sm.isActive,
          'is_captain': isCaptain,
          'is_wicket_keeper': isWicketKeeper,
        }),
        dependencyEntityType: 'match',
        dependencyEntityId: sm.matchId,
      );
    }

    for (final d in discovered.deliveries) {
      final parentMatchUuid = cloudMatchUuidFor(d.matchId);
      final delId = _cloudDeliveryId(parentMatchUuid, d.eventId);

      final inningsNumber = parseInningsNumber(d.inningsId, d.matchId);
      if (inningsNumber == null) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=innings_id reason="Cannot parse innings number from localInningsId=${d.inningsId} for match=${d.matchId}"');
        continue;
      }

      final cloudInningsId =
          cloudInningsUuidFor(parentMatchUuid, inningsNumber);

      debugPrint(
          '[TurfScore][DELIVERY_ID_MAPPING] deliveryId=$delId localMatchId=${d.matchId} cloudMatchId=$parentMatchUuid localInningsId=${d.inningsId} inningsNumber=$inningsNumber cloudInningsId=$cloudInningsId');

      final dismissedPlayerId = (d.dismissedPlayerId != null &&
              d.dismissedPlayerId!.trim().isNotEmpty)
          ? d.dismissedPlayerId!.trim()
          : null;
      final fielderId = (d.fielderId != null && d.fielderId!.trim().isNotEmpty)
          ? d.fielderId!.trim()
          : null;

      if (!_isValidUuid(delId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=id reason="Invalid UUID: $delId"');
      }
      if (!_isValidUuid(parentMatchUuid)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=match_id reason="Invalid UUID: $parentMatchUuid"');
      }
      if (!_isValidUuid(cloudInningsId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=innings_id reason="Invalid UUID: $cloudInningsId"');
      }
      if (!_isValidUuid(d.strikerId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=striker_id reason="Invalid UUID: ${d.strikerId}"');
      }
      if (!_isValidUuid(d.nonStrikerId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=non_striker_id reason="Invalid UUID: ${d.nonStrikerId}"');
      }
      if (!_isValidUuid(d.bowlerId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=bowler_id reason="Invalid UUID: ${d.bowlerId}"');
      }
      if (dismissedPlayerId != null && !_isValidUuid(dismissedPlayerId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=dismissed_player_id reason="Invalid UUID: $dismissedPlayerId"');
      }
      if (fielderId != null && !_isValidUuid(fielderId)) {
        debugPrint(
            '[TurfScore][DELIVERY_PAYLOAD_INVALID] field=fielder_id reason="Invalid UUID: $fielderId"');
      }

      enqueue(
        entityType: 'delivery',
        entityId: delId,
        operation: 'create',
        matchId: parentMatchUuid,
        payloadJson: jsonEncode({
          'id': delId,
          'match_id': parentMatchUuid,
          'innings_id': cloudInningsId,
          'over_number': d.overNumber,
          'ball_number': d.legalBallNumber,
          'event_sequence': d.eventSequence,
          'sequence_in_over': d.sequenceInOver,
          'striker_id': d.strikerId,
          'non_striker_id': d.nonStrikerId,
          'bowler_id': d.bowlerId,
          'runs_batter': d.runsBatter,
          'extras_type': d.extrasType,
          'extras_runs': d.extrasRuns,
          'wide_runs': d.wideRuns,
          'no_ball_runs': d.noBallRuns,
          'bye_runs': d.byeRuns,
          'leg_bye_runs': d.legByeRuns,
          'penalty_runs': d.penaltyRuns,
          'is_legal': d.isLegal,
          'is_boundary_four': d.isBoundaryFour,
          'is_boundary_six': d.isBoundarySix,
          'wicket_type': d.wicketType,
          'dismissed_player_id': dismissedPlayerId,
          'fielder_id': fielderId,
          'scorer_device_id': d.scorerDeviceId,
        }),
        dependencyEntityType: 'match',
        dependencyEntityId: d.matchId,
      );
    }

    if (backupQueue != null) {
      for (final tombstone in await _db.getDraftDeletionMarkers()) {
        final cloudId = cloudMatchUuidFor(tombstone.matchId);
        enqueue(
          entityType: 'match',
          entityId: cloudId,
          operation: 'delete',
          matchId: cloudId,
          payloadJson: tombstone.payloadJson,
        );
      }
    }

    final queue = backupQueue;
    final queuedIds = queue == null
        ? <int>[]
        : await queue.stageGuestBackupOperations(operations, players: discovered.players);
    try {
      await _syncManager.triggerSync(reason: 'guest_backup_enqueued');
      if (queue == null) {
        AnalyticsService.logBackupCompleted(
            entitiesCount: discovered.totalCount);
        return true;
      }
      final allComplete =
          !incomplete && await queue.areSyncOperationsComplete(queuedIds);
      if (allComplete) {
        AnalyticsService.logBackupCompleted(
            entitiesCount: discovered.totalCount);
      } else {
        AnalyticsService.logBackupFailed(failureReason: 'backup_error');
      }
      return allComplete;
    } catch (e, stack) {
      AnalyticsService.logBackupFailed(failureReason: e.toString());
      CrashlyticsService.recordCloudBackupError(e, stack,
          stage: 'guest_backup');
      rethrow;
    }
  }
}
