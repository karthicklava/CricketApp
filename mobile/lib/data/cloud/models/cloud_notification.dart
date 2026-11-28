import 'package:flutter/material.dart';

enum NotificationType {
  teamPlayerAdded,
  matchCompleted,
  matchReminder,
  playerMilestone,
  systemAlert,
  unknown;

  static NotificationType fromString(String? value) {
    switch (value) {
      case 'team_player_added':
        return NotificationType.teamPlayerAdded;
      case 'match_completed':
        return NotificationType.matchCompleted;
      case 'match_reminder':
        return NotificationType.matchReminder;
      case 'player_milestone':
        return NotificationType.playerMilestone;
      case 'system_alert':
        return NotificationType.systemAlert;
      default:
        return NotificationType.unknown;
    }
  }

  String toDbString() {
    switch (this) {
      case NotificationType.teamPlayerAdded:
        return 'team_player_added';
      case NotificationType.matchCompleted:
        return 'match_completed';
      case NotificationType.matchReminder:
        return 'match_reminder';
      case NotificationType.playerMilestone:
        return 'player_milestone';
      case NotificationType.systemAlert:
        return 'system_alert';
      case NotificationType.unknown:
        return 'system_alert';
    }
  }
}

class CloudNotification {
  final String id;
  final String recipientProfileId;
  final NotificationType notificationType;
  final String title;
  final String body;
  final Map<String, dynamic> data;
  final String? referenceId;
  final String? referenceType;
  final bool isRead;
  final DateTime? readAt;
  final DateTime createdAt;

  const CloudNotification({
    required this.id,
    required this.recipientProfileId,
    required this.notificationType,
    required this.title,
    required this.body,
    this.data = const {},
    this.referenceId,
    this.referenceType,
    this.isRead = false,
    this.readAt,
    required this.createdAt,
  });

  CloudNotification copyWith({
    String? id,
    String? recipientProfileId,
    NotificationType? notificationType,
    String? title,
    String? body,
    Map<String, dynamic>? data,
    String? referenceId,
    String? referenceType,
    bool? isRead,
    DateTime? readAt,
    DateTime? createdAt,
  }) {
    return CloudNotification(
      id: id ?? this.id,
      recipientProfileId: recipientProfileId ?? this.recipientProfileId,
      notificationType: notificationType ?? this.notificationType,
      title: title ?? this.title,
      body: body ?? this.body,
      data: data ?? this.data,
      referenceId: referenceId ?? this.referenceId,
      referenceType: referenceType ?? this.referenceType,
      isRead: isRead ?? this.isRead,
      readAt: readAt ?? this.readAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  factory CloudNotification.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic val) {
      if (val is DateTime) return val;
      if (val is String) {
        return DateTime.tryParse(val) ?? DateTime.now();
      }
      return DateTime.now();
    }

    Map<String, dynamic> parseData(dynamic val) {
      if (val is Map<String, dynamic>) return val;
      if (val is Map) {
        return val.map((k, v) => MapEntry(k.toString(), v));
      }
      return {};
    }

    return CloudNotification(
      id: json['id'] as String? ?? '',
      recipientProfileId: json['recipient_profile_id'] as String? ?? '',
      notificationType:
          NotificationType.fromString(json['notification_type'] as String?),
      title: json['title'] as String? ?? '',
      body: json['body'] as String? ?? '',
      data: parseData(json['data']),
      referenceId: json['reference_id'] as String?,
      referenceType: json['reference_type'] as String?,
      isRead: json['is_read'] as bool? ?? false,
      readAt: json['read_at'] != null ? parseDate(json['read_at']) : null,
      createdAt: parseDate(json['created_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'recipient_profile_id': recipientProfileId,
      'notification_type': notificationType.toDbString(),
      'title': title,
      'body': body,
      'data': data,
      'reference_id': referenceId,
      'reference_type': referenceType,
      'is_read': isRead,
      'read_at': readAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
    };
  }

  /// Resolved deep link route for navigation on tap
  String? get deepLinkRoute {
    if (data.containsKey('route') &&
        data['route'] is String &&
        (data['route'] as String).isNotEmpty) {
      return data['route'] as String;
    }
    if (referenceType == 'team') {
      return '/teams';
    }
    if (referenceType == 'match' && referenceId != null) {
      return '/matches/history/$referenceId';
    }
    return null;
  }

  IconData get iconData {
    switch (notificationType) {
      case NotificationType.teamPlayerAdded:
        return Icons.group_add_rounded;
      case NotificationType.matchCompleted:
        return Icons.emoji_events_rounded;
      case NotificationType.matchReminder:
        return Icons.alarm_rounded;
      case NotificationType.playerMilestone:
        return Icons.military_tech_rounded;
      case NotificationType.systemAlert:
      case NotificationType.unknown:
        return Icons.notifications_active_rounded;
    }
  }

  Color get iconColor {
    switch (notificationType) {
      case NotificationType.teamPlayerAdded:
        return const Color(0xFF0D6EFD);
      case NotificationType.matchCompleted:
        return const Color(0xFF2E7D32);
      case NotificationType.matchReminder:
        return const Color(0xFFED6C02);
      case NotificationType.playerMilestone:
        return const Color(0xFF9C27B0);
      case NotificationType.systemAlert:
      case NotificationType.unknown:
        return const Color(0xFF00796B);
    }
  }

  String get relativeTimeText {
    final now = DateTime.now();
    final difference = now.difference(createdAt);

    if (difference.inSeconds < 60) {
      return 'Just now';
    }
    if (difference.inMinutes < 60) {
      return '${difference.inMinutes}m ago';
    }
    if (difference.inHours < 24) {
      return '${difference.inHours}h ago';
    }
    if (difference.inDays < 7) {
      return '${difference.inDays}d ago';
    }
    return '${createdAt.day}/${createdAt.month}/${createdAt.year}';
  }
}

