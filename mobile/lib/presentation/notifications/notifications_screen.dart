import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_notifier.dart';
import '../../core/services/push_notification_service.dart';
import '../../core/theme.dart';
import '../../data/cloud/models/cloud_notification.dart';
import '../common/widgets/sports_ui.dart';
import 'notification_notifier.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _showPermissionBanner = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !ref.read(authNotifierProvider).isAuthenticated) return;
      ref.read(notificationNotifierProvider.notifier).refresh();
      try {
        final status = await ref
            .read(pushNotificationServiceProvider)
            .getPermissionStatus();
        if (mounted && status == AuthorizationStatus.notDetermined) {
          setState(() => _showPermissionBanner = true);
        }
      } catch (_) {}
    });
  }

  Future<void> _enablePushAlerts() async {
    final pushService = ref.read(pushNotificationServiceProvider);
    final status = await pushService.requestNotificationPermission();
    if (!mounted) return;
    setState(() => _showPermissionBanner = false);
    if (status == AuthorizationStatus.authorized ||
        status == AuthorizationStatus.provisional) {
      await pushService.registerDevice();
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);
    final isAuthenticated = authState.isAuthenticated;
    final notifState = ref.watch(notificationNotifierProvider);
    final notifier = ref.read(notificationNotifierProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (isAuthenticated && notifState.unreadCount > 0)
            TextButton.icon(
              onPressed: () => notifier.markAllAsRead(),
              icon: const Icon(Icons.done_all_rounded, size: 18),
              label: const Text(
                'Mark all read',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          IconButton(
            tooltip: 'Notification Settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => context.push('/profile/notifications/preferences'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: !isAuthenticated
          ? _GuestNotificationPlaceholder()
          : RefreshIndicator(
              onRefresh: () => notifier.refresh(),
              child: Column(
                children: [
                  if (_showPermissionBanner)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.primaryTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.notifications_active_outlined,
                              color: AppColors.primary),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Enable alerts to know when you are added to a team or a match finishes.',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          TextButton(
                            onPressed: _enablePushAlerts,
                            child: const Text('Enable'),
                          ),
                        ],
                      ),
                    ),
                  // Filter Chips Bar
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    color: Colors.white,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: NotificationFilter.values.map((filter) {
                          final isSelected = notifState.activeFilter == filter;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(filter.label),
                              selected: isSelected,
                              selectedColor:
                                  AppColors.primary.withOpacity(0.18),
                              side: BorderSide(
                                color: isSelected
                                    ? AppColors.primary
                                    : Colors.grey.shade300,
                              ),
                              onSelected: (_) => notifier.setFilter(filter),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const Divider(height: 1, thickness: 1),

                  // Content Area
                  Expanded(
                    child: notifState.isLoading
                        ? const Center(child: CircularProgressIndicator())
                        : notifState.filteredNotifications.isEmpty
                            ? CustomScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                slivers: [
                                  SliverFillRemaining(
                                    hasScrollBody: false,
                                    child: _EmptyNotificationsView(
                                      filter: notifState.activeFilter,
                                    ),
                                  ),
                                ],
                              )
                            : ListView.separated(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 12),
                                itemCount:
                                    notifState.filteredNotifications.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 10),
                                itemBuilder: (context, index) {
                                  final item =
                                      notifState.filteredNotifications[index];
                                  return _NotificationCard(
                                    notification: item,
                                    onTap: item.isRead
                                        ? null
                                        : () => notifier.markAsRead(item.id),
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  final CloudNotification notification;
  final VoidCallback? onTap;

  const _NotificationCard({
    required this.notification,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isUnread = !notification.isRead;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isUnread ? const Color(0xFFF0FDF4) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isUnread
                ? const Color(0xFF86EFAC)
                : Colors.grey.shade200,
            width: isUnread ? 1.5 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.03),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Colored Notification Icon Circle
            CircleAvatar(
              radius: 20,
              backgroundColor: notification.iconColor.withOpacity(0.14),
              child: Icon(
                notification.iconData,
                color: notification.iconColor,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),

            // Notification Text Info
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          notification.title,
                          style: TextStyle(
                            fontWeight: isUnread
                                ? FontWeight.bold
                                : FontWeight.w600,
                            fontSize: 14,
                            color: Colors.black87,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        notification.relativeTimeText,
                        style: TextStyle(
                          fontSize: 11,
                          color: isUnread
                              ? AppColors.primary
                              : AppColors.textSecondary,
                          fontWeight:
                              isUnread ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    notification.body,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Colors.black87,
                      height: 1.3,
                    ),
                  ),
                  if (isUnread) ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Mark as read',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: notification.iconColor,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.done_rounded,
                          size: 12,
                          color: notification.iconColor,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // Unread Dot Indicator
            if (isUnread) ...[
              const SizedBox(width: 8),
              Container(
                margin: const EdgeInsets.only(top: 4),
                width: 9,
                height: 9,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF16A34A),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyNotificationsView extends StatelessWidget {
  final NotificationFilter filter;

  const _EmptyNotificationsView({required this.filter});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 40,
              backgroundColor: Colors.grey.shade100,
              child: const Icon(
                Icons.notifications_none_rounded,
                size: 40,
                color: Colors.grey,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              filter == NotificationFilter.unread
                  ? 'All caught up!'
                  : 'No notifications yet',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              filter == NotificationFilter.unread
                  ? 'You have read all your notifications.'
                  : 'When team additions or match events happen, you\'ll receive updates here.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuestNotificationPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 44,
              backgroundColor: Colors.amber.shade100,
              child: Icon(
                Icons.lock_outline_rounded,
                size: 44,
                color: Colors.amber.shade800,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Sign In for Notifications',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Push notifications and team alerts are reserved for verified TurfScore accounts. Sign in to stay updated on your teams and matches.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => context.push('/auth/phone'),
              icon: const Icon(Icons.phone_android_rounded),
              label: const Text('Sign In With Phone'),
            ),
          ],
        ),
      ),
    );
  }
}

