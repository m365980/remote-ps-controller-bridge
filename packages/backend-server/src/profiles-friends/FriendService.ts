import { randomUUID } from 'node:crypto';
import {
  ConflictError,
  ForbiddenError,
  NotFoundError,
  ValidationError,
} from '../errors.js';
import type { IFriendRepository, IUserRepository } from '../repositories/interfaces.js';
import {
  type FriendshipRecord,
  type FriendshipStatus,
  type FriendshipView,
  type PublicUserProfile,
  toPublicUser,
} from '../types.js';

export interface FriendListResult {
  friends: FriendshipView[];
  incomingRequests: FriendshipView[];
  outgoingRequests: FriendshipView[];
}

export interface FriendSearchEntry {
  user: PublicUserProfile;
  online: boolean;
  friendshipId: string | null;
  friendshipStatus: FriendshipStatus | null;
  direction: 'incoming' | 'outgoing' | null;
}

export interface FriendEventNotifier {
  isOnline(userId: string): boolean;
  notifyFriendUpdate(targetUserId: string, payload: Record<string, unknown>): void;
}

export class FriendService {
  private readonly users: IUserRepository;
  private readonly friends: IFriendRepository;
  private readonly notifier: FriendEventNotifier;

  constructor(deps: {
    users: IUserRepository;
    friends: IFriendRepository;
    notifier?: FriendEventNotifier;
  }) {
    this.users = deps.users;
    this.friends = deps.friends;
    this.notifier = deps.notifier ?? {
      isOnline: () => false,
      notifyFriendUpdate: () => {},
    };
  }

  public list(userId: string): FriendListResult {
    const rows = this.friends.listForUser(userId);
    const friends: FriendshipView[] = [];
    const incomingRequests: FriendshipView[] = [];
    const outgoingRequests: FriendshipView[] = [];

    for (const { friendship, peer } of rows) {
      if (friendship.status === 'declined') continue;
      const online = this.notifier.isOnline(peer.id);
      const direction: 'incoming' | 'outgoing' =
        friendship.requesterId === userId ? 'outgoing' : 'incoming';
      const view: FriendshipView = {
        id: friendship.id,
        status: friendship.status,
        direction,
        user: toPublicUser(peer, online),
        online,
        createdAt: friendship.createdAt,
        updatedAt: friendship.updatedAt,
      };
      if (friendship.status === 'accepted') {
        friends.push(view);
      } else if (direction === 'incoming') {
        incomingRequests.push(view);
      } else {
        outgoingRequests.push(view);
      }
    }

    return { friends, incomingRequests, outgoingRequests };
  }

  public search(userId: string, query: string): FriendSearchEntry[] {
    const trimmed = query.trim();
    if (trimmed.length < 1) {
      return [];
    }
    if (trimmed.length > 64) {
      throw new ValidationError('Search query must be at most 64 characters.');
    }
    const matches = this.users.search(trimmed, userId, 20);
    return matches.map((peer) => {
      const relation = this.friends.findBetweenUsers(userId, peer.id);
      const online = this.notifier.isOnline(peer.id);
      return {
        user: toPublicUser(peer, online),
        online,
        friendshipId: relation?.id ?? null,
        friendshipStatus: relation?.status ?? null,
        direction: relation
          ? relation.requesterId === userId
            ? 'outgoing'
            : 'incoming'
          : null,
      };
    });
  }

  public sendRequest(
    requesterId: string,
    target: { targetUserId?: string; username?: string },
  ): FriendshipView {
    const requester = this.users.findById(requesterId);
    if (!requester) {
      throw new NotFoundError('Requester not found.');
    }

    let addressee = target.targetUserId
      ? this.users.findById(target.targetUserId)
      : target.username
        ? this.users.findByUsername(target.username.trim())
        : null;

    if (!addressee) {
      throw new NotFoundError('Target user not found.', 'USER_NOT_FOUND');
    }
    if (addressee.id === requesterId) {
      throw new ValidationError('You cannot send a friend request to yourself.');
    }

    const existing = this.friends.findBetweenUsers(requesterId, addressee.id);
    if (existing) {
      if (existing.status === 'accepted') {
        throw new ConflictError('You are already friends with this user.', 'ALREADY_FRIENDS');
      }
      if (existing.status === 'pending') {
        throw new ConflictError('A friend request is already pending between these users.', 'REQUEST_ALREADY_PENDING');
      }
      // Previously declined -> allow re-requesting cleanly by deleting the old record.
      this.friends.delete(existing.id);
    }

    const created = this.friends.createRequest({
      id: randomUUID(),
      requesterId,
      addresseeId: addressee.id,
      createdAt: new Date().toISOString(),
    });

    const view = this.buildView(created, requesterId, addressee);
    this.notifier.notifyFriendUpdate(addressee.id, {
      type: 'friend_presence',
      userId: requesterId,
      online: this.notifier.isOnline(requesterId),
      lastSeenAt: requester.lastSeenAt,
      event: 'friend_request',
      friendshipId: created.id,
      fromUser: toPublicUser(requester, this.notifier.isOnline(requesterId)),
    });
    return view;
  }

  public accept(userId: string, friendshipId: string): FriendshipView {
    const friendship = this.friends.findById(friendshipId);
    if (!friendship) {
      throw new NotFoundError('Friend request not found.', 'FRIENDSHIP_NOT_FOUND');
    }
    if (friendship.addresseeId !== userId) {
      throw new ForbiddenError('Only the recipient can accept a friend request.');
    }
    if (friendship.status !== 'pending') {
      throw new ConflictError(`Friend request is already ${friendship.status}.`);
    }

    const updated = this.friends.updateStatus(friendshipId, 'accepted', new Date().toISOString());
    if (!updated) {
      throw new NotFoundError('Friend request not found.');
    }

    const peer = this.users.findById(updated.requesterId);
    const self = this.users.findById(userId);
    if (!peer || !self) {
      throw new NotFoundError('Friend user no longer exists.');
    }

    this.notifier.notifyFriendUpdate(peer.id, {
      type: 'friend_presence',
      userId: self.id,
      online: this.notifier.isOnline(self.id),
      lastSeenAt: self.lastSeenAt,
      event: 'friend_accepted',
      friendshipId: updated.id,
    });

    return this.buildView(updated, userId, peer);
  }

  public decline(userId: string, friendshipId: string): FriendshipView {
    const friendship = this.friends.findById(friendshipId);
    if (!friendship) {
      throw new NotFoundError('Friend request not found.', 'FRIENDSHIP_NOT_FOUND');
    }
    if (friendship.addresseeId !== userId && friendship.requesterId !== userId) {
      throw new ForbiddenError('You are not part of this friend request.');
    }
    if (friendship.status !== 'pending') {
      throw new ConflictError(`Friend request is already ${friendship.status}.`);
    }

    const updated = this.friends.updateStatus(friendshipId, 'declined', new Date().toISOString());
    if (!updated) {
      throw new NotFoundError('Friend request not found.');
    }

    const peerId = updated.requesterId === userId ? updated.addresseeId : updated.requesterId;
    const peer = this.users.findById(peerId);
    if (!peer) {
      throw new NotFoundError('Friend user no longer exists.');
    }
    return this.buildView(updated, userId, peer);
  }

  public remove(userId: string, friendshipId: string): void {
    const friendship = this.friends.findById(friendshipId);
    if (!friendship) {
      throw new NotFoundError('Friendship not found.', 'FRIENDSHIP_NOT_FOUND');
    }
    if (friendship.requesterId !== userId && friendship.addresseeId !== userId) {
      throw new ForbiddenError('You are not part of this friendship.');
    }
    this.friends.delete(friendshipId);
  }

  public areAcceptedFriends(userA: string, userB: string): boolean {
    const record = this.friends.findBetweenUsers(userA, userB);
    return record?.status === 'accepted';
  }

  public listAcceptedFriendIds(userId: string): string[] {
    return this.friends.listAcceptedFriendIds(userId);
  }

  private buildView(
    record: FriendshipRecord,
    viewerId: string,
    peer: {
      id: string;
      username: string;
      email: string;
      passwordHash: string;
      displayName: string;
      bio: string;
      avatarUrl: string | null;
      createdAt: string;
      updatedAt: string;
      lastSeenAt: string | null;
    },
  ): FriendshipView {
    const online = this.notifier.isOnline(peer.id);
    return {
      id: record.id,
      status: record.status,
      direction: record.requesterId === viewerId ? 'outgoing' : 'incoming',
      user: toPublicUser(peer, online),
      online,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
    };
  }
}
