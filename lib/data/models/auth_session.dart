class AuthSession {
  const AuthSession({
    required this.userId,
    required this.account,
    required this.displayName,
    required this.method,
    required this.signedInAt,
  });

  final String userId;
  final String account;
  final String displayName;
  final String method;
  final DateTime signedInAt;

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'account': account,
        'displayName': displayName,
        'method': method,
        'signedInAt': signedInAt.toIso8601String(),
      };

  factory AuthSession.fromJson(Map<String, dynamic> json) => AuthSession(
        userId: json['userId'] as String,
        account: json['account'] as String,
        displayName: json['displayName'] as String,
        method: json['method'] as String? ?? 'password',
        signedInAt: DateTime.parse(json['signedInAt'] as String),
      );
}
