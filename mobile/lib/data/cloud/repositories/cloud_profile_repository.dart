import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/supabase_service.dart';
import '../models/cloud_profile.dart';

class CloudProfileRepository {
  final SupabaseClient? _client;

  CloudProfileRepository({SupabaseClient? client})
      : _client = client ?? SupabaseService.client;

  bool get isAvailable => _client != null && SupabaseService.isInitialized;

  /// Bootstraps or updates user profile in Supabase via secure RPC.
  Future<CloudProfile?> upsertProfile(CloudProfile profile) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudProfileRepo] Supabase client offline. Skipping profile bootstrap.');
      return null;
    }
    try {
      debugPrint('[TurfScore][ORDER] step=8 BootstrapProfileStarted');

      final response = await _client!.rpc('bootstrap_user_profile_rpc', params: {
        'p_display_name': profile.displayName,
      });
      if (response == null) return null;
      final map = Map<String, dynamic>.from(response as Map);
      return CloudProfile(
        id: map['profile_id'] as String? ?? profile.id,
        firebaseUid: map['firebase_uid'] as String? ?? profile.firebaseUid,
        phoneNormalized: map['phone_normalized'] as String? ?? profile.phoneNormalized,
        displayName: profile.displayName,
        createdAt: profile.createdAt,
        updatedAt: profile.updatedAt,
      );
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudProfileRepo] Error bootstrapping profile: $e\n$stack');
      return null;
    }
  }

  /// Fetches a user profile by user ID or Firebase UID.
  Future<CloudProfile?> getProfile(String userId) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:CloudProfileRepo] Supabase client offline. Skipping profile fetch.');
      return null;
    }
    try {
      final isUuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(userId);
      final column = isUuid ? 'id' : 'firebase_uid';
      final response = await _client!
          .from('profiles')
          .select()
          .eq(column, userId)
          .maybeSingle();
      if (response == null) return null;
      return CloudProfile.fromJson(response);
    } catch (e, stack) {
      debugPrint('[TurfScore:CloudProfileRepo] Error fetching profile ($userId): $e\n$stack');
      return null;
    }
  }
}
