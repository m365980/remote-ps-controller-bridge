import 'api_client.dart';
import 'models.dart';

abstract interface class IFriendService {
  Future<({
    List<FriendshipView> accepted,
    List<FriendshipView> incoming,
    List<FriendshipView> outgoing,
  })> listFriends();

  Future<List<PublicUserProfile>> searchUsers(String query);
  Future<FriendshipView> sendFriendRequest({String? targetUserId, String? username});
  Future<FriendshipView> acceptRequest(String friendshipId);
  Future<FriendshipView> declineRequest(String friendshipId);
  Future<void> removeFriend(String friendshipId);
  Future<List<SessionInviteView>> listPendingInvites();
}

class FriendService implements IFriendService {
  const FriendService({required this.client});

  final BackendHttpClient client;

  @override
  Future<({
    List<FriendshipView> accepted,
    List<FriendshipView> incoming,
    List<FriendshipView> outgoing,
  })> listFriends() async {
    final json = await client.getJson('/api/v1/friends');

    List<FriendshipView> parseList(Object? raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(FriendshipView.fromJson)
          .toList(growable: false);
    }

    if (json.containsKey('accepted') || json.containsKey('incoming')) {
      return (
        accepted: parseList(json['accepted']),
        incoming: parseList(json['incoming']),
        outgoing: parseList(json['outgoing']),
      );
    }

    final all = parseList(json['friends'] ?? json['friendships']);
    return (
      accepted: all.where((f) => f.status == 'accepted').toList(growable: false),
      incoming: all
          .where((f) => f.status == 'pending' && f.direction == 'incoming')
          .toList(growable: false),
      outgoing: all
          .where((f) => f.status == 'pending' && f.direction == 'outgoing')
          .toList(growable: false),
    );
  }

  @override
  Future<List<PublicUserProfile>> searchUsers(String query) async {
    final json = await client.getJson(
      '/api/v1/friends/search',
      query: {'q': query.trim()},
    );
    final raw = json['users'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PublicUserProfile.fromJson)
        .toList(growable: false);
  }

  @override
  Future<FriendshipView> sendFriendRequest({
    String? targetUserId,
    String? username,
  }) async {
    final json = await client.postJson(
      '/api/v1/friends/request',
      body: {
        if (targetUserId != null && targetUserId.isNotEmpty)
          'targetUserId': targetUserId,
        if (username != null && username.isNotEmpty) 'username': username.trim(),
      },
    );
    return FriendshipView.fromJson(
      (json['friendship'] as Map<String, dynamic>?) ?? const {},
    );
  }

  @override
  Future<FriendshipView> acceptRequest(String friendshipId) async {
    final json = await client.postJson('/api/v1/friends/$friendshipId/accept');
    return FriendshipView.fromJson(
      (json['friendship'] as Map<String, dynamic>?) ?? const {},
    );
  }

  @override
  Future<FriendshipView> declineRequest(String friendshipId) async {
    final json = await client.postJson('/api/v1/friends/$friendshipId/decline');
    return FriendshipView.fromJson(
      (json['friendship'] as Map<String, dynamic>?) ?? const {},
    );
  }

  @override
  Future<void> removeFriend(String friendshipId) async {
    await client.deleteJson('/api/v1/friends/$friendshipId');
  }

  @override
  Future<List<SessionInviteView>> listPendingInvites() async {
    final json = await client.getJson('/api/v1/sessions/invites');
    final raw = json['invites'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(SessionInviteView.fromJson)
        .toList(growable: false);
  }
}
