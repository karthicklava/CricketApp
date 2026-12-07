import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';
import '../../../core/utils/phone_number_util.dart';

class CloudIdentityResult {
  final String profileId;
  final String playerId;
  final String firebaseUid;
  final String phoneNormalized;
  final bool isClaimed;
  final String? conflictError;

  const CloudIdentityResult({
    required this.profileId,
    required this.playerId,
    required this.firebaseUid,
    required this.phoneNormalized,
    this.isClaimed = false,
    this.conflictError,
  });

  bool get hasConflict => conflictError != null && conflictError!.isNotEmpty;

  factory CloudIdentityResult.fromJson(Map<String, dynamic> json) {
    return CloudIdentityResult(
      profileId: json['profile_id'] as String? ?? '',
      playerId: json['player_id'] as String? ?? '',
      firebaseUid: json['firebase_uid'] as String? ?? '',
      phoneNormalized: json['phone_normalized'] as String? ?? '',
      isClaimed: json['is_claimed'] as bool? ?? false,
      conflictError: json['conflict_error'] as String?,
    );
  }
}

class CloudIdentityRepository {
  final SupabaseClient? _client;

  CloudIdentityRepository({SupabaseClient? client})
      : _client = client ?? SupabaseService.client;

  bool get isAvailable => _client != null && SupabaseService.isInitialized;

  /// Returns whether the signed-in profile already has its canonical player.
  /// `null` means the check could not be completed, so callers should retry
  /// later instead of creating identity data based on an uncertain read.
  Future<bool?> hasCanonicalPlayer(String profileId) async {
    if (!isAvailable) return null;
    try {
      final player = await _client!
          .from('players')
          .select('id')
          .eq('claimed_by_profile_id', profileId)
          .filter('deleted_at', 'is', null)
          .limit(1)
          .maybeSingle();
      return player != null;
    } catch (error) {
      debugPrint(
          '[TurfScore:CloudIdentityRepo] Canonical player check unavailable: ${error.runtimeType}');
      return null;
    }
  }

  /// Synchronizes identity and claims historical player records via atomic RPC.
  Future<CloudIdentityResult?> syncUserIdentity({
    String? firebaseUid,
    required String? rawPhone,
    String? displayName,
  }) async {
    final normalizedPhone = PhoneNumberUtil.normalize(rawPhone);
    if (normalizedPhone.isEmpty) {
      debugPrint(
          '[TurfScore:CloudIdentityRepo] Warning: Invalid or empty phone number.');
      return null;
    }

    if (!isAvailable) {
      debugPrint(
          '[TurfScore:CloudIdentityRepo] Supabase client offline. Skipping identity sync.');
      return null;
    }

    try {
      debugPrint('[TurfScore][ORDER] step=7 SyncIdentityStarted');

      final response = await _client!.rpc(
        'sync_user_identity_rpc',
        params: {
          'p_phone_normalized': normalizedPhone,
          'p_display_name': displayName,
        },
      );

      if (response == null) return null;
      final map = Map<String, dynamic>.from(response as Map);
      return CloudIdentityResult.fromJson(map);
    } catch (e, stack) {
      debugPrint(
          '[TurfScore:CloudIdentityRepo] Error during syncUserIdentity: $e\n$stack');
      return null;
    }
  }

  /// Searches for canonical player by normalized phone number.
  Future<Map<String, dynamic>?> findPlayerByPhone(String rawPhone) async {
    final normalized = PhoneNumberUtil.normalize(rawPhone);
    if (normalized.isEmpty || !isAvailable) return null;

    try {
      final response = await _client!
          .from('players')
          .select()
          .eq('phone_normalized', normalized)
          .maybeSingle();
      return response;
    } catch (e) {
      debugPrint(
          '[TurfScore:CloudIdentityRepo] Search player by phone warning: $e');
      return null;
    }
  }
}
