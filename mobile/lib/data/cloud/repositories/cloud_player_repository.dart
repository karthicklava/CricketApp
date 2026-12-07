import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';
import '../../../core/utils/phone_number_util.dart';
import '../models/cloud_player.dart';

class CloudPlayerRepository {
  final SupabaseClient? _client;

  CloudPlayerRepository({SupabaseClient? client})
      : _client = client ?? SupabaseService.client;

  bool get isAvailable => _client != null && SupabaseService.isInitialized;

  /// Creates a new player record in Supabase (independent from registered users).
  Future<CloudPlayer?> createPlayer(CloudPlayer player) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudPlayerRepo] Supabase client offline. Skipping player creation.');
      return null;
    }
    try {
      final response = await _client!
          .from('players')
          .insert(player.toJson())
          .select()
          .single();
      return CloudPlayer.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudPlayerRepo] Error creating player: $e\n$stack');
      return null;
    }
  }

  /// Fetches a player by ID.
  Future<CloudPlayer?> getPlayerById(String id) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudPlayerRepo] Supabase client offline. Skipping player fetch.');
      return null;
    }
    try {
      final response = await _client!
          .from('players')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (response == null) return null;
      return CloudPlayer.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudPlayerRepo] Error fetching player ($id): $e\n$stack');
      return null;
    }
  }

  /// Fetches players created by or owned by a user.
  Future<List<CloudPlayer>> getPlayersForUser(String userId) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudPlayerRepo] Supabase client offline. Returning empty player list.');
      return [];
    }
    try {
      final response = await _client!
          .from('players')
          .select()
          .or('created_by_user_id.eq.$userId,owner_user_id.eq.$userId');
      final list = response as List<dynamic>;
      return list.map((json) => CloudPlayer.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudPlayerRepo] Error fetching players for user ($userId): $e\n$stack');
      return [];
    }
  }

  /// Links/claims an unclaimed player record to a registered user ID.
  Future<CloudPlayer?> claimPlayerAccount({
    required String playerId,
    required String userId,
  }) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudPlayerRepo] Supabase client offline. Skipping player claim.');
      return null;
    }
    try {
      final response = await _client!
          .from('players')
          .update({'owner_user_id': userId})
          .eq('id', playerId)
          .select()
          .single();
      return CloudPlayer.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudPlayerRepo] Error claiming player ($playerId): $e\n$stack');
      return null;
    }
  }

  /// Only the authenticated directory may identify registered players.
  Future<Map<String, dynamic>?> findRegisteredPlayerByPhone(String phone) async {
    if (!isAvailable) throw StateError('Directory unavailable');
    final normalized = PhoneNumberUtil.normalize(phone);
    if (normalized.isEmpty) return null;
    final response = await _client!.rpc('find_registered_player_by_phone_rpc',
        params: {'p_phone_normalized': normalized});
    if (response is! Map || response['found'] is! bool) {
      throw StateError('Invalid directory response');
    }
    return response['found'] == true ? Map<String, dynamic>.from(response) : null;
  }
}
