import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_notifier.dart';
import '../../core/auth/auth_state.dart';
import '../../core/services/push_notification_service.dart';
import '../../data/cloud/models/cloud_notification.dart';
import '../../data/cloud/models/notification_preferences.dart';
import '../../data/cloud/repositories/notification_repository.dart';

enum NotificationFilter {
  all,
  unread,
  teams,
  matches;

  String get label {
    switch (this) {
      case NotificationFilter.all:
        return 'All';
      case NotificationFilter.unread:
        return 'Unread';
      case NotificationFilter.teams:
        return 'Teams';
      case NotificationFilter.matches:
        return 'Matches';
    }
  }
}

class NotificationState {
  final bool isLoading;
  final List<CloudNotification> notifications;
  final int unreadCount;
  final NotificationFilter activeFilter;
  final String? errorMessage;

  const NotificationState({
    this.isLoading = false,
    this.notifications = const [],
    this.unreadCount = 0,
    this.activeFilter = NotificationFilter.all,
    this.errorMessage,
  });

  NotificationState copyWith({
    bool? isLoading,
    List<CloudNotification>? notifications,
    int? unreadCount,
    NotificationFilter? activeFilter,
    String? errorMessage,
  }) {
    return NotificationState(
      isLoading: isLoading ?? this.isLoading,
      notifications: notifications ?? this.notifications,
      unreadCount: unreadCount ?? this.unreadCount,
      activeFilter: activeFilter ?? this.activeFilter,
      errorMessage: errorMessage,
    );
  }

  List<CloudNotification> get filteredNotifications {
    switch (activeFilter) {
      case NotificationFilter.all:
        return notifications;
      case NotificationFilter.unread:
        return notifications.where((n) => !n.isRead).toList();
      case NotificationFilter.teams:
        return notifications
            .where((n) => n.notificationType == NotificationType.teamPlayerAdded)
            .toList();
      case NotificationFilter.matches:
        return notifications
            .where((n) =>
                n.notificationType == NotificationType.matchCompleted ||
                n.notificationType == NotificationType.matchReminder)
            .toList();
    }
  }
}

final notificationNotifierProvider =
    StateNotifierProvider<NotificationNotifier, NotificationState>((ref) {
  // Reset the feed when authentication finishes or the active account changes.
  ref.watch(authNotifierProvider.select((auth) => (auth.mode, auth.user?.id)));
  final repo = ref.watch(notificationRepositoryProvider);
  final pushService = ref.watch(pushNotificationServiceProvider);
  return NotificationNotifier(repo: repo, pushService: pushService, ref: ref);
});

final unreadNotificationCountProvider = Provider<int>((ref) {
  final state = ref.watch(notificationNotifierProvider);
  return state.unreadCount;
});

class NotificationNotifier extends StateNotifier<NotificationState> {
  final NotificationRepository _repo;
  final PushNotificationService _pushService;
  final Ref _ref;
  StreamSubscription<CloudNotification>? _pushSubscription;
  Future<void>? _activeLoad;

  NotificationNotifier({
    required NotificationRepository repo,
    required PushNotificationService pushService,
    required Ref ref,
  })  : _repo = repo,
        _pushService = pushService,
        _ref = ref,
        super(const NotificationState()) {
    _listenToLiveNotifications();
    loadNotifications();
  }

  void _listenToLiveNotifications() {
    _pushSubscription =
        _pushService.onNotificationReceived.listen((notification) {
      if (_ref.read(authNotifierProvider).mode != AuthMode.authenticated) return;
      if (state.notifications.any((item) => item.id == notification.id)) return;
      // Prepend live incoming notification
      final updatedList = [notification, ...state.notifications];
      state = state.copyWith(
        notifications: updatedList,
        unreadCount: state.unreadCount + 1,
      );
    });
  }

  Future<void> loadNotifications() =>
      _activeLoad ??= _loadNotifications().whenComplete(() => _activeLoad = null);

  Future<void> _loadNotifications() async {
    final authState = _ref.read(authNotifierProvider);
    if (authState.mode != AuthMode.authenticated) {
      // In guest or unauthenticated mode, keep empty state safely
      state = const NotificationState(isLoading: false);
      return;
    }

    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final list = await _repo.getNotifications();
      if (!mounted) return;
      final unread = await _repo.getUnreadCount();
      if (!mounted) return;
      state = state.copyWith(
        isLoading: false,
        notifications: list,
        unreadCount: unread,
      );
    } catch (e) {
      if (!mounted) return;
      debugPrint('[TurfScore:NotificationNotifier] Error loading notifications: $e');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to load notifications.',
      );
    }
  }

  void setFilter(NotificationFilter filter) {
    state = state.copyWith(activeFilter: filter);
  }

  Future<void> markAsRead(String notificationId) async {
    final index = state.notifications.indexWhere((n) => n.id == notificationId);
    if (index == -1) return;

    final target = state.notifications[index];
    if (target.isRead) return;

    // Optimistic update
    final updatedList = List<CloudNotification>.from(state.notifications);
    updatedList[index] = target.copyWith(isRead: true, readAt: DateTime.now());
    final newUnreadCount = (state.unreadCount - 1).clamp(0, 999);

    state = state.copyWith(
      notifications: updatedList,
      unreadCount: newUnreadCount,
    );

    await _repo.markAsRead(notificationId);
  }

  Future<void> markAllAsRead() async {
    if (state.unreadCount == 0) return;

    // Optimistic update
    final updatedList = state.notifications.map((n) {
      return n.copyWith(isRead: true, readAt: DateTime.now());
    }).toList();

    state = state.copyWith(
      notifications: updatedList,
      unreadCount: 0,
    );

    await _repo.markAllAsRead();
  }

  Future<void> refresh() async {
    await loadNotifications();
  }

  @override
  void dispose() {
    _pushSubscription?.cancel();
    super.dispose();
  }
}

