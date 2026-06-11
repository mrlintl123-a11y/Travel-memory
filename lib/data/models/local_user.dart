class LocalUser {
  const LocalUser({
    required this.id,
    required this.account,
    required this.displayName,
    required this.passwordSalt,
    required this.passwordHash,
    required this.createdAt,
    this.lastLoginAt,
  });

  final String id;
  final String account;
  final String displayName;
  final String passwordSalt;
  final String passwordHash;
  final DateTime createdAt;
  final DateTime? lastLoginAt;

  LocalUser copyWith({
    String? displayName,
    String? passwordSalt,
    String? passwordHash,
    DateTime? lastLoginAt,
  }) {
    return LocalUser(
      id: id,
      account: account,
      displayName: displayName ?? this.displayName,
      passwordSalt: passwordSalt ?? this.passwordSalt,
      passwordHash: passwordHash ?? this.passwordHash,
      createdAt: createdAt,
      lastLoginAt: lastLoginAt ?? this.lastLoginAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'account': account,
        'displayName': displayName,
        'passwordSalt': passwordSalt,
        'passwordHash': passwordHash,
        'createdAt': createdAt.toIso8601String(),
        'lastLoginAt': lastLoginAt?.toIso8601String(),
      };

  factory LocalUser.fromJson(Map<String, dynamic> json) => LocalUser(
        id: json['id'] as String,
        account: json['account'] as String,
        displayName: json['displayName'] as String,
        passwordSalt: json['passwordSalt'] as String,
        passwordHash: json['passwordHash'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        lastLoginAt: json['lastLoginAt'] == null
            ? null
            : DateTime.parse(json['lastLoginAt'] as String),
      );
}
