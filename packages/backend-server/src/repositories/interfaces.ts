import type {
  ConsoleType,
  DriverMode,
  FriendshipRecord,
  FriendshipStatus,
  RefreshTokenRecord,
  SessionInviteRecord,
  SessionInviteStatus,
  SessionRecord,
  SessionStatus,
  UserRecord,
} from '../types.js';

export interface CreateUserInput {
  id: string;
  username: string;
  email: string;
  passwordHash: string;
  displayName: string;
  createdAt: string;
}

export interface UpdateUserProfileInput {
  displayName?: string;
  bio?: string;
  avatarUrl?: string | null;
  updatedAt: string;
}

export interface IUserRepository {
  create(input: CreateUserInput): UserRecord;
  findById(id: string): UserRecord | null;
  findByUsername(username: string): UserRecord | null;
  findByEmail(email: string): UserRecord | null;
  search(query: string, excludeUserId: string, limit?: number): UserRecord[];
  updateProfile(id: string, patch: UpdateUserProfileInput): UserRecord | null;
  updateLastSeen(id: string, isoTimestamp: string): void;
}

export interface IFriendRepository {
  createRequest(input: {
    id: string;
    requesterId: string;
    addresseeId: string;
    createdAt: string;
  }): FriendshipRecord;
  findById(id: string): FriendshipRecord | null;
  findBetweenUsers(userA: string, userB: string): FriendshipRecord | null;
  listForUser(userId: string): Array<{
    friendship: FriendshipRecord;
    peer: UserRecord;
  }>;
  listAcceptedFriendIds(userId: string): string[];
  updateStatus(id: string, status: FriendshipStatus, updatedAt: string): FriendshipRecord | null;
  delete(id: string): boolean;
}

export interface CreateSessionInput {
  id: string;
  joinCode: string;
  hostUserId: string;
  hostTicketHash: string;
  driverMode: DriverMode;
  consoleType: ConsoleType;
  consoleName: string | null;
  createdAt: string;
  expiresAt: string;
}

export interface CreateSessionInviteInput {
  id: string;
  sessionId: string;
  inviterUserId: string;
  inviteeUserId: string;
  createdAt: string;
  expiresAt: string;
}

export interface ISessionRepository {
  create(input: CreateSessionInput): SessionRecord;
  findById(id: string): SessionRecord | null;
  findActiveByCode(joinCode: string, nowIso: string): SessionRecord | null;
  listByHost(hostUserId: string): SessionRecord[];
  setPeer(
    sessionId: string,
    peerUserId: string,
    peerTicketHash: string,
    peerJoinedAt: string,
  ): SessionRecord | null;
  clearPeer(sessionId: string, updatedAt: string): SessionRecord | null;
  updateStatus(sessionId: string, status: SessionStatus, updatedAt: string): SessionRecord | null;
  close(sessionId: string, closedAt: string): SessionRecord | null;
  createInvite(input: CreateSessionInviteInput): SessionInviteRecord;
  findInviteById(id: string): SessionInviteRecord | null;
  findInviteForUser(sessionId: string, inviteeUserId: string): SessionInviteRecord | null;
  updateInviteStatus(
    inviteId: string,
    status: SessionInviteStatus,
    updatedAt: string,
  ): SessionInviteRecord | null;
  listPendingInvitesForUser(
    userId: string,
    nowIso: string,
  ): Array<{
    invite: SessionInviteRecord;
    session: SessionRecord;
    inviter: UserRecord;
  }>;
}

export interface CreateRefreshTokenInput {
  id: string;
  userId: string;
  tokenHash: string;
  familyId: string;
  createdAt: string;
  expiresAt: string;
}

export interface IRefreshTokenRepository {
  create(input: CreateRefreshTokenInput): RefreshTokenRecord;
  findByTokenHash(tokenHash: string): RefreshTokenRecord | null;
  revokeById(id: string, revokedAt: string, replacedById?: string | null): void;
  revokeByFamilyId(familyId: string, revokedAt: string): void;
  revokeAllForUser(userId: string, revokedAt: string): void;
  deleteExpired(nowIso: string): number;
}

export interface RepositoryBundle {
  readonly driver: 'sqlite' | 'postgres';
  readonly users: IUserRepository;
  readonly friends: IFriendRepository;
  readonly sessions: ISessionRepository;
  readonly refreshTokens: IRefreshTokenRepository;
  close(): void;
}
