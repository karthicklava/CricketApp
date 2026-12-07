import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/cloud/models/cloud_notification.dart';
import '../../data/cloud/repositories/notification_repository.dart';
import '../../main.dart';
import '../auth/auth_notifier.dart';
import '../auth/auth_state.dart';

/// Background message handler for FCM. Must be an entry-point top-level function.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  debugPrint('[TurfScore:FCM] Handling background message: ${message.messageId}');
}

final pushNotificationServiceProvider =
    Provider<PushNotificationService>((ref) {
  final repo = ref.watch(notificationRepositoryProvider);
  final prefs = ref.watch(sharedPrefsProvider);
  return PushNotificationService(repo: repo, preferences: prefs, ref: ref);
});

class PushNotificationService {
  static const String keyRegisteredFcmToken = 'turfscore_registered_fcm_token';
  static const String keyRegisteredFcmOwnerUid =
      'turfscore_registered_fcm_owner_uid';

  final NotificationRepository _repo;
  final SharedPreferences _preferences;
  final Ref? _ref;

  StreamSubscription<RemoteMessage>? _foregroundSubscription;
  StreamSubscription<RemoteMessage>? _messageOpenedAppSubscription;
  StreamSubscription<String>? _tokenRefreshSubscription;

  final _notificationStreamController =
      StreamController<CloudNotification>.broadcast();
  Stream<CloudNotification> get onNotificationReceived =>
      _notificationStreamController.stream;

  final _deepLinkRouteController = StreamController<String>.broadcast();
  Stream<String> get onDeepLinkOpened => _deepLinkRouteController.stream;

  PushNotificationService({
    required NotificationRepository repo,
    required SharedPreferences preferences,
    Ref? ref,
  })  : _repo = repo,
        _preferences = preferences,
        _ref = ref;

  /// Initializes FCM listeners and handlers without prompting for OS notification
  /// permissions on cold launch before explaining their purpose to the user.
  Future<void> initialize({bool requestPermissionOnInit = false}) async {
    if (Firebase.apps.isEmpty) {
      debugPrint(
          '[TurfScore:FCM] Firebase not initialized; skipping FCM listener setup.');
      return;
    }
    try {
      // Register background handler
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      final messaging = FirebaseMessaging.instance;
      if (requestPermissionOnInit) {
        final settings = await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          provisional: false,
        );
        debugPrint(
            '[TurfScore:FCM] Notification authorization status: ${settings.authorizationStatus}');
      }

      // Handle foreground messages
      _foregroundSubscription =
          FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        debugPrint('[TurfScore:FCM] Foreground message received: ${message.notification?.title}');
        final notif = _parseRemoteMessage(message);
        _notificationStreamController.add(notif);
      });

      // Handle message tap when app is opened from background
      _messageOpenedAppSubscription =
          FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        debugPrint('[TurfScore:FCM] App opened from notification tap: ${message.data}');
        final route = _extractDeepLinkRoute(message);
        if (route != null) {
          _deepLinkRouteController.add(route);
        }
      });

      // Handle initial notification if app was terminated
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        debugPrint('[TurfScore:FCM] App launched from terminated state via notification: ${initialMessage.data}');
        final route = _extractDeepLinkRoute(initialMessage);
        if (route != null) {
          _deepLinkRouteController.add(route);
        }
      }

      // Listen to token refresh events
      _tokenRefreshSubscription =
          messaging.onTokenRefresh.listen((String newToken) async {
        debugPrint('[TurfScore:FCM] Token refreshed: ${newToken.substring(0, 10)}...');
        await _handleTokenRefresh(newToken);
      });
    } catch (e) {
      debugPrint('[TurfScore:FCM] PushNotificationService initialization warning: $e');
    }
  }

  /// Returns current OS notification permission authorization status.
  Future<AuthorizationStatus> getPermissionStatus() async {
    if (Firebase.apps.isEmpty) return AuthorizationStatus.authorized;
    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      return settings.authorizationStatus;
    } catch (_) {
      return AuthorizationStatus.notDetermined;
    }
  }

  /// Requests notification permission after explaining its purpose to the user.
  Future<AuthorizationStatus> requestNotificationPermission() async {
    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      debugPrint(
          '[TurfScore:FCM] Notification authorization status: ${settings.authorizationStatus}');
      return settings.authorizationStatus;
    } catch (e) {
      debugPrint(
          '[TurfScore:FCM] Permission request unavailable: ${e.runtimeType}');
      return AuthorizationStatus.notDetermined;
    }
  }

  /// Registers the device token with Supabase for authenticated users.
  /// Strict Guest Isolation: Never registers or transmits tokens for guest or unauthenticated users.
  Future<bool> registerDevice({String? explicitToken}) async {
    final authState = _ref?.read(authNotifierProvider);
    final isAuthenticated = authState?.mode == AuthMode.authenticated;
    final uid = authState?.user?.id;

    if (!isAuthenticated || uid == null || uid.isEmpty) {
      debugPrint(
          '[TurfScore:FCM] User is in guest or unauthenticated mode. Device registration skipped.');
      return false;
    }

    try {
      if (await getPermissionStatus() != AuthorizationStatus.authorized ||
          _ref?.read(authNotifierProvider).user?.id != uid) return false;
      final token = explicitToken ?? await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) {
        debugPrint(
            '[TurfScore:FCM] Warning: FCM returned an empty device token.');
        return false;
      }

      final platformName = kIsWeb
          ? 'web'
          : Platform.isAndroid
              ? 'android'
              : Platform.isIOS
                  ? 'ios'
                  : 'unknown';

      final success = await _repo.registerDeviceToken(
        fcmToken: token,
        platform: platformName,
        appVersion: '1.0.0',
      );

      if (success) {
        await _preferences.setString(keyRegisteredFcmToken, token);
        await _preferences.setString(keyRegisteredFcmOwnerUid, uid);
        debugPrint(
            '[TurfScore:FCM] Successfully registered device token for profile.');
      }
      return success;
    } catch (e) {
      debugPrint('[TurfScore:FCM] Error registering device with FCM: $e');
      return false;
    }
  }

  /// Deactivates the registered FCM token on user sign-out or deletion.
  Future<bool> deactivateCurrentDevice() async {
    try {
      final registeredToken = _preferences.getString(keyRegisteredFcmToken);
      if (registeredToken == null || registeredToken.isEmpty) {
        await _preferences.remove(keyRegisteredFcmOwnerUid);
        return true;
      }

      debugPrint('[TurfScore:FCM] Deactivating device token on sign-out...');
      final success = await _repo.deactivateDeviceToken(registeredToken);
      await _preferences.remove(keyRegisteredFcmToken);
      await _preferences.remove(keyRegisteredFcmOwnerUid);
      return success;
    } catch (e) {
      debugPrint('[TurfScore:FCM] Error deactivating device token: $e');
      return false;
    }
  }

  Future<void> _handleTokenRefresh(String newToken) async {
    final authState = _ref?.read(authNotifierProvider);
    if (authState?.mode == AuthMode.authenticated) {
      await registerDevice(explicitToken: newToken);
    }
  }

  String? _extractDeepLinkRoute(RemoteMessage message) {
    if (message.data.containsKey('route') &&
        message.data['route'] is String &&
        (message.data['route'] as String).isNotEmpty) {
      return message.data['route'] as String;
    }
    if (message.data['reference_type'] == 'team') {
      return '/teams';
    }
    if (message.data['reference_type'] == 'match' &&
        message.data['reference_id'] != null) {
      return '/matches/history/${message.data['reference_id']}';
    }
    return null;
  }

  CloudNotification _parseRemoteMessage(RemoteMessage message) {
    final data = Map<String, dynamic>.from(message.data);
    final title = message.notification?.title ?? data['title'] ?? 'TurfScore';
    final body = message.notification?.body ?? data['body'] ?? '';

    return CloudNotification(
      id: message.messageId ?? DateTime.now().millisecondsSinceEpoch.toString(),
      recipientProfileId: data['recipient_profile_id'] ?? '',
      notificationType:
          NotificationType.fromString(data['notification_type'] as String?),
      title: title,
      body: body,
      data: data,
      referenceId: data['reference_id'] as String?,
      referenceType: data['reference_type'] as String?,
      createdAt: message.sentTime ?? DateTime.now(),
    );
  }

  void dispose() {
    _foregroundSubscription?.cancel();
    _messageOpenedAppSubscription?.cancel();
    _tokenRefreshSubscription?.cancel();
    _notificationStreamController.close();
    _deepLinkRouteController.close();
  }
}

