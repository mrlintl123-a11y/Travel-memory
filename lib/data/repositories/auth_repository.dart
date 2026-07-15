import 'dart:math';

import 'package:uuid/uuid.dart';

import '../../core/services/database_service.dart';
import '../../core/utils/local_hash.dart';
import '../models/auth_session.dart';
import '../models/local_user.dart';

class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AuthRepository {
  AuthRepository(this._db);

  final DatabaseService _db;
  static const _uuid = Uuid();
  static const _sessionKey = 'current_session';
  static const _userPrefix = 'user_';
  static const _codePrefix = 'code_';

  AuthSession? get currentSession {
    final raw = _db.auth.get(_sessionKey);
    if (raw == null) return null;
    return AuthSession.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  bool get hasSession => currentSession != null;

  bool get hasAnyUser => _db.auth.keys.any(
        (key) => key is String && key.startsWith(_userPrefix),
      );

  LocalUser? getCurrentUser() {
    final session = currentSession;
    if (session == null) return null;
    return getByAccount(session.account);
  }

  LocalUser? getByAccount(String account) {
    final normalized = _normalize(account);
    if (normalized.isEmpty) return null;
    final raw = _db.auth.get('$_userPrefix$normalized');
    if (raw == null) return null;
    return LocalUser.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  Future<AuthSession> register({
    required String account,
    required String displayName,
    required String password,
  }) async {
    return _db.runBusinessWrite(
      () => _register(
        account: account,
        displayName: displayName,
        password: password,
      ),
    );
  }

  Future<AuthSession> _register({
    required String account,
    required String displayName,
    required String password,
  }) async {
    final normalized = _normalize(account);
    if (normalized.isEmpty) {
      throw const AuthException('请输入手机号、邮箱或用户名');
    }
    if (displayName.trim().isEmpty) {
      throw const AuthException('请输入昵称');
    }
    if (password.length < 6) {
      throw const AuthException('密码至少需要 6 位');
    }
    if (getByAccount(normalized) != null) {
      throw const AuthException('这个账号已经注册');
    }

    final salt = LocalHash.createSalt();
    final user = LocalUser(
      id: _uuid.v4(),
      account: normalized,
      displayName: displayName.trim(),
      passwordSalt: salt,
      passwordHash: LocalHash.hashSecret(password, salt),
      createdAt: DateTime.now(),
    );
    await _db.auth.put('$_userPrefix$normalized', user.toJson());
    return _saveSession(user, 'password');
  }

  Future<AuthSession> loginWithPassword({
    required String account,
    required String password,
  }) async {
    return _db.runBusinessWrite(
      () => _loginWithPassword(account: account, password: password),
    );
  }

  Future<AuthSession> _loginWithPassword({
    required String account,
    required String password,
  }) async {
    final user = getByAccount(account);
    if (user == null) {
      throw const AuthException('账号不存在，请先注册');
    }
    final ok = LocalHash.matches(
      secret: password,
      salt: user.passwordSalt,
      hash: user.passwordHash,
    );
    if (!ok) {
      throw const AuthException('密码不正确');
    }
    return _saveSession(user, 'password');
  }

  Future<String> createVerificationCode(String account) async {
    return _db.runBusinessWrite(() => _createVerificationCode(account));
  }

  Future<String> _createVerificationCode(String account) async {
    final normalized = _normalize(account);
    if (normalized.isEmpty) {
      throw const AuthException('请输入手机号、邮箱或用户名');
    }
    final code = (100000 + Random().nextInt(900000)).toString();
    final expiresAt = DateTime.now().add(const Duration(minutes: 10));
    await _db.auth.put('$_codePrefix$normalized', {
      'code': code,
      'expiresAt': expiresAt.toIso8601String(),
    });
    return code;
  }

  Future<AuthSession> loginWithCode({
    required String account,
    required String code,
  }) async {
    return _db.runBusinessWrite(
      () => _loginWithCode(account: account, code: code),
    );
  }

  Future<AuthSession> _loginWithCode({
    required String account,
    required String code,
  }) async {
    final normalized = _normalize(account);
    final raw = _db.auth.get('$_codePrefix$normalized');
    if (raw == null) {
      throw const AuthException('请先获取验证码');
    }
    final data = Map<String, dynamic>.from(raw as Map);
    final expiresAt = DateTime.parse(data['expiresAt'] as String);
    if (DateTime.now().isAfter(expiresAt)) {
      await _db.auth.delete('$_codePrefix$normalized');
      throw const AuthException('验证码已过期，请重新获取');
    }
    if ((data['code'] as String?) != code.trim()) {
      throw const AuthException('验证码不正确');
    }

    await _db.auth.delete('$_codePrefix$normalized');
    final user = getByAccount(normalized) ?? await _createCodeUser(normalized);
    return _saveSession(user, 'code');
  }

  Future<void> logout() =>
      _db.runBusinessWrite(() => _db.auth.delete(_sessionKey));

  Future<LocalUser> _createCodeUser(String account) async {
    final salt = LocalHash.createSalt();
    final user = LocalUser(
      id: _uuid.v4(),
      account: account,
      displayName: '旅行者',
      passwordSalt: salt,
      passwordHash: LocalHash.hashSecret(_uuid.v4(), salt),
      createdAt: DateTime.now(),
    );
    await _db.auth.put('$_userPrefix$account', user.toJson());
    return user;
  }

  Future<AuthSession> _saveSession(LocalUser user, String method) async {
    final loggedIn = user.copyWith(lastLoginAt: DateTime.now());
    await _db.auth.put('$_userPrefix${user.account}', loggedIn.toJson());
    final session = AuthSession(
      userId: user.id,
      account: user.account,
      displayName: user.displayName,
      method: method,
      signedInAt: DateTime.now(),
    );
    await _db.auth.put(_sessionKey, session.toJson());
    return session;
  }

  String _normalize(String account) => account.trim().toLowerCase();
}
