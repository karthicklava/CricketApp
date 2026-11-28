class CloudPlayer {
  final String id;
  final String displayName;
  final String? phoneNormalized;
  final String? claimedByProfileId;
  final String? createdByProfileId;
  final String role;
  final String battingStyle;
  final String bowlingStyle;
  final String? jerseyNumber;
  final DateTime createdAt;
  final DateTime updatedAt;

  const CloudPlayer({
    required this.id,
    required this.displayName,
    this.phoneNormalized,
    this.claimedByProfileId,
    this.createdByProfileId,
    this.role = 'allRounder',
    this.battingStyle = 'notSet',
    this.bowlingStyle = 'notSet',
    this.jerseyNumber,
    required this.createdAt,
    required this.updatedAt,
  });

  String? get createdByUserId => createdByProfileId;
  String? get ownerUserId => claimedByProfileId;
  bool get isClaimed => claimedByProfileId != null;
  bool get isRegisteredUser => isClaimed;
  bool get hasPhoneNumber => phoneNormalized != null && phoneNormalized!.isNotEmpty;

  factory CloudPlayer.fromJson(Map<String, dynamic> json) {
    return CloudPlayer(
      id: json['id'] as String,
      displayName: json['display_name'] as String? ?? 'Unknown Player',
      phoneNormalized: json['phone_normalized'] as String?,
      claimedByProfileId: (json['claimed_by_profile_id'] ?? json['owner_user_id']) as String?,
      createdByProfileId: (json['created_by_profile_id'] ?? json['created_by_user_id']) as String?,
      role: json['role'] as String? ?? 'allRounder',
      battingStyle: json['batting_style'] as String? ?? 'notSet',
      bowlingStyle: json['bowling_style'] as String? ?? 'notSet',
      jerseyNumber: json['jersey_number'] as String?,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String)
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'] as String)
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'display_name': displayName,
      'phone_normalized': phoneNormalized,
      'claimed_by_profile_id': claimedByProfileId,
      'created_by_profile_id': createdByProfileId,
      'role': role,
      'batting_style': battingStyle,
      'bowling_style': bowlingStyle,
      'jersey_number': jerseyNumber,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  CloudPlayer copyWith({
    String? id,
    String? displayName,
    String? phoneNormalized,
    String? claimedByProfileId,
    String? createdByProfileId,
    String? role,
    String? battingStyle,
    String? bowlingStyle,
    String? jerseyNumber,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return CloudPlayer(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      phoneNormalized: phoneNormalized ?? this.phoneNormalized,
      claimedByProfileId: claimedByProfileId ?? this.claimedByProfileId,
      createdByProfileId: createdByProfileId ?? this.createdByProfileId,
      role: role ?? this.role,
      battingStyle: battingStyle ?? this.battingStyle,
      bowlingStyle: bowlingStyle ?? this.bowlingStyle,
      jerseyNumber: jerseyNumber ?? this.jerseyNumber,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
