export type FriendshipStatus = 'pending' | 'accepted' | 'declined';
export type SessionStatus = 'waiting' | 'active' | 'closed';
export type SessionInviteStatus = 'pending' | 'accepted' | 'declined' | 'expired';
export type DriverMode = 'remote-play-lan' | 'virtual-gamepad' | 'gimx-udp' | 'mock-loopback';
export type ConsoleType = 'ps4' | 'ps5';
export type TransportMode = 'webrtc-udp' | 'ws-binary-relay' | 'udp-direct' | 'reconnecting';
export type RoomRole = 'host' | 'peer';

export interface UserRecord {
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
}

export interface PublicUserProfile {
  id: string;
  username: string;
  displayName: string;
  bio: string;
  avatarUrl: string | null;
  lastSeenAt: string | null;
  online?: boolean;
}

export interface PrivateUserProfile extends PublicUserProfile {
  email: string;
  createdAt: string;
  updatedAt: string;
}

export interface FriendshipRecord {
  id: string;
  requesterId: string;
  addresseeId: string;
  status: FriendshipStatus;
  createdAt: string;
  updatedAt: string;
}

export interface FriendshipView {
  id: string;
  status: FriendshipStatus;
  direction: 'incoming' | 'outgoing';
  user: PublicUserProfile;
  online: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface SessionRecord {
  id: string;
  joinCode: string;
  hostUserId: string;
  peerUserId: string | null;
  hostTicketHash: string;
  peerTicketHash: string | null;
  status: SessionStatus;
  driverMode: DriverMode;
  consoleType: ConsoleType;
  consoleName: string | null;
  createdAt: string;
  updatedAt: string;
  peerJoinedAt: string | null;
  expiresAt: string;
  closedAt: string | null;
}

export interface SessionView {
  id: string;
  joinCode: string;
  hostUserId: string;
  peerUserId: string | null;
  host: PublicUserProfile;
  peer: PublicUserProfile | null;
  status: SessionStatus;
  driverMode: DriverMode;
  consoleType: ConsoleType;
  consoleName: string | null;
  createdAt: string;
  updatedAt: string;
  peerJoinedAt: string | null;
  expiresAt: string;
  closedAt: string | null;
}

export interface SessionInviteRecord {
  id: string;
  sessionId: string;
  inviterUserId: string;
  inviteeUserId: string;
  status: SessionInviteStatus;
  createdAt: string;
  updatedAt: string;
  expiresAt: string;
}

export interface SessionInviteView {
  id: string;
  sessionId: string;
  joinCode: string;
  inviter: PublicUserProfile;
  status: SessionInviteStatus;
  driverMode: DriverMode;
  consoleType: ConsoleType;
  consoleName: string | null;
  createdAt: string;
  expiresAt: string;
}

export interface RefreshTokenRecord {
  id: string;
  userId: string;
  tokenHash: string;
  familyId: string;
  createdAt: string;
  expiresAt: string;
  revokedAt: string | null;
  replacedById: string | null;
}

export interface TokenPair {
  accessToken: string;
  refreshToken: string;
  tokenType: 'Bearer';
  expiresIn: number;
  refreshExpiresIn: number;
}

export function toPublicUser(user: UserRecord, online?: boolean): PublicUserProfile {
  const profile: PublicUserProfile = {
    id: user.id,
    username: user.username,
    displayName: user.displayName,
    bio: user.bio,
    avatarUrl: user.avatarUrl,
    lastSeenAt: user.lastSeenAt,
  };
  if (online !== undefined) {
    profile.online = online;
  }
  return profile;
}

export function toPrivateUser(user: UserRecord, online?: boolean): PrivateUserProfile {
  return {
    ...toPublicUser(user, online),
    email: user.email,
    createdAt: user.createdAt,
    updatedAt: user.updatedAt,
  };
}
