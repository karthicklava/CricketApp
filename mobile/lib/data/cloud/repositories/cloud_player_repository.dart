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

  /// Searches for a registered TurfScore player by verified phone number via secure RPC or direct query fallback.
  Future<Map<String, dynamic>?> findRegisteredPlayerByPhone(String phone) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudPlayerRepo] Supabase client offline.');
      return null;
    }

    final trimmedPhone = phone.trim();
    final normalizedPhone = PhoneNumberUtil.normalize(trimmedPhone);
    final rawDigits = trimmedPhone.replaceAll(RegExp(r'\D'), '');
    final tenDigitSuffix = rawDigits.length >= 10
        ? rawDigits.substring(rawDigits.length - 10)
        : rawDigits;

    // 1. Try secure RPC first
    try {
      final response = await _client!.rpc('find_registered_player_by_phone_rpc', params: {
        'p_phone_normalized': trimmedPhone,
      });
      if (response != null) {
        final map = Map<String, dynamic>.from(response as Map);
        if (map['found'] == true) {
          return map;
        }
      }
    } catch (e) {
      debugPrint('[TurfScore:CloudPlayerRepo] RPC search failed (or function not deployed), attempting direct query fallback: $e');
    }

    // 2. Fallback: Direct table query on players table
    try {
      final playerQuery = _client!
          .from('players')
          .select()
          .not('claimed_by_profile_id', 'is', null)
          .filter('deleted_at', 'is', null);

      dynamic playerRes;
      if (normalizedPhone.isNotEmpty && tenDigitSuffix.isNotEmpty) {
        playerRes = await playerQuery
            .or('phone_normalized.eq.$normalizedPhone,phone_normalized.ilike.%$tenDigitSuffix')
            .order('updated_at', ascending: false)
            .limit(1)
            .maybeSingle();
      }

      if (playerRes != null) {
        final p = Map<String, dynamic>.from(playerRes as Map);
        return {
          'found': true,
          'player_id': p['id'],
          'name': p['display_name'],
          'role': p['role'] ?? 'allRounder',
          'batting_style': p['batting_style'] ?? 'rightHanded',
          'bowling_style': p['bowling_style'] ?? 'notSet',
          'jersey_number': p['jersey_number'],
          'phone': p['phone_normalized'] ?? normalizedPhone,
        };
      }
    } catch (e) {
      debugPrint('[TurfScore:CloudPlayerRepo] Fallback players query error: $e');
    }

    // 3. Fallback: Search profiles table and link to canonical player
    try {
      final profileQuery = _client!
          .from('profiles')
          .select()
          .filter('deleted_at', 'is', null);

      dynamic profileRes;
      if (normalizedPhone.isNotEmpty && tenDigitSuffix.isNotEmpty) {
        profileRes = await profileQuery
            .or('phone_number.eq.$normalizedPhone,phone_number.ilike.%$tenDigitSuffix')
            .order('updated_at', ascending: false)
            .limit(1)
            .maybeSingle();
      }

      if (profileRes != null) {
        final prof = Map<String, dynamic>.from(profileRes as Map);
        final profileId = prof['id'] as String;

        final canonicalPlayerRes = await _client!
            .from('players')
            .select()
            .eq('claimed_by_profile_id', profileId)
            .filter('deleted_at', 'is', null)
            .maybeSingle();

        if (canonicalPlayerRes != null) {
          final cp = Map<String, dynamic>.from(canonicalPlayerRes as Map);
          return {
            'found': true,
            'player_id': cp['id'],
            'name': cp['display_name'] ?? prof['display_name'],
            'role': cp['role'] ?? 'allRounder',
            'batting_style': cp['batting_style'] ?? 'rightHanded',
            'bowling_style': cp['bowling_style'] ?? 'notSet',
            'jersey_number': cp['jersey_number'],
            'phone': cp['phone_normalized'] ?? prof['phone_number'] ?? normalizedPhone,
          };
        }

        return {
          'found': true,
          'player_id': null,
          'profile_id': profileId,
          'name': prof['display_name'] ?? 'TurfScore Player',
          'role': 'allRounder',
          'batting_style': 'rightHanded',
          'bowling_style': 'notSet',
          'jersey_number': null,
          'phone': prof['phone_number'] ?? normalizedPhone,
        };
      }
    } catch (e) {
      debugPrint('[TurfScore:CloudPlayerRepo] Fallback profiles query error: $e');
    }

    return null;
  }
}
