class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.details = const <String, dynamic>{},
  });

  final int statusCode;
  final String code;
  final String message;
  final Map<String, dynamic> details;

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

class HealthStatus {
  const HealthStatus({
    required this.status,
    required this.version,
    required this.db,
  });

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    return HealthStatus(
      status: (json['status'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      db: (json['db'] ?? '').toString(),
    );
  }

  final String status;
  final String version;
  final String db;

  bool get isOk => status.toLowerCase() == 'ok';
}

class AuthStatus {
  const AuthStatus({
    required this.needsSetup,
    required this.allowSignup,
  });

  factory AuthStatus.fromJson(Map<String, dynamic> json) {
    return AuthStatus(
      needsSetup: json['needs_setup'] == true,
      allowSignup: json['allow_signup'] == true,
    );
  }

  final bool needsSetup;
  final bool allowSignup;
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.email,
    required this.username,
    required this.role,
    required this.isActive,
    required this.createdAt,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final rawCreatedAt = json['created_at']?.toString() ?? '';
    return UserProfile(
      id: (json['id'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      role: (json['role'] ?? 'user').toString(),
      isActive: json['is_active'] != false,
      createdAt:
          DateTime.tryParse(rawCreatedAt) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  final String id;
  final String email;
  final String username;
  final String role;
  final bool isActive;
  final DateTime createdAt;
}

class TokenPair {
  const TokenPair({
    required this.accessToken,
    required this.refreshToken,
    this.tokenType = 'bearer',
    this.user,
  });

  factory TokenPair.fromJson(Map<String, dynamic> json) {
    final userRaw = json['user'];
    return TokenPair(
      accessToken: (json['access_token'] ?? '').toString(),
      refreshToken: (json['refresh_token'] ?? '').toString(),
      tokenType: (json['token_type'] ?? 'bearer').toString(),
      user: userRaw is Map<String, dynamic>
          ? UserProfile.fromJson(userRaw)
          : null,
    );
  }

  final String accessToken;
  final String refreshToken;
  final String tokenType;
  final UserProfile? user;
}

class SseEvent {
  const SseEvent({
    required this.event,
    required this.data,
    required this.rawData,
  });

  final String event;
  final Map<String, dynamic> data;
  final String rawData;
}
