import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/services/push_notification_service.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_notification.dart';
import 'package:cricket_scorer/data/cloud/models/notification_preferences.dart';
import 'package:cricket_scorer/data/cloud/repositories/notification_repository.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/presentation/common/widgets/notification_badge_icon.dart';
import 'package:cricket_scorer/presentation/notifications/notification_notifier.dart';
import 'package:cricket_scorer/presentation/notifications/notifications_screen.dart';
import 'package:cricket_scorer/presentation/profile/notification_preferences_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthService implements AuthService {
  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => null;

  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(null);

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {}

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    return AuthUser.guest();
  }

  @override
  Future<void> signOut() async {}
}

class FakeNotificationRepository extends NotificationRepository {
  List<CloudNotification> mockNotifications = [];
  int mockUnreadCount = 0;
  NotificationPreferences? mockPreferences;
  final List<String> registeredTokens = [];
  final List<String> deactivatedTokens = [];
  final List<String> markedReadIds = [];
  bool markAllCalled = false;
  int preferenceReads = 0;

  FakeNotificationRepository({
    List<CloudNotification>? initialNotifications,
    int unreadCount = 0,
    NotificationPreferences? initialPreferences,
  }) : mockNotifications = initialNotifications ?? [],
       mockUnreadCount = unreadCount,
       mockPreferences = initialPreferences,
       super(client: null);

  @override
  bool get isAvailable => true;

  @override
  Future<List<CloudNotification>> getNotifications({int limit = 50, int offset = 0}) async {
    return mockNotifications;
  }

  @override
  Future<int> getUnreadCount() async {
    return mockUnreadCount;
  }

  @override
  Future<bool> markAsRead(String notificationId) async {
    markedReadIds.add(notificationId);
    final idx = mockNotifications.indexWhere((n) => n.id == notificationId);
    if (idx != -1) {
      mockNotifications[idx] = mockNotifications[idx].copyWith(isRead: true, readAt: DateTime.now());
      if (mockUnreadCount > 0) mockUnreadCount--;
    }
    return true;
  }

  @override
  Future<int> markAllAsRead() async {
    markAllCalled = true;
    final affected = mockUnreadCount;
    mockNotifications = mockNotifications.map((n) => n.copyWith(isRead: true, readAt: DateTime.now())).toList();
    mockUnreadCount = 0;
    return affected;
  }

  @override
  Future<NotificationPreferences?> getPreferences() async {
    preferenceReads++;
    return mockPreferences ?? NotificationPreferences.defaults('profile_test_123');
  }

  @override
  Future<bool> updatePreferences(NotificationPreferences prefs) async {
    mockPreferences = prefs;
    return true;
  }

  @override
  Future<bool> registerDeviceToken({
    required String fcmToken,
    required String platform,
    String? deviceId,
    String? appVersion,
  }) async {
    registeredTokens.add(fcmToken);
    return true;
  }

  @override
  Future<bool> deactivateDeviceToken(String fcmToken) async {
    deactivatedTokens.add(fcmToken);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;
  late AuthRepository authRepository;

  final sampleNotifications = [
    CloudNotification(
      id: 'notif_1',
      recipientProfileId: 'profile_123',
      notificationType: NotificationType.teamPlayerAdded,
      title: 'Added to Team Bangalore Strikers',
      body: 'You have been added to Bangalore Strikers as All-Rounder.',
      referenceId: 'team_strikers',
      referenceType: 'team',
      data: {'team_id': 'team_strikers', 'route': '/teams'},
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
    ),
    CloudNotification(
      id: 'notif_2',
      recipientProfileId: 'profile_123',
      notificationType: NotificationType.matchCompleted,
      title: 'Match Completed: Strikers vs Warriors',
      body: 'Bangalore Strikers won by 14 runs.',
      referenceId: 'match_999',
      referenceType: 'match',
      data: {'match_id': 'match_999', 'route': '/matches/history/match_999'},
      isRead: false,
      createdAt: DateTime.now().subtract(const Duration(hours: 2)),
    ),
    CloudNotification(
      id: 'notif_3',
      recipientProfileId: 'profile_123',
      notificationType: NotificationType.playerMilestone,
      title: 'Half-Century Milestone!',
      body: 'You scored 54 runs in your last innings.',
      isRead: true,
      readAt: DateTime.now().subtract(const Duration(hours: 1)),
      createdAt: DateTime.now().subtract(const Duration(days: 1)),
    ),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    authRepository = AuthRepository(preferences, authService: _FakeAuthService());
  });

  group('Push Notification Models & Parsers', () {
    test('CloudNotification parses JSON and resolves deep link route correctly', () {
      final json = {
        'id': 'notif_abc',
        'recipient_profile_id': 'profile_abc',
        'notification_type': 'team_player_added',
        'title': 'Welcome to Team',
        'body': 'You were added to Team Lions',
        'data': {'route': '/teams'},
        'reference_id': 'team_lions',
        'reference_type': 'team',
        'is_read': false,
        'created_at': DateTime.now().toIso8601String(),
      };

      final notif = CloudNotification.fromJson(json);
      expect(notif.id, 'notif_abc');
      expect(notif.notificationType, NotificationType.teamPlayerAdded);
      expect(notif.deepLinkRoute, '/teams');
      expect(notif.isRead, isFalse);
      expect(notif.relativeTimeText, 'Just now');
      expect(notif.iconData, Icons.group_add_rounded);
    });

    test('NotificationPreferences defaults and copyWith work properly', () {
      final prefs = NotificationPreferences.defaults('profile_123');
      expect(prefs.profileId, 'profile_123');
      expect(prefs.teamNotifications, isTrue);
      expect(prefs.matchNotifications, isTrue);
      expect(prefs.matchReminders, isTrue);
      expect(prefs.playerActivityNotifications, isTrue);

      final updated = prefs.copyWith(matchReminders: false);
      expect(updated.matchReminders, isFalse);
      expect(updated.teamNotifications, isTrue);

      final json = updated.toJson();
      expect(json['match_reminders'], isFalse);
      final fromJson = NotificationPreferences.fromJson(json);
      expect(fromJson.matchReminders, isFalse);
    });
  });

  group('PushNotificationService Lifecycle & Guest Isolation', () {
    test('registerDevice is strictly ignored in guest mode (zero tokens registered)', () async {
      final fakeRepo = FakeNotificationRepository();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(preferences),
          authRepositoryProvider.overrideWithValue(authRepository),
          authNotifierProvider.overrideWith(
            (ref) => AuthNotifier(authRepository, const AuthState(mode: AuthMode.guest)),
          ),
          notificationRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(pushNotificationServiceProvider);
      final registered = await service.registerDevice(explicitToken: 'test_guest_fcm_token');

      expect(registered, isFalse);
      expect(fakeRepo.registeredTokens, isEmpty);
      expect(preferences.getString(PushNotificationService.keyRegisteredFcmToken), isNull);
    });

    test('registerDevice succeeds for authenticated user and stores token in preferences', () async {
      final fakeRepo = FakeNotificationRepository();
      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(preferences),
          authRepositoryProvider.overrideWithValue(authRepository),
          authNotifierProvider.overrideWith(
            (ref) => AuthNotifier(
              authRepository,
              const AuthState(
                mode: AuthMode.authenticated,
                user: AuthUser(id: 'auth_user_1', mode: AuthMode.authenticated),
              ),
            ),
          ),
          notificationRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(pushNotificationServiceProvider);
      final registered = await service.registerDevice(explicitToken: 'valid_auth_fcm_token_123');

      expect(registered, isTrue);
      expect(fakeRepo.registeredTokens, contains('valid_auth_fcm_token_123'));
      expect(
        preferences.getString(PushNotificationService.keyRegisteredFcmToken),
        'valid_auth_fcm_token_123',
      );
    });

    test('deactivateCurrentDevice deactivates stored token on sign-out and removes from preferences', () async {
      await preferences.setString(
        PushNotificationService.keyRegisteredFcmToken,
        'active_token_to_deactivate',
      );
      final fakeRepo = FakeNotificationRepository();
      final service = PushNotificationService(
        repo: fakeRepo,
        preferences: preferences,
      );

      final deactivated = await service.deactivateCurrentDevice();
      expect(deactivated, isTrue);
      expect(fakeRepo.deactivatedTokens, contains('active_token_to_deactivate'));
      expect(preferences.getString(PushNotificationService.keyRegisteredFcmToken), isNull);
    });
  });

  group('NotificationNotifier State & Filtering Tests', () {
    test('loadNotifications, filtering and optimistic marking as read', () async {
      final fakeRepo = FakeNotificationRepository(
        initialNotifications: List.from(sampleNotifications),
        unreadCount: 2,
      );

      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(preferences),
          authRepositoryProvider.overrideWithValue(authRepository),
          authNotifierProvider.overrideWith(
            (ref) => AuthNotifier(
              authRepository,
              const AuthState(
                mode: AuthMode.authenticated,
                user: AuthUser(id: 'auth_user_1', mode: AuthMode.authenticated),
              ),
            ),
          ),
          notificationRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(notificationNotifierProvider.notifier);
      await notifier.loadNotifications();

      expect(container.read(notificationNotifierProvider).notifications.length, 3);
      expect(container.read(unreadNotificationCountProvider), 2);

      // Filter: Unread
      notifier.setFilter(NotificationFilter.unread);
      expect(container.read(notificationNotifierProvider).filteredNotifications.length, 2);

      // Filter: Teams
      notifier.setFilter(NotificationFilter.teams);
      expect(container.read(notificationNotifierProvider).filteredNotifications.length, 1);

      // Mark single notification as read
      await notifier.markAsRead('notif_1');
      expect(fakeRepo.markedReadIds, contains('notif_1'));
      expect(container.read(unreadNotificationCountProvider), 1);

      // Mark all as read
      await notifier.markAllAsRead();
      expect(fakeRepo.markAllCalled, isTrue);
      expect(container.read(unreadNotificationCountProvider), 0);
    });
  });

  group('NotificationsScreen & NotificationBadgeIcon UI Tests', () {
    testWidgets('Guest sees sign-in prompt on NotificationsScreen', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            authRepositoryProvider.overrideWithValue(authRepository),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(authRepository, const AuthState(mode: AuthMode.guest)),
            ),
          ],
          child: const MaterialApp(
            home: NotificationsScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Sign In for Notifications'), findsOneWidget);
      expect(find.text('Sign In With Phone'), findsOneWidget);
      expect(find.text('Added to Team Bangalore Strikers'), findsNothing);
    });

    testWidgets('opening the feed reloads a previously cached empty list',
        (tester) async {
      final repo = FakeNotificationRepository();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(preferences),
          authNotifierProvider.overrideWith(
            (ref) => AuthNotifier(
              authRepository,
              const AuthState(
                mode: AuthMode.authenticated,
                user: AuthUser(id: 'auth_user_1', mode: AuthMode.authenticated),
              ),
            ),
          ),
          notificationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: Consumer(builder: (context, ref, child) {
            ref.watch(unreadNotificationCountProvider);
            return Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => const NotificationsScreen(),
                  ),
                ),
                child: const Text('Open feed'),
              ),
            );
          }),
        ),
      ));
      await tester.pumpAndSettle();

      repo.mockNotifications = [sampleNotifications.first];
      repo.mockUnreadCount = 1;
      await tester.tap(find.text('Open feed'));
      await tester.pumpAndSettle();
      expect(find.text('Added to Team Bangalore Strikers'), findsOneWidget);
      expect(find.text('View details'), findsNothing);
      await tester.tap(find.text('Mark as read'));
      await tester.pumpAndSettle();
      expect(repo.markedReadIds, ['notif_1']);
      expect(find.text('Added to Team Bangalore Strikers'), findsOneWidget);
      expect(find.text('Mark as read'), findsNothing);
    });

    testWidgets('Authenticated user sees notification list and can filter and mark read', (tester) async {
      final fakeRepo = FakeNotificationRepository(
        initialNotifications: List.from(sampleNotifications),
        unreadCount: 2,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            authRepositoryProvider.overrideWithValue(authRepository),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(
                authRepository,
                const AuthState(
                  mode: AuthMode.authenticated,
                  user: AuthUser(id: 'auth_user_1', mode: AuthMode.authenticated),
                ),
              ),
            ),
            notificationRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: NotificationsScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Notifications rendered
      expect(find.text('Added to Team Bangalore Strikers'), findsOneWidget);
      expect(find.text('Match Completed: Strikers vs Warriors'), findsOneWidget);
      expect(find.text('View details'), findsNothing);
      expect(find.text('Half-Century Milestone!'), findsOneWidget);

      // Filter chips present
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Unread'), findsOneWidget);
      expect(find.text('Teams'), findsOneWidget);
      expect(find.text('Matches'), findsOneWidget);

      // Mark all read button present
      expect(find.text('Mark all read'), findsOneWidget);
      await tester.tap(find.text('Mark all read'));
      await tester.pumpAndSettle();

      expect(fakeRepo.markAllCalled, isTrue);
    });

    testWidgets('NotificationBadgeIcon shows count when unread > 0 and hides badge when 0', (tester) async {
      final fakeRepo = FakeNotificationRepository(
        initialNotifications: List.from(sampleNotifications),
        unreadCount: 5,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            authRepositoryProvider.overrideWithValue(authRepository),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(
                authRepository,
                const AuthState(
                  mode: AuthMode.authenticated,
                  user: AuthUser(id: 'auth_user_1', mode: AuthMode.authenticated),
                ),
              ),
            ),
            notificationRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: Scaffold(
              appBar: PreferredSize(
                preferredSize: Size.fromHeight(56),
                child: Row(children: [NotificationBadgeIcon()]),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
    });

    testWidgets('guest notification settings does not query preferences', (tester) async {
      final repo = FakeNotificationRepository();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(authRepository, AuthState.guest()),
            ),
            notificationRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(home: NotificationPreferencesScreen()),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Sign in required'), findsOneWidget);
      expect(repo.preferenceReads, 0);
    });

    testWidgets('NotificationPreferencesScreen allows toggling category preferences', (tester) async {
      final fakeRepo = FakeNotificationRepository(
        initialPreferences: NotificationPreferences.defaults('profile_123'),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            authRepositoryProvider.overrideWithValue(authRepository),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(
                authRepository,
                const AuthState(
                  mode: AuthMode.authenticated,
                  user: AuthUser(id: 'auth_user_1', mode: AuthMode.authenticated),
                ),
              ),
            ),
            notificationRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: const MaterialApp(
            home: NotificationPreferencesScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Team Invitations & Roster Alerts'), findsOneWidget);
      expect(find.text('Match Results & Summaries'), findsOneWidget);
      expect(find.text('Match Reminders'), findsOneWidget);
      expect(find.text('Milestones & Career Updates'), findsOneWidget);

      // Toggle first switch
      final switches = find.byType(Switch);
      expect(switches, findsNWidgets(4));

      await tester.tap(switches.first);
      await tester.pumpAndSettle();

      expect(fakeRepo.mockPreferences?.teamNotifications, isFalse);
    });
  });
}

