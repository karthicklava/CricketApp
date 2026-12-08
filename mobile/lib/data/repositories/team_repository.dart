import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../local/database.dart';
import '../sync/sync_manager.dart';
import '../sync/guest_backup_service.dart';
import '../../main.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/services/supabase_service.dart';
import '../../core/services/analytics_service.dart';
import '../../core/utils/phone_number_util.dart';
import '../../core/privacy/player_identity_privacy.dart';

final teamRepositoryProvider = Provider<TeamRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final syncManager = ref.watch(syncManagerProvider);
  SharedPreferences? prefs;
  try {
    prefs = ref.watch(sharedPrefsProvider);
  } catch (_) {}
  return TeamRepository(db, syncManager: syncManager, prefs: prefs);
});

final teamRosterStreamProvider =
    StreamProvider.autoDispose.family<List<PlayersTableData>, String>(
  (ref, id) => ref.watch(teamRepositoryProvider).watchTeamPlayers(id),
);

final activeTeamsStreamProvider = StreamProvider<List<TeamsTableData>>((ref) {
  final repository = ref.watch(teamRepositoryProvider);
  return repository.watchActiveTeams();
});

class AddCurrentUserToTeamResult {
  final bool success;
  final bool alreadyAdded;
  final String? errorMessage;
  final PlayersTableData? player;

  const AddCurrentUserToTeamResult({
    required this.success,
    this.alreadyAdded = false,
    this.errorMessage,
    this.player,
  });
}

class TeamRepository {
  final AppDatabase _db;
  final SyncManager? _syncManager;
  final SharedPreferences? _prefs;
  final _uuid = const Uuid();

  TeamRepository(this._db, {SyncManager? syncManager, SharedPreferences? prefs})
      : _syncManager = syncManager,
        _prefs = prefs;

  Stream<List<TeamsTableData>> watchActiveTeams() => _db.watchActiveTeams();

  Stream<List<PlayersTableData>> watchTeamPlayers(String teamId) =>
      _db.watchTeamPlayers(teamId);

  Future<String> createTeam({
    required String name,
    required String shortName,
    String? city,
    String? color,
    String? logoUrl,
  }) async {
    final existing = await _db.getAllTeams();
    if (existing
        .any((t) => t.name.trim().toLowerCase() == name.trim().toLowerCase())) {
      throw Exception('A team with the name "$name" already exists.');
    }

    final id = _uuid.v4();
    await _db.createTeam(TeamsTableCompanion(
      id: Value(id),
      name: Value(name.trim()),
      shortName: Value(shortName.trim().toUpperCase()),
      city: Value(city?.trim()),
      color: Value(color),
      logoUrl: Value(logoUrl),
      createdAt: Value(DateTime.now().millisecondsSinceEpoch),
    ));

    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    debugPrint('''[TurfScore][LOCAL]
entityType=team
entityId=$id
operation=create
profileId=${fbUser?.uid ?? 'guest'}''');

    AnalyticsService.logTeamCreated(teamId: id);

    if (fbUser != null && _syncManager != null) {
      final profileId = await SupabaseService.resolveCurrentProfileId();
      final payloadJson = jsonEncode({
        'id': id,
        'name': name.trim(),
        'short_name': shortName.trim().toUpperCase(),
        'city': city?.trim(),
        'color': color,
        'logo_url': logoUrl,
        'owner_profile_id': profileId,
      });

      _syncManager!.enqueueOperation(
        entityType: 'team',
        entityId: id,
        operation: 'create',
        matchId: '',
        payloadJson: payloadJson,
      );
    }

    return id;
  }

  Future<void> updateTeam({
    required String id,
    required String name,
    required String shortName,
    String? city,
    String? color,
    String? logoUrl,
  }) async {
    final existing = await _db.getAllTeams();
    if (existing.any((t) =>
        t.id != id &&
        t.name.trim().toLowerCase() == name.trim().toLowerCase())) {
      throw Exception('Another team with the name "$name" already exists.');
    }

    await _db.updateTeam(TeamsTableCompanion(
      id: Value(id),
      name: Value(name.trim()),
      shortName: Value(shortName.trim().toUpperCase()),
      city: Value(city?.trim()),
      color: Value(color),
      logoUrl: Value(logoUrl),
      defaultCaptainId: Value(
        existing.where((team) => team.id == id).first.defaultCaptainId,
      ),
      createdAt: Value(DateTime.now().millisecondsSinceEpoch),
    ));
  }

  Future<List<TeamsTableData>> getAllTeams() => _db.getAllTeams();

  Future<List<TeamsTableData>> searchTeams(String query) =>
      query.isEmpty ? _db.getAllTeams() : _db.searchTeams(query);

  Future<TeamsTableData?> getTeamById(String id) => _db.getTeamById(id);

  Future<void> archiveTeam(String id) => _db.archiveTeam(id);

  Future<void> deleteTeam(String id) => _db.deleteTeam(id);

  Future<String> addPlayerToTeam({
    required String teamId,
    required String name,
    required String role,
    required String battingStyle,
    required String bowlingStyle,
    String? jerseyNumber,
    String? phone,
    String identityPrivacy = PlayerIdentityPrivacy.standard,
    bool isCaptain = false,
    bool isWicketKeeper = false,
  }) async {
    final playerId = _uuid.v4();
    final isCloudEligible =
        PlayerIdentityPrivacy.isCloudEligible(identityPrivacy);
    await _db.createPlayer(PlayersTableCompanion(
      id: Value(playerId),
      name: Value(isCloudEligible
          ? name.trim()
          : PlayerIdentityPrivacy.localLabel(
              DateTime.now().microsecondsSinceEpoch % 100000)),
      identityPrivacy: Value(identityPrivacy),
      role: Value(role),
      battingStyle: Value(battingStyle),
      bowlingStyle: Value(bowlingStyle),
      jerseyNumber: Value(isCloudEligible ? jerseyNumber?.trim() : null),
      phone: Value(isCloudEligible ? phone?.trim() : null),
      isCaptain: Value(isCaptain),
      isWicketKeeper: Value(isWicketKeeper),
      createdAt: Value(DateTime.now().millisecondsSinceEpoch),
    ));

    await _db.addPlayerToTeam(teamId, playerId);
    if (isCaptain) {
      await _db.setDefaultCaptain(teamId, playerId);
    }

    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}
    debugPrint('''[TurfScore][LOCAL]
entityType=player
entityId=$playerId
operation=create
profileId=${fbUser?.uid ?? 'guest'}''');

    AnalyticsService.logPlayerAdded(role: role);

    if (fbUser != null && _syncManager != null && isCloudEligible) {
      final profileId = await SupabaseService.resolveCurrentProfileId();
      final normalizedPhone = PhoneNumberUtil.normalizeOptional(phone);

      final playerPayloadJson = jsonEncode({
        'id': playerId,
        'display_name': name.trim(),
        'phone_normalized': normalizedPhone,
        'identity_privacy': identityPrivacy,
        'role': role,
        'batting_style': battingStyle,
        'bowling_style': bowlingStyle,
        'jersey_number': jerseyNumber?.trim(),
        'created_by_profile_id': profileId,
      });

      _syncManager!.enqueueOperation(
        entityType: 'player',
        entityId: playerId,
        operation: 'create',
        matchId: '',
        payloadJson: playerPayloadJson,
      );

      final teamPlayerPayloadJson = jsonEncode({
        'team_id': teamId,
        'player_id': playerId,
        'role_in_team': role,
        'is_captain': isCaptain,
        'is_active': true,
      });

      _syncManager!.enqueueOperation(
        entityType: 'team_player',
        entityId: '${teamId}_$playerId',
        operation: 'create',
        matchId: '',
        payloadJson: teamPlayerPayloadJson,
        dependencyEntityType: 'player',
        dependencyEntityId: playerId,
      );
    }

    return playerId;
  }

  /// Links an existing canonical player to a team without creating a duplicate player record.
  Future<void> linkExistingPlayerToTeam({
    required String teamId,
    required PlayersTableData player,
    bool isCaptain = false,
    bool isWicketKeeper = false,
    String identityPrivacy = PlayerIdentityPrivacy.unclassified,
  }) async {
    // 1. Ensure player exists locally in SQLite
    await _db.into(_db.playersTable).insertOnConflictUpdate(
          PlayersTableCompanion(
            id: Value(player.id),
            name: Value(player.name),
            role: Value(player.role),
            battingStyle: Value(player.battingStyle),
            bowlingStyle: Value(player.bowlingStyle),
            jerseyNumber: Value(player.jerseyNumber),
            phone: Value(player.phone),
            identityPrivacy: Value(identityPrivacy),
            isCaptain: Value(isCaptain),
            isWicketKeeper: Value(isWicketKeeper),
            createdAt: Value(player.createdAt),
          ),
        );

    // 2. Add to team members
    await _db.addPlayerToTeam(teamId, player.id);
    if (isCaptain) {
      await _db.setDefaultCaptain(teamId, player.id);
    }

    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}

    debugPrint('''[TurfScore][LOCAL]
entityType=team_player
teamId=$teamId
playerId=${player.id}
operation=create
profileId=${fbUser?.uid ?? 'guest'}''');

    // 3. Enqueue team_player operation only for an explicitly adult record.
    if (fbUser != null &&
        _syncManager != null &&
        PlayerIdentityPrivacy.isCloudEligible(identityPrivacy)) {
      final teamPlayerPayloadJson = jsonEncode({
        'team_id': teamId,
        'player_id': player.id,
        'role_in_team': player.role,
        'is_captain': isCaptain,
        'is_active': true,
      });

      _syncManager!.enqueueOperation(
        entityType: 'team_player',
        entityId: '${teamId}_${player.id}',
        operation: 'create',
        matchId: '',
        payloadJson: teamPlayerPayloadJson,
        dependencyEntityType: 'player',
        dependencyEntityId: player.id,
      );
    }
  }

  /// Resolves the canonical player for the current authenticated user.
  /// Checks local SQLite first, then Supabase, and bootstraps safely if needed.
  Future<PlayersTableData?> getCurrentUserCanonicalPlayer() async {
    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}

    final rawPhone =
        fbUser?.phoneNumber ?? _prefs?.getString(AuthRepository.keyUserPhone);
    final normalizedPhone = PhoneNumberUtil.normalizeOptional(rawPhone);
    final userDisplayName = fbUser?.displayName ??
        _prefs?.getString(AuthRepository.keyUserDisplayName);
    final isAuthMode =
        _prefs?.getString(AuthRepository.keyUserMode) == 'authenticated' ||
            fbUser != null;

    // 1. Search local SQLite by normalized phone or displayName
    final allPlayers = await _db.getAllPlayers();
    if (normalizedPhone != null && normalizedPhone.isNotEmpty) {
      final localMatch = allPlayers.cast<PlayersTableData?>().firstWhere(
            (p) =>
                p != null &&
                p.phone != null &&
                PhoneNumberUtil.normalizeOptional(p.phone) == normalizedPhone,
            orElse: () => null,
          );
      if (localMatch != null) return localMatch;
    }

    // 2. If online and Supabase is available, search remote canonical player
    if (SupabaseService.isInitialized && SupabaseService.client != null) {
      try {
        final profileId = await SupabaseService.resolveCurrentProfileId();
        if (profileId != null && profileId.isNotEmpty) {
          final cloudPlayerRes = await SupabaseService.client!
              .from('players')
              .select()
              .eq('claimed_by_profile_id', profileId)
              .filter('deleted_at', 'is', null)
              .maybeSingle();

          if (cloudPlayerRes != null) {
            final pId = cloudPlayerRes['id'] as String;
            final canonicalData = PlayersTableData(
              id: pId,
              name: cloudPlayerRes['display_name'] as String? ??
                  userDisplayName ??
                  'TurfScore Player',
              phone: cloudPlayerRes['phone_normalized'] as String? ??
                  normalizedPhone,
              role: cloudPlayerRes['role'] as String? ?? 'allRounder',
              battingStyle:
                  cloudPlayerRes['batting_style'] as String? ?? 'rightHanded',
              bowlingStyle:
                  cloudPlayerRes['bowling_style'] as String? ?? 'notSet',
              jerseyNumber: cloudPlayerRes['jersey_number'] as String?,
              isCaptain: false,
              isWicketKeeper: false,
              identityPrivacy: 'unknown',
              createdAt: DateTime.now().millisecondsSinceEpoch,
              syncStatus: 'synced',
            );

            await _db.into(_db.playersTable).insertOnConflictUpdate(
                  PlayersTableCompanion(
                    id: Value(canonicalData.id),
                    name: Value(canonicalData.name),
                    phone: Value(canonicalData.phone),
                    role: Value(canonicalData.role),
                    battingStyle: Value(canonicalData.battingStyle),
                    bowlingStyle: Value(canonicalData.bowlingStyle),
                    jerseyNumber: Value(canonicalData.jerseyNumber),
                    createdAt: Value(canonicalData.createdAt),
                    syncStatus: const Value('synced'),
                  ),
                );
            return canonicalData;
          }
        }
      } catch (e) {
        debugPrint(
            '[TurfScore:TeamRepo] Cloud canonical player query warning: $e');
      }
    }

    // 3. Fallback: if user is authenticated with a display name, return/create local player record
    if (isAuthMode &&
        userDisplayName != null &&
        userDisplayName.trim().isNotEmpty) {
      final name = userDisplayName.trim();
      if (name != 'Guest User' && name != 'Guest Scorer') {
        // Check if a player with this name exists locally
        final existingByName = allPlayers.cast<PlayersTableData?>().firstWhere(
              (p) =>
                  p != null &&
                  p.name.trim().toLowerCase() == name.toLowerCase(),
              orElse: () => null,
            );
        if (existingByName != null) return existingByName;

        final newCanonicalId = _uuid.v4();
        final newPlayer = PlayersTableData(
          id: newCanonicalId,
          name: name,
          phone: normalizedPhone,
          role: 'allRounder',
          battingStyle: 'rightHanded',
          bowlingStyle: 'notSet',
          jerseyNumber: null,
          isCaptain: false,
          isWicketKeeper: false,
          identityPrivacy: 'unknown',
          createdAt: DateTime.now().millisecondsSinceEpoch,
          syncStatus: 'localOnly',
        );

        await _db.into(_db.playersTable).insertOnConflictUpdate(
              PlayersTableCompanion(
                id: Value(newPlayer.id),
                name: Value(newPlayer.name),
                phone: Value(newPlayer.phone),
                role: Value(newPlayer.role),
                battingStyle: Value(newPlayer.battingStyle),
                bowlingStyle: Value(newPlayer.bowlingStyle),
                jerseyNumber: Value(newPlayer.jerseyNumber),
                createdAt: Value(newPlayer.createdAt),
              ),
            );
        return newPlayer;
      }
    }

    return null;
  }

  /// Adds current authenticated user's canonical player to a team without creating a duplicate player.
  Future<AddCurrentUserToTeamResult> addCurrentUserToTeam({
    required String teamId,
    bool isCaptain = false,
    bool isWicketKeeper = false,
  }) async {
    final player = await getCurrentUserCanonicalPlayer();
    if (player == null) {
      return const AddCurrentUserToTeamResult(
        success: false,
        errorMessage:
            'Unable to resolve your TurfScore profile. Please check login status.',
      );
    }

    // Verify if already in team
    final existingMembers = await _db.getTeamPlayers(teamId);
    if (existingMembers.any((p) => p.id == player.id)) {
      return AddCurrentUserToTeamResult(
        success: true,
        alreadyAdded: true,
        player: player,
      );
    }

    await linkExistingPlayerToTeam(
      teamId: teamId,
      player: player,
      isCaptain: isCaptain,
      isWicketKeeper: isWicketKeeper,
    );

    return AddCurrentUserToTeamResult(
      success: true,
      alreadyAdded: false,
      player: player,
    );
  }

  Future<String> createPlayerForLiveMatch({
    required String name,
    required String role,
    required String battingStyle,
    required String bowlingStyle,
    String? jerseyNumber,
    String? phone,
    bool addToPermanentTeam = true,
    required String teamId,
    bool isWicketKeeper = false,
    required String matchId,
    String identityPrivacy = PlayerIdentityPrivacy.standard,
  }) async {
    final roster = await _db.getTeamPlayers(teamId);
    final normalizedName = name.trim().toLowerCase();
    if (roster
        .any((player) => player.name.trim().toLowerCase() == normalizedName)) {
      throw StateError('$name already belongs to this team.');
    }
    final normalizedJersey = jerseyNumber?.trim();
    if (normalizedJersey != null &&
        normalizedJersey.isNotEmpty &&
        roster.any((player) => player.jerseyNumber == normalizedJersey)) {
      throw StateError('Jersey number $normalizedJersey is already in use.');
    }
    final playerId = _uuid.v4();
    final isCloudEligible =
        PlayerIdentityPrivacy.isCloudEligible(identityPrivacy);
    final safeName = isCloudEligible
        ? name.trim()
        : PlayerIdentityPrivacy.localLabel(
            DateTime.now().microsecondsSinceEpoch % 100000);
    await _db.createPlayer(PlayersTableCompanion(
      id: Value(playerId),
      name: Value(safeName),
      identityPrivacy: Value(identityPrivacy),
      role: Value(role),
      battingStyle: Value(battingStyle),
      bowlingStyle: Value(bowlingStyle),
      jerseyNumber: Value(isCloudEligible ? normalizedJersey : null),
      phone: Value(
          isCloudEligible ? PhoneNumberUtil.normalizeOptional(phone) : null),
      isWicketKeeper: Value(isWicketKeeper),
      createdAt: Value(DateTime.now().millisecondsSinceEpoch),
    ));
    if (addToPermanentTeam) {
      await _db.addPlayerToTeam(teamId, playerId);
    }
    if (!isCloudEligible) await _db.markMatchPrivacyLocalOnly(matchId);

    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}

    if (fbUser != null && _syncManager != null && isCloudEligible) {
      final profileId = await SupabaseService.resolveCurrentProfileId();
      final playerPayloadJson = jsonEncode({
        'id': playerId,
        'display_name': name.trim(),
        'phone_normalized': PhoneNumberUtil.normalizeOptional(phone),
        'identity_privacy': identityPrivacy,
        'role': role,
        'batting_style': battingStyle,
        'bowling_style': bowlingStyle,
        'jersey_number': normalizedJersey,
        'created_by_profile_id': profileId,
      });

      _syncManager!.enqueueOperation(
        entityType: 'player',
        entityId: playerId,
        operation: 'create',
        matchId: '',
        payloadJson: playerPayloadJson,
      );

      if (addToPermanentTeam) {
        final teamPlayerPayloadJson = jsonEncode({
          'team_id': teamId,
          'player_id': playerId,
          'role_in_team': role,
          'is_captain': false,
          'is_active': true,
        });

        _syncManager!.enqueueOperation(
          entityType: 'team_player',
          entityId: '${teamId}_$playerId',
          operation: 'create',
          matchId: '',
          payloadJson: teamPlayerPayloadJson,
          dependencyEntityType: 'player',
          dependencyEntityId: playerId,
        );
      }
    }

    return playerId;
  }

  Future<void> updatePlayer({
    String? teamId,
    required String playerId,
    required String name,
    required String role,
    required String battingStyle,
    required String bowlingStyle,
    String? jerseyNumber,
    String? phone,
    bool isCaptain = false,
    bool isWicketKeeper = false,
    required String identityPrivacy,
  }) async {
    final existingPlayer = await _db.getPlayerById(playerId);
    final isRegistered = existingPlayer != null &&
        existingPlayer.phone != null &&
        existingPlayer.phone!.isNotEmpty;

    final isCloudEligible =
        PlayerIdentityPrivacy.isCloudEligible(identityPrivacy);
    final isKnownMinor = PlayerIdentityPrivacy.isKnownMinor(identityPrivacy);
    if (isRegistered && isCloudEligible && existingPlayer.name != name.trim()) {
      throw StateError(
          'Canonical registered player name is permanent and cannot be modified.');
    }

    final finalName = isRegistered ? existingPlayer.name : name.trim();

    await _db.updatePlayer(PlayersTableCompanion(
      id: Value(playerId),
      name: Value(isCloudEligible
          ? finalName
          : isKnownMinor
              ? PlayerIdentityPrivacy.localLabel(
                  DateTime.now().microsecondsSinceEpoch % 100000)
              : (existingPlayer?.name ??
                  PlayerIdentityPrivacy.localLabel(
                      DateTime.now().microsecondsSinceEpoch % 100000))),
      identityPrivacy: Value(identityPrivacy),
      role: Value(role),
      battingStyle: Value(battingStyle),
      bowlingStyle: Value(bowlingStyle),
      jerseyNumber: Value(isCloudEligible
          ? jerseyNumber?.trim()
          : isKnownMinor
              ? null
              : existingPlayer?.jerseyNumber),
      phone: Value(isCloudEligible
          ? (phone?.trim() ?? existingPlayer?.phone)
          : isKnownMinor
              ? null
              : existingPlayer?.phone),
      isCaptain: Value(isCaptain),
      isWicketKeeper: Value(isWicketKeeper),
      createdAt: Value(
          existingPlayer?.createdAt ?? DateTime.now().millisecondsSinceEpoch),
    ));
    if (isCaptain) {
      if (teamId == null) {
        throw ArgumentError('A team is required when assigning a captain.');
      }
      await _db.setDefaultCaptain(teamId, playerId);
    }
  }

  Future<void> setDefaultCaptain(String teamId, String playerId) =>
      _db.setDefaultCaptain(teamId, playerId);

  Future<void> removePlayerFromTeam(String teamId, String playerId) =>
      _db.archivePlayerFromTeam(teamId, playerId);

  Future<void> restorePlayerToTeam(String teamId, String playerId) =>
      _db.restorePlayerToTeam(teamId, playerId);

  Future<List<PlayersTableData>> getRemovedTeamPlayers(String teamId) =>
      _db.getRemovedTeamPlayers(teamId);

  Future<List<PlayersTableData>> getTeamPlayers(String teamId) =>
      _db.getTeamPlayers(teamId);
}
