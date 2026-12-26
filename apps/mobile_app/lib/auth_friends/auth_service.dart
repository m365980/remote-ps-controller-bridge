import 'api_client.dart';
import 'models.dart';

abstract interface class ITokenStorage {
  Future<TokenPair?> readTokens();
  Future<void> writeTokens(TokenPair tokens);
  Future<void> clearTokens();
}

class InMemoryTokenStorage implements ITokenStorage {
  TokenPair? _tokens;

  @override
  Future<TokenPair?> readTokens() async => _tokens;

  @override
  Future<void> writeTokens(TokenPair tokens) async {
    _tokens = tokens;
  }

  @override
  Future<void> clearTokens() async {
    _tokens = null;
  }
}

abstract interface class IAuthService {
  Future<({PrivateUserProfile user, TokenPair tokens})> register({
    required String username,
    required String email,
    required String password,
    String? displayName,
  });

  Future<({PrivateUserProfile user, TokenPair tokens})> login({
    required String identifier,
    required String password,
  });

  Future<TokenPair> refreshTokens();
  Future<void> logout();
  Future<PrivateUserProfile> getMyProfile();
  Future<PrivateUserProfile> updateMyProfile({
    String? displayName,
    String? bio,
    String? avatarUrl,
  });
  TokenPair? get currentTokens;
}

class AuthService implements IAuthService {
  AuthService({
    required this.client,
    ITokenStorage? tokenStorage,
  }) : _storage = tokenStorage ?? InMemoryTokenStorage() {
    client.onUnauthorizedRefresh = _trySilentRefresh;
  }

  final BackendHttpClient client;
  final ITokenStorage _storage;
  TokenPair? _tokens;
  Future<TokenPair>? _refreshInFlight;

  @override
  TokenPair? get currentTokens => _tokens;

  Future<void> _saveTokens(TokenPair tokens) async {
    _tokens = tokens;
    client.accessToken = tokens.accessToken;
    await _storage.writeTokens(tokens);
  }

  Future<bool> _trySilentRefresh() async {
    if (_tokens == null) return false;
    try {
      await refreshTokens();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<({PrivateUserProfile user, TokenPair tokens})> register({
    required String username,
    required String email,
    required String password,
    String? displayName,
  }) async {
    final json = await client.postJson(
      '/api/v1/auth/register',
      authenticated: false,
      body: {
        'username': username.trim(),
        'email': email.trim(),
        'password': password,
        if (displayName != null && displayName.trim().isNotEmpty)
          'displayName': displayName.trim(),
      },
    );
    final tokens = TokenPair.fromJson(
      (json['tokens'] as Map<String, dynamic>?) ?? json,
    );
    final user = PrivateUserProfile.fromJson(
      (json['user'] as Map<String, dynamic>?) ?? const {},
    );
    await _saveTokens(tokens);
    return (user: user, tokens: tokens);
  }

  @override
  Future<({PrivateUserProfile user, TokenPair tokens})> login({
    required String identifier,
    required String password,
  }) async {
    final json = await client.postJson(
      '/api/v1/auth/login',
      authenticated: false,
      body: {
        'identifier': identifier.trim(),
        'password': password,
      },
    );
    final tokens = TokenPair.fromJson(
      (json['tokens'] as Map<String, dynamic>?) ?? json,
    );
    final user = PrivateUserProfile.fromJson(
      (json['user'] as Map<String, dynamic>?) ?? const {},
    );
    await _saveTokens(tokens);
    return (user: user, tokens: tokens);
  }

  @override
  Future<TokenPair> refreshTokens() {
    if (_refreshInFlight != null) return _refreshInFlight!;
    final current = _tokens;
    if (current == null || current.refreshToken.isEmpty) {
      return Future.error(const ApiException(401, 'No refresh token available'));
    }
    final future = () async {
      try {
        final json = await client.postJson(
          '/api/v1/auth/refresh',
          authenticated: false,
          body: {'refreshToken': current.refreshToken},
        );
        final rotated = TokenPair.fromJson(
          (json['tokens'] as Map<String, dynamic>?) ?? json,
        );
        await _saveTokens(rotated);
        return rotated;
      } finally {
        _refreshInFlight = null;
      }
    }();
    _refreshInFlight = future;
    return future;
  }

  @override
  Future<void> logout() async {
    final refreshToken = _tokens?.refreshToken;
    try {
      await client.postJson(
        '/api/v1/auth/logout',
        authenticated: _tokens != null,
        body: {
          'refreshToken': ?refreshToken,
        },
      );
    } catch (_) {
      // Clear local session even if backend is offline.
    } finally {
      _tokens = null;
      client.accessToken = null;
      await _storage.clearTokens();
    }
  }

  @override
  Future<PrivateUserProfile> getMyProfile() async {
    final json = await client.getJson('/api/v1/profile/me');
    return PrivateUserProfile.fromJson(
      (json['user'] as Map<String, dynamic>?) ?? const {},
    );
  }

  @override
  Future<PrivateUserProfile> updateMyProfile({
    String? displayName,
    String? bio,
    String? avatarUrl,
  }) async {
    final json = await client.patchJson(
      '/api/v1/profile/me',
      body: {
        if (displayName != null) 'displayName': displayName.trim(),
        if (bio != null) 'bio': bio.trim(),
        if (avatarUrl != null) 'avatarUrl': avatarUrl.trim(),
      },
    );
    return PrivateUserProfile.fromJson(
      (json['user'] as Map<String, dynamic>?) ?? const {},
    );
  }
}
