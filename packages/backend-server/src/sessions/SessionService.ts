import { randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import {
  assertValidSessionCode,
  generateSessionCode,
  ProtocolValidationError,
} from '@ps-bridge/shared-protocol';
import { sha256Hex } from '../auth/AuthService.js';
import type { IceServerConfig } from '../config.js';
import {
  ConflictError,
  ForbiddenError,
  NotFoundError,
  ValidationError,
} from '../errors.js';
import type { FriendService } from '../profiles-friends/FriendService.js';
import type { ISessionRepository, IUserRepository } from '../repositories/interfaces.js';
import {
  type ConsoleType,
  type DriverMode,
  type PublicUserProfile,
  type SessionInviteView,
  type SessionRecord,
  type SessionView,
  toPublicUser,
} from '../types.js';

const VALID_DRIVER_MODES: ReadonlySet<string> = new Set([
  'remote-play-lan',
  'virtual-gamepad',
  'gimx-udp',
  'mock-loopback',
]);

const VALID_CONSOLE_TYPES: ReadonlySet<string> = new Set(['ps4', 'ps5']);

export interface CreateSessionParams {
  driverMode?: unknown;
  consoleType?: unknown;
  consoleName?: unknown;
}

export interface CreateSessionResult {
  sessionId: string;
  joinCode: string;
  hostTicket: string;
  session: SessionView;
  iceServers: IceServerConfig[];
}

export interface JoinSessionResult {
  sessionId: string;
  peerTicket: string;
  session: SessionView;
  iceServers: IceServerConfig[];
}

export interface SessionEventNotifier {
  isOnline(userId: string): boolean;
  sendSessionInvite(inviteeUserId: string, payload: Record<string, unknown>): void;
  notifySessionClosed(sessionId: string, reason: string): void;
  notifyPeerLeft(sessionId: string, userId: string, role: 'host' | 'peer', reason: string): void;
}

function constantTimeHexMatch(a: string, b: string): boolean {
  const bufA = Buffer.from(a, 'utf8');
  const bufB = Buffer.from(b, 'utf8');
  if (bufA.length !== bufB.length) return false;
  return timingSafeEqual(bufA, bufB);
}

export class SessionService {
  private readonly sessions: ISessionRepository;
  private readonly users: IUserRepository;
  private readonly friends: FriendService;
  private readonly iceServers: IceServerConfig[];
  private readonly sessionTtlSeconds: number;
  private readonly inviteTtlSeconds: number;
  private readonly notifier: SessionEventNotifier;

  constructor(deps: {
    sessions: ISessionRepository;
    users: IUserRepository;
    friends: FriendService;
    iceServers: IceServerConfig[];
    sessionTtlSeconds: number;
    inviteTtlSeconds: number;
    notifier?: SessionEventNotifier;
  }) {
    this.sessions = deps.sessions;
    this.users = deps.users;
    this.friends = deps.friends;
    this.iceServers = deps.iceServers;
    this.sessionTtlSeconds = deps.sessionTtlSeconds;
    this.inviteTtlSeconds = deps.inviteTtlSeconds;
    this.notifier = deps.notifier ?? {
      isOnline: () => false,
      sendSessionInvite: () => {},
      notifySessionClosed: () => {},
      notifyPeerLeft: () => {},
    };
  }

  public createSession(hostUserId: string, params: CreateSessionParams = {}): CreateSessionResult {
    const driverModeRaw = params.driverMode ?? 'remote-play-lan';
    if (typeof driverModeRaw !== 'string' || !VALID_DRIVER_MODES.has(driverModeRaw)) {
      throw new ValidationError(
        `driverMode must be one of: ${Array.from(VALID_DRIVER_MODES).join(', ')}.`,
      );
    }

    const consoleTypeRaw = params.consoleType ?? 'ps5';
    if (typeof consoleTypeRaw !== 'string' || !VALID_CONSOLE_TYPES.has(consoleTypeRaw)) {
      throw new ValidationError('consoleType must be "ps4" or "ps5".');
    }

    let consoleName: string | null = null;
    if (params.consoleName !== undefined && params.consoleName !== null) {
      if (typeof params.consoleName !== 'string') {
        throw new ValidationError('consoleName must be a string.');
      }
      const trimmed = params.consoleName.trim();
      if (trimmed.length > 64) {
        throw new ValidationError('consoleName must be at most 64 characters.');
      }
      consoleName = trimmed.length > 0 ? trimmed : null;
    }

    const nowMs = Date.now();
    const createdAt = new Date(nowMs).toISOString();
    const expiresAt = new Date(nowMs + this.sessionTtlSeconds * 1000).toISOString();

    let joinCode = '';
    for (let attempt = 0; attempt < 16; attempt++) {
      const candidate = generateSessionCode(6);
      if (!this.sessions.findActiveByCode(candidate, createdAt)) {
        joinCode = candidate;
        break;
      }
    }
    if (!joinCode) {
      throw new ConflictError('Failed to allocate a unique session code. Please retry.');
    }

    const hostTicket = randomBytes(24).toString('base64url');
    const record = this.sessions.create({
      id: randomUUID(),
      joinCode,
      hostUserId,
      hostTicketHash: sha256Hex(hostTicket),
      driverMode: driverModeRaw as DriverMode,
      consoleType: consoleTypeRaw as ConsoleType,
      consoleName,
      createdAt,
      expiresAt,
    });

    const view = this.toView(record);
    return {
      sessionId: record.id,
      joinCode: record.joinCode,
      hostTicket,
      session: view,
      iceServers: this.iceServers,
    };
  }

  public joinByCode(userId: string, rawCode: string): JoinSessionResult {
    let joinCode: string;
    try {
      joinCode = assertValidSessionCode(rawCode, 6);
    } catch (error) {
      if (error instanceof ProtocolValidationError) {
        throw new ValidationError('Session code must be 6 valid Crockford Base32 characters.');
      }
      throw error;
    }

    const nowIso = new Date().toISOString();
    const session = this.sessions.findActiveByCode(joinCode, nowIso);
    if (!session) {
      throw new NotFoundError('No active session found for that code.', 'SESSION_NOT_FOUND');
    }
    if (session.hostUserId === userId) {
      throw new ValidationError('You cannot join your own session as the remote peer.');
    }
    if (session.peerUserId && session.peerUserId !== userId) {
      throw new ConflictError('This session already has an active remote player.', 'SESSION_FULL');
    }

    const peerTicket = randomBytes(24).toString('base64url');
    const updated = this.sessions.setPeer(session.id, userId, sha256Hex(peerTicket), nowIso);
    if (!updated) {
      throw new NotFoundError('Session is no longer active.', 'SESSION_CLOSED');
    }

    // Mark any pending invite as accepted.
    const existingInvite = this.sessions.findInviteForUser(session.id, userId);
    if (existingInvite && existingInvite.status === 'pending') {
      this.sessions.updateInviteStatus(existingInvite.id, 'accepted', nowIso);
    }

    return {
      sessionId: updated.id,
      peerTicket,
      session: this.toView(updated),
      iceServers: this.iceServers,
    };
  }

  public getSession(userId: string, sessionId: string): SessionView {
    const session = this.sessions.findById(sessionId);
    if (!session) {
      throw new NotFoundError('Session not found.', 'SESSION_NOT_FOUND');
    }
    const isHost = session.hostUserId === userId;
    const isPeer = session.peerUserId === userId;
    const hasInvite = this.sessions.findInviteForUser(sessionId, userId) !== null;
    if (!isHost && !isPeer && !hasInvite) {
      throw new ForbiddenError('You do not have access to this session.');
    }
    return this.toView(session);
  }

  public listPendingInvites(userId: string): SessionInviteView[] {
    const nowIso = new Date().toISOString();
    const rows = this.sessions.listPendingInvitesForUser(userId, nowIso);
    return rows.map(({ invite, session, inviter }) => ({
      id: invite.id,
      sessionId: session.id,
      joinCode: session.joinCode,
      inviter: toPublicUser(inviter, this.notifier.isOnline(inviter.id)),
      status: invite.status,
      driverMode: session.driverMode,
      consoleType: session.consoleType,
      consoleName: session.consoleName,
      createdAt: invite.createdAt,
      expiresAt: invite.expiresAt,
    }));
  }

  public inviteFriend(hostUserId: string, sessionId: string, friendUserId: string): SessionInviteView {
    const session = this.sessions.findById(sessionId);
    if (!session) {
      throw new NotFoundError('Session not found.', 'SESSION_NOT_FOUND');
    }
    if (session.hostUserId !== hostUserId) {
      throw new ForbiddenError('Only the session host can send invitations.');
    }
    if (session.status === 'closed' || Date.parse(session.expiresAt) <= Date.now()) {
      throw new ConflictError('Cannot invite friends to a closed or expired session.', 'SESSION_CLOSED');
    }
    if (friendUserId === hostUserId) {
      throw new ValidationError('You cannot invite yourself.');
    }
    const friendUser = this.users.findById(friendUserId);
    if (!friendUser) {
      throw new NotFoundError('Invited user not found.', 'USER_NOT_FOUND');
    }
    if (!this.friends.areAcceptedFriends(hostUserId, friendUserId)) {
      throw new ForbiddenError('You can only invite accepted friends to a private session.', 'NOT_FRIENDS');
    }

    const nowMs = Date.now();
    const createdAt = new Date(nowMs).toISOString();
    const expiresAt = new Date(
      Math.min(Date.parse(session.expiresAt), nowMs + this.inviteTtlSeconds * 1000),
    ).toISOString();

    const invite = this.sessions.createInvite({
      id: randomUUID(),
      sessionId: session.id,
      inviterUserId: hostUserId,
      inviteeUserId: friendUserId,
      createdAt,
      expiresAt,
    });

    const hostUser = this.users.findById(hostUserId);
    const inviterProfile: PublicUserProfile = hostUser
      ? toPublicUser(hostUser, this.notifier.isOnline(hostUserId))
      : {
          id: hostUserId,
          username: 'unknown',
          displayName: 'Host',
          bio: '',
          avatarUrl: null,
          lastSeenAt: null,
          online: this.notifier.isOnline(hostUserId),
        };

    const view: SessionInviteView = {
      id: invite.id,
      sessionId: session.id,
      joinCode: session.joinCode,
      inviter: inviterProfile,
      status: invite.status,
      driverMode: session.driverMode,
      consoleType: session.consoleType,
      consoleName: session.consoleName,
      createdAt: invite.createdAt,
      expiresAt: invite.expiresAt,
    };

    this.notifier.sendSessionInvite(friendUserId, {
      type: 'session_invite',
      inviteId: invite.id,
      sessionId: session.id,
      joinCode: session.joinCode,
      fromUser: inviterProfile,
      driverMode: session.driverMode,
      consoleType: session.consoleType,
      consoleName: session.consoleName,
      createdAt: invite.createdAt,
      expiresAt: invite.expiresAt,
    });

    return view;
  }

  public ackInvite(userId: string, sessionId: string, accepted: boolean): void {
    const invite = this.sessions.findInviteForUser(sessionId, userId);
    if (!invite || invite.status !== 'pending') return;
    this.sessions.updateInviteStatus(
      invite.id,
      accepted ? 'accepted' : 'declined',
      new Date().toISOString(),
    );
  }

  public leaveSession(userId: string, sessionId: string): SessionView {
    const session = this.sessions.findById(sessionId);
    if (!session) {
      throw new NotFoundError('Session not found.', 'SESSION_NOT_FOUND');
    }
    const nowIso = new Date().toISOString();

    if (session.hostUserId === userId) {
      const closed = this.sessions.close(session.id, nowIso);
      this.notifier.notifySessionClosed(session.id, 'host_left');
      return this.toView(closed ?? session);
    }

    if (session.peerUserId === userId) {
      const updated = this.sessions.clearPeer(session.id, nowIso);
      this.notifier.notifyPeerLeft(session.id, userId, 'peer', 'left');
      return this.toView(updated ?? session);
    }

    throw new ForbiddenError('You are not a participant in this session.');
  }

  public closeSession(userId: string, sessionId: string): void {
    const session = this.sessions.findById(sessionId);
    if (!session) {
      throw new NotFoundError('Session not found.', 'SESSION_NOT_FOUND');
    }
    if (session.hostUserId !== userId) {
      throw new ForbiddenError('Only the session host can close this session.');
    }
    if (session.status !== 'closed') {
      this.sessions.close(session.id, new Date().toISOString());
      this.notifier.notifySessionClosed(session.id, 'closed_by_host');
    }
  }

  /**
   * Authorizes a WebSocket connection attempting to join a session signaling/relay room.
   * Prevents unauthorized users and cross-session spoofing.
   */
  public authorizeRoomJoin(
    userId: string,
    sessionId: string,
    ticket?: string,
  ): { role: 'host' | 'peer'; session: SessionRecord } {
    const session = this.sessions.findById(sessionId);
    if (!session) {
      throw new NotFoundError('Session not found.', 'SESSION_NOT_FOUND');
    }
    if (session.status === 'closed' || Date.parse(session.expiresAt) <= Date.now()) {
      throw new ForbiddenError('Session is closed or expired.', 'SESSION_CLOSED');
    }

    if (session.hostUserId === userId) {
      if (ticket !== undefined && !constantTimeHexMatch(sha256Hex(ticket), session.hostTicketHash)) {
        throw new ForbiddenError('Invalid host session ticket.', 'INVALID_TICKET');
      }
      return { role: 'host', session };
    }

    if (session.peerUserId === userId && session.peerTicketHash) {
      if (ticket !== undefined && !constantTimeHexMatch(sha256Hex(ticket), session.peerTicketHash)) {
        throw new ForbiddenError('Invalid peer session ticket.', 'INVALID_TICKET');
      }
      return { role: 'peer', session };
    }

    throw new ForbiddenError('Not authorized to join this session room.', 'FORBIDDEN_ROOM_JOIN');
  }

  private toView(record: SessionRecord): SessionView {
    const hostUser = this.users.findById(record.hostUserId);
    const peerUser = record.peerUserId ? this.users.findById(record.peerUserId) : null;
    const missingHost: PublicUserProfile = {
      id: record.hostUserId,
      username: 'unknown',
      displayName: 'Host',
      bio: '',
      avatarUrl: null,
      lastSeenAt: null,
      online: this.notifier.isOnline(record.hostUserId),
    };
    return {
      id: record.id,
      joinCode: record.joinCode,
      hostUserId: record.hostUserId,
      peerUserId: record.peerUserId,
      host: hostUser ? toPublicUser(hostUser, this.notifier.isOnline(hostUser.id)) : missingHost,
      peer: peerUser ? toPublicUser(peerUser, this.notifier.isOnline(peerUser.id)) : null,
      status: record.status,
      driverMode: record.driverMode,
      consoleType: record.consoleType,
      consoleName: record.consoleName,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      peerJoinedAt: record.peerJoinedAt,
      expiresAt: record.expiresAt,
      closedAt: record.closedAt,
    };
  }
}
