class CloudTeamPlayer {
  final String teamId;
  final String playerId;
  final bool isCaptain;
  final String role;
  final DateTime joinedAt;
  final bool isActive;

  const CloudTeamPlayer({
    required this.teamId,
    required this.playerId,
    this.isCaptain = false,
    this.role = 'allRounder',
    required this.joinedAt,
    this.isActive = true,
  });

  factory CloudTeamPlayer.fromJson(Map<String, dynamic> json) {
    return CloudTeamPlayer(
      teamId: json['team_id'] as String,
      playerId: json['player_id'] as String,
      isCaptain: json['is_captain'] as bool? ?? false,
      role: json['role'] as String? ?? 'allRounder',
      joinedAt: json['joined_at'] != null
          ? DateTime.parse(json['joined_at'] as String)
          : DateTime.now(),
      isActive: json['is_active'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'team_id': teamId,
      'player_id': playerId,
      'is_captain': isCaptain,
      'role': role,
      'joined_at': joinedAt.toIso8601String(),
      'is_active': isActive,
    };
  }

  CloudTeamPlayer copyWith({
    String? teamId,
    String? playerId,
    bool? isCaptain,
    String? role,
    DateTime? joinedAt,
    bool? isActive,
  }) {
    return CloudTeamPlayer(
      teamId: teamId ?? this.teamId,
      playerId: playerId ?? this.playerId,
      isCaptain: isCaptain ?? this.isCaptain,
      role: role ?? this.role,
      joinedAt: joinedAt ?? this.joinedAt,
      isActive: isActive ?? this.isActive,
    );
  }
}
