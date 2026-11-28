import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';
import '../models/cloud_team.dart';
import '../models/cloud_team_player.dart';

class CloudTeamRepository {
  final SupabaseClient? _client;

  CloudTeamRepository({SupabaseClient? client})
      : _client = client ?? SupabaseService.client;

  bool get isAvailable => _client != null && SupabaseService.isInitialized;

  /// Creates a new team in Supabase.
  Future<CloudTeam?> createTeam(CloudTeam team) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudTeamRepo] Supabase client offline. Skipping team creation.');
      return null;
    }
    try {
      final response = await _client!
          .from('teams')
          .insert(team.toJson())
          .select()
          .single();
      return CloudTeam.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudTeamRepo] Error creating team: $e\n$stack');
      return null;
    }
  }

  /// Adds a player to a team in the team_players junction table.
  Future<CloudTeamPlayer?> addPlayerToTeam(CloudTeamPlayer membership) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudTeamRepo] Supabase client offline. Skipping team member addition.');
      return null;
    }
    try {
      final response = await _client!
          .from('team_players')
          .insert(membership.toJson())
          .select()
          .single();
      return CloudTeamPlayer.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudTeamRepo] Error adding player to team: $e\n$stack');
      return null;
    }
  }

  /// Fetches team details by team ID.
  Future<CloudTeam?> getTeamById(String teamId) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudTeamRepo] Supabase client offline. Skipping team fetch.');
      return null;
    }
    try {
      final response = await _client!
          .from('teams')
          .select()
          .eq('id', teamId)
          .maybeSingle();
      if (response == null) return null;
      return CloudTeam.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudTeamRepo] Error fetching team ($teamId): $e\n$stack');
      return null;
    }
  }

  /// Fetches all team memberships for a given team ID.
  Future<List<CloudTeamPlayer>> getTeamRoster(String teamId) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudTeamRepo] Supabase client offline. Returning empty team roster.');
      return [];
    }
    try {
      final response = await _client!
          .from('team_players')
          .select()
          .eq('team_id', teamId);
      final list = response as List<dynamic>;
      return list.map((json) => CloudTeamPlayer.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudTeamRepo] Error fetching team roster ($teamId): $e\n$stack');
      return [];
    }
  }

  /// Fetches all team memberships for a given player ID (player belongs to multiple teams).
  Future<List<CloudTeamPlayer>> getTeamsForPlayer(String playerId) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudTeamRepo] Supabase client offline. Returning empty player teams list.');
      return [];
    }
    try {
      final response = await _client!
          .from('team_players')
          .select()
          .eq('player_id', playerId);
      final list = response as List<dynamic>;
      return list.map((json) => CloudTeamPlayer.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudTeamRepo] Error fetching teams for player ($playerId): $e\n$stack');
      return [];
    }
  }

  /// Sets or updates captain designation for a team member.
  Future<CloudTeamPlayer?> setTeamCaptain({
    required String teamId,
    required String playerId,
    required bool isCaptain,
  }) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudTeamRepo] Supabase client offline. Skipping captain update.');
      return null;
    }
    try {
      final response = await _client!
          .from('team_players')
          .update({'is_captain': isCaptain})
          .match({'team_id': teamId, 'player_id': playerId})
          .select()
          .single();
      return CloudTeamPlayer.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudTeamRepo] Error updating team captain: $e\n$stack');
      return null;
    }
  }
}
