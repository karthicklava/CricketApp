import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/supabase_service.dart';
import '../models/cloud_notification.dart';
import '../models/notification_preferences.dart';

final notificationRepositoryProvider =
    Provider<NotificationRepository>((ref) => NotificationRepository());

class NotificationRepository {
  final SupabaseClient? _client;

  NotificationRepository({SupabaseClient? client})
      : _client = client ?? SupabaseService.client;

  bool get isAvailable => _client != null && SupabaseService.isInitialized;

  /// Fetches paginated notification records for the current authenticated user.
  Future<List<CloudNotification>> getNotifications({
    int limit = 50,
    int offset = 0,
  }) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:NotificationRepo] Supabase client offline. Returning empty notifications list.');
      return const [];
    }

    try {
      final response = await _client!
          .from('notifications')
          .select()
          .order('created_at', ascending: false)
          .range(offset, offset + limit - 1);

      return (response as List)
          .map((item) =>
              CloudNotification.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();
    } catch (e, stack) {
      debugPrint('[TurfScore:NotificationRepo] Error fetching notifications: $e\n$stack');
      return const [];
    }
  }

  /// Retrieves the unread notification count via PostgreSQL RPC.
  Future<int> getUnreadCount() async {
    if (!isAvailable) return 0;

    try {
      final count = await _client!
          .rpc('get_unread_notification_count_rpc')
          .then((val) => val is int ? val : (int.tryParse('$val') ?? 0));
      return count;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error querying unread count: $e');
      return 0;
    }
  }

  /// Marks a specific notification as read.
  Future<bool> markAsRead(String notificationId) async {
    if (!isAvailable) return false;

    try {
      final res = await _client!.rpc('mark_notification_read_rpc', params: {
        'p_notification_id': notificationId,
        'p_mark_all': false,
      });
      debugPrint('[TurfScore:NotificationRepo] Marked notification $notificationId as read: $res');
      return true;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error marking notification as read: $e');
      return false;
    }
  }

  /// Marks all unread notifications as read.
  Future<int> markAllAsRead() async {
    if (!isAvailable) return 0;

    try {
      final res = await _client!.rpc('mark_notification_read_rpc', params: {
        'p_notification_id': null,
        'p_mark_all': true,
      });
      if (res is Map && res['affected_count'] is int) {
        return res['affected_count'] as int;
      }
      return 0;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error marking all notifications as read: $e');
      return 0;
    }
  }

  /// Fetches notification preferences for the current authenticated user.
  Future<NotificationPreferences?> getPreferences() async {
    if (!isAvailable) return null;

    try {
      final data = await _client!
          .from('notification_preferences')
          .select()
          .maybeSingle();

      if (data != null) {
        return NotificationPreferences.fromJson(Map<String, dynamic>.from(data));
      }
      return null;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error fetching notification preferences: $e');
      return null;
    }
  }

  /// Updates notification preferences for the current authenticated user.
  Future<bool> updatePreferences(NotificationPreferences prefs) async {
    if (!isAvailable) return false;

    try {
      await _client!.from('notification_preferences').upsert(
            prefs.toJson(),
            onConflict: 'profile_id',
          );
      return true;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error updating notification preferences: $e');
      return false;
    }
  }

  /// Registers an active FCM device token for push notification delivery.
  Future<bool> registerDeviceToken({
    required String fcmToken,
    required String platform,
    String? deviceId,
    String? appVersion,
  }) async {
    if (!isAvailable) {
      debugPrint('[TurfScore:NotificationRepo] Supabase offline. Cannot register device token.');
      return false;
    }

    try {
      final res = await _client!.rpc('register_device_token_rpc', params: {
        'p_fcm_token': fcmToken.trim(),
        'p_platform': platform,
        'p_device_id': deviceId,
        'p_app_version': appVersion,
      });
      debugPrint('[TurfScore:NotificationRepo] Device token registered: $res');
      return true;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error registering device token: $e');
      return false;
    }
  }

  /// Deactivates an FCM device token on sign-out or session end.
  Future<bool> deactivateDeviceToken(String fcmToken) async {
    if (!isAvailable) return false;

    try {
      final res = await _client!.rpc('deactivate_device_token_rpc', params: {
        'p_fcm_token': fcmToken.trim(),
      });
      debugPrint('[TurfScore:NotificationRepo] Deactivated device token: $res');
      return true;
    } catch (e) {
      debugPrint('[TurfScore:NotificationRepo] Error deactivating device token: $e');
      return false;
    }
  }
}
