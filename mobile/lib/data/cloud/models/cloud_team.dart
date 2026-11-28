class CloudTeam {
  final String id;
  final String name;
  final String shortName;
  final String? logoUrl;
  final String? city;
  final String? color;
  final String? defaultCaptainId;
  final String? createdByUserId;
  final DateTime createdAt;
  final DateTime updatedAt;

  const CloudTeam({
    required this.id,
    required this.name,
    required this.shortName,
    this.logoUrl,
    this.city,
    this.color,
    this.defaultCaptainId,
    this.createdByUserId,
    required this.createdAt,
    required this.updatedAt,
  });

  factory CloudTeam.fromJson(Map<String, dynamic> json) {
    return CloudTeam(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Team',
      shortName: json['short_name'] as String? ?? 'TM',
      logoUrl: json['logo_url'] as String?,
      city: json['city'] as String?,
      color: json['color'] as String?,
      defaultCaptainId: json['default_captain_id'] as String?,
      createdByUserId: json['created_by_user_id'] as String?,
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
      'name': name,
      'short_name': shortName,
      'logo_url': logoUrl,
      'city': city,
      'color': color,
      'default_captain_id': defaultCaptainId,
      'created_by_user_id': createdByUserId,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  CloudTeam copyWith({
    String? id,
    String? name,
    String? shortName,
    String? logoUrl,
    String? city,
    String? color,
    String? defaultCaptainId,
    String? createdByUserId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return CloudTeam(
      id: id ?? this.id,
      name: name ?? this.name,
      shortName: shortName ?? this.shortName,
      logoUrl: logoUrl ?? this.logoUrl,
      city: city ?? this.city,
      color: color ?? this.color,
      defaultCaptainId: defaultCaptainId ?? this.defaultCaptainId,
      createdByUserId: createdByUserId ?? this.createdByUserId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
