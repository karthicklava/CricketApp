class NotificationPreferences {
  final String profileId;
  final bool teamNotifications;
  final bool matchNotifications;
  final bool matchReminders;
  final bool playerActivityNotifications;
  final DateTime? updatedAt;

  const NotificationPreferences({
    required this.profileId,
    this.teamNotifications = true,
    this.matchNotifications = true,
    this.matchReminders = true,
    this.playerActivityNotifications = true,
    this.updatedAt,
  });

  NotificationPreferences copyWith({
    String? profileId,
    bool? teamNotifications,
    bool? matchNotifications,
    bool? matchReminders,
    bool? playerActivityNotifications,
    DateTime? updatedAt,
  }) {
    return NotificationPreferences(
      profileId: profileId ?? this.profileId,
      teamNotifications: teamNotifications ?? this.teamNotifications,
      matchNotifications: matchNotifications ?? this.matchNotifications,
      matchReminders: matchReminders ?? this.matchReminders,
      playerActivityNotifications:
          playerActivityNotifications ?? this.playerActivityNotifications,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory NotificationPreferences.defaults([String profileId = '']) {
    return NotificationPreferences(profileId: profileId);
  }

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic val) {
      if (val is DateTime) return val;
      if (val is String) return DateTime.tryParse(val);
      return null;
    }

    return NotificationPreferences(
      profileId: json['profile_id'] as String? ?? '',
      teamNotifications: json['team_notifications'] as bool? ?? true,
      matchNotifications: json['match_notifications'] as bool? ?? true,
      matchReminders: json['match_reminders'] as bool? ?? true,
      playerActivityNotifications:
          json['player_activity_notifications'] as bool? ?? true,
      updatedAt: parseDate(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'profile_id': profileId,
      'team_notifications': teamNotifications,
      'match_notifications': matchNotifications,
      'match_reminders': matchReminders,
      'player_activity_notifications': playerActivityNotifications,
      'updated_at': updatedAt?.toIso8601String() ?? DateTime.now().toIso8601String(),
    };
  }
}

