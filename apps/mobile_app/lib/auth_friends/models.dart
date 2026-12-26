class PublicUserProfile {
  const PublicUserProfile({
    required this.id,
    required this.username,
    required this.displayName,
    this.bio = '',
    this.avatarUrl,
    this.lastSeenAt,
    this.online = false,
  });

  final String id;
  final String username;
  final String displayName;
  final String bio;
  final String? avatarUrl;
  final String? lastSeenAt;
  final bool online;

  factory PublicUserProfile.fromJson(Map<String, dynamic> json) =>
      PublicUserProfile(
        id: (json['id'] as String?) ?? '',
        username: (json['username'] as String?) ?? '',
        displayName: (json['displayName'] as String?) ??
            (json['username'] as String?) ??
            'Player',
        bio: (json['bio'] as String?) ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        lastSeenAt: json['lastSeenAt'] as String?,
        online: (json['online'] as bool?) ?? false,
      );

  PublicUserProfile copyWith({bool? online, String? lastSeenAt}) =>
      PublicUserProfile(
        id: id,
        username: username,
        displayName: displayName,
        bio: bio,
        avatarUrl: avatarUrl,
        lastSeenAt: lastSeenAt ?? this.lastSeenAt,
        online: online ?? this.online,
      );
}

class PrivateUserProfile extends PublicUserProfile {
  const PrivateUserProfile({
    required super.id,
    required super.username,
    required super.displayName,
    required this.email,
    super.bio,
    super.avatarUrl,
    super.lastSeenAt,
    super.online,
    this.createdAt,
    this.updatedAt,
  });

  final String email;
  final String? createdAt;
  final String? updatedAt;

  factory PrivateUserProfile.fromJson(Map<String, dynamic> json) =>
      PrivateUserProfile(
        id: (json['id'] as String?) ?? '',
        username: (json['username'] as String?) ?? '',
        displayName: (json['displayName'] as String?) ??
            (json['username'] as String?) ??
            'Player',
        email: (json['email'] as String?) ?? '',
        bio: (json['bio'] as String?) ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        lastSeenAt: json['lastSeenAt'] as String?,
        online: (json['online'] as bool?) ?? true,
        createdAt: json['createdAt'] as String?,
        updatedAt: json['updatedAt'] as String?,
      );
}

class TokenPair {
  const TokenPair({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresInSeconds,
    required this.refreshExpiresInSeconds,
    required this.issuedAt,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresInSeconds;
  final int refreshExpiresInSeconds;
  final DateTime issuedAt;

  bool get isAccessTokenExpiringSoon =>
      DateTime.now().isAfter(issuedAt.add(Duration(seconds: expiresInSeconds - 60)));

  factory TokenPair.fromJson(Map<String, dynamic> json) => TokenPair(
    accessToken: (json['accessToken'] as String?) ?? '',
    refreshToken: (json['refreshToken'] as String?) ?? '',
    expiresInSeconds: (json['expiresIn'] as num?)?.toInt() ?? 900,
    refreshExpiresInSeconds: (json['refreshExpiresIn'] as num?)?.toInt() ?? 604800,
    issuedAt: DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresIn': expiresInSeconds,
    'refreshExpiresIn': refreshExpiresInSeconds,
    'issuedAt': issuedAt.toIso8601String(),
  };
}

class FriendshipView {
  const FriendshipView({
    required this.id,
    required this.status,
    required this.direction,
    required this.user,
    required this.online,
    this.createdAt,
  });

  final String id;
  final String status; // pending | accepted | declined
  final String direction; // incoming | outgoing
  final PublicUserProfile user;
  final bool online;
  final String? createdAt;

  factory FriendshipView.fromJson(Map<String, dynamic> json) => FriendshipView(
    id: (json['id'] as String?) ?? '',
    status: (json['status'] as String?) ?? 'pending',
    direction: (json['direction'] as String?) ?? 'incoming',
    user: PublicUserProfile.fromJson(
      (json['user'] as Map<String, dynamic>?) ?? const {},
    ),
    online: (json['online'] as bool?) ?? false,
    createdAt: json['createdAt'] as String?,
  );

  FriendshipView copyWith({bool? online}) => FriendshipView(
    id: id,
    status: status,
    direction: direction,
    user: user.copyWith(online: online ?? this.online),
    online: online ?? this.online,
    createdAt: createdAt,
  );
}

class SessionInviteView {
  const SessionInviteView({
    required this.id,
    required this.sessionId,
    required this.joinCode,
    required this.inviter,
    required this.status,
    required this.driverMode,
    required this.consoleType,
    this.consoleName,
    this.expiresAt,
  });

  final String id;
  final String sessionId;
  final String joinCode;
  final PublicUserProfile inviter;
  final String status;
  final String driverMode;
  final String consoleType;
  final String? consoleName;
  final String? expiresAt;

  factory SessionInviteView.fromJson(Map<String, dynamic> json) =>
      SessionInviteView(
        id: (json['id'] as String?) ?? '',
        sessionId: (json['sessionId'] as String?) ?? '',
        joinCode: (json['joinCode'] as String?) ?? '',
        inviter: PublicUserProfile.fromJson(
          (json['inviter'] as Map<String, dynamic>?) ?? const {},
        ),
        status: (json['status'] as String?) ?? 'pending',
        driverMode: (json['driverMode'] as String?) ?? 'remote-play-lan',
        consoleType: (json['consoleType'] as String?) ?? 'ps5',
        consoleName: json['consoleName'] as String?,
        expiresAt: json['expiresAt'] as String?,
      );
}

class AuthState {
  const AuthState({
    this.user,
    this.tokens,
    this.isLoading = false,
    this.errorMessage,
  });

  final PrivateUserProfile? user;
  final TokenPair? tokens;
  final bool isLoading;
  final String? errorMessage;

  bool get isAuthenticated => user != null && tokens != null;

  AuthState copyWith({
    PrivateUserProfile? user,
    TokenPair? tokens,
    bool clearUser = false,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) => AuthState(
    user: clearUser ? null : (user ?? this.user),
    tokens: clearUser ? null : (tokens ?? this.tokens),
    isLoading: isLoading ?? this.isLoading,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

class FriendsState {
  const FriendsState({
    this.accepted = const [],
    this.incoming = const [],
    this.outgoing = const [],
    this.searchResults = const [],
    this.pendingInvites = const [],
    this.isLoading = false,
    this.errorMessage,
  });

  final List<FriendshipView> accepted;
  final List<FriendshipView> incoming;
  final List<FriendshipView> outgoing;
  final List<PublicUserProfile> searchResults;
  final List<SessionInviteView> pendingInvites;
  final bool isLoading;
  final String? errorMessage;

  FriendsState copyWith({
    List<FriendshipView>? accepted,
    List<FriendshipView>? incoming,
    List<FriendshipView>? outgoing,
    List<PublicUserProfile>? searchResults,
    List<SessionInviteView>? pendingInvites,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) => FriendsState(
    accepted: accepted ?? this.accepted,
    incoming: incoming ?? this.incoming,
    outgoing: outgoing ?? this.outgoing,
    searchResults: searchResults ?? this.searchResults,
    pendingInvites: pendingInvites ?? this.pendingInvites,
    isLoading: isLoading ?? this.isLoading,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}
