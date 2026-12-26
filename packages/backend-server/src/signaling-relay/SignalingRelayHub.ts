import { randomUUID } from 'node:crypto';
import type { IncomingMessage } from 'node:http';
import type { Socket } from 'node:net';
import {
  TokenBucketRateLimiter,
  isCleartextHandshakeFrame,
  validateOpaqueEnvelopeForRelay,
} from '@ps-bridge/shared-protocol';
import { WebSocket, WebSocketServer, type RawData } from 'ws';
import type { JwtService } from '../auth/JwtService.js';
import { AppError } from '../errors.js';
import type { RoomRole, TransportMode } from '../types.js';
import type { RelayStats } from './types.js';

const MAX_JSON_CONTROL_BYTES = 32 * 1024;
const VALID_TRANSPORT_MODES: ReadonlySet<string> = new Set([
  'webrtc-udp',
  'ws-binary-relay',
  'udp-direct',
  'reconnecting',
]);

interface ClientConnection {
  readonly id: string;
  readonly userId: string;
  readonly username: string;
  readonly ws: WebSocket;
  roomId: string | null;
  role: RoomRole | null;
  lastErrorSentAtMs: number;
  isAlive: boolean;
}

interface SessionRoom {
  readonly sessionId: string;
  host: ClientConnection | null;
  peer: ClientConnection | null;
  readonly hostToPeerLimiter: TokenBucketRateLimiter;
  readonly peerToHostLimiter: TokenBucketRateLimiter;
}

export interface SignalingRelayHubDeps {
  jwt: JwtService;
  authorizeRoomJoin: (userId: string, sessionId: string, ticket?: string) => { role: RoomRole };
  getAcceptedFriendIds: (userId: string) => string[];
  onInviteAck: (userId: string, sessionId: string, accepted: boolean) => void;
  onUserSeen: (userId: string, isoTimestamp: string) => void;
  relayMaxPacketsPerSec: number;
  relayBurstPackets: number;
  logger: (level: 'info' | 'warn' | 'error', message: string, meta?: Record<string, unknown>) => void;
}

function rawDataToBuffer(data: RawData): Buffer {
  if (Buffer.isBuffer(data)) return data;
  if (Array.isArray(data)) return Buffer.concat(data);
  return Buffer.from(data);
}

function rejectUpgrade(socket: Socket, statusCode: number, reason: string): void {
  if (socket.destroyed) return;
  socket.write(
    `HTTP/1.1 ${statusCode} ${reason}\r\n` +
      'Connection: close\r\n' +
      'Content-Type: text/plain\r\n' +
      `Content-Length: ${Buffer.byteLength(reason)}\r\n\r\n` +
      reason,
  );
  socket.destroy();
}

export class SignalingRelayHub {
  private readonly wss: WebSocketServer;
  private readonly deps: SignalingRelayHubDeps;
  private readonly clients = new Map<string, ClientConnection>();
  private readonly userSockets = new Map<string, Set<ClientConnection>>();
  private readonly rooms = new Map<string, SessionRoom>();
  private readonly heartbeatTimer: NodeJS.Timeout;

  private binaryRelayed = 0;
  private binaryDroppedInvalid = 0;
  private binaryDroppedRateLimit = 0;
  private bytesRelayed = 0;

  constructor(deps: SignalingRelayHubDeps) {
    this.deps = deps;
    this.wss = new WebSocketServer({
      noServer: true,
      perMessageDeflate: false,
      maxPayload: 64 * 1024,
    });

    this.heartbeatTimer = setInterval(() => {
      for (const client of this.clients.values()) {
        if (!client.isAlive) {
          client.ws.terminate();
          continue;
        }
        client.isAlive = false;
        if (client.ws.readyState === WebSocket.OPEN) {
          client.ws.ping();
        }
      }
    }, 30_000);
    this.heartbeatTimer.unref?.();
  }

  public handleUpgrade(req: IncomingMessage, socket: Socket, head: Buffer): void {
    const reqUrl = new URL(req.url ?? '/', 'http://localhost');
    if (reqUrl.pathname !== '/ws') {
      rejectUpgrade(socket, 404, 'Not Found');
      return;
    }

    let token = reqUrl.searchParams.get('token')?.trim() ?? '';
    if (!token) {
      const authHeader = req.headers['authorization'];
      if (typeof authHeader === 'string') {
        const match = /^Bearer\s+(.+)$/i.exec(authHeader.trim());
        token = match?.[1]?.trim() ?? '';
      }
    }

    if (!token) {
      rejectUpgrade(socket, 401, 'Missing Token');
      return;
    }

    let userId: string;
    let username: string;
    try {
      const claims = this.deps.jwt.verifyAccessToken(token);
      userId = claims.sub;
      username = claims.username;
    } catch {
      rejectUpgrade(socket, 401, 'Unauthorized');
      return;
    }

    // Disable Nagle's algorithm for minimal binary relay latency.
    socket.setNoDelay(true);

    this.wss.handleUpgrade(req, socket, head, (ws) => {
      this.onConnection(ws, userId, username);
    });
  }

  public isUserOnline(userId: string): boolean {
    const set = this.userSockets.get(userId);
    return set !== undefined && set.size > 0;
  }

  public sendToUser(userId: string, payload: Record<string, unknown>): void {
    const sockets = this.userSockets.get(userId);
    if (!sockets || sockets.size === 0) return;
    const serialized = JSON.stringify(payload);
    for (const client of sockets) {
      this.sendRawJson(client.ws, serialized);
    }
  }

  public notifySessionClosed(sessionId: string, reason: string): void {
    const room = this.rooms.get(sessionId);
    if (!room) return;
    const payload = JSON.stringify({ type: 'session_closed', sessionId, reason });
    if (room.host) {
      this.sendRawJson(room.host.ws, payload);
      room.host.roomId = null;
      room.host.role = null;
    }
    if (room.peer) {
      this.sendRawJson(room.peer.ws, payload);
      room.peer.roomId = null;
      room.peer.role = null;
    }
    this.rooms.delete(sessionId);
  }

  public notifyPeerLeft(sessionId: string, userId: string, role: RoomRole, reason: string): void {
    const room = this.rooms.get(sessionId);
    if (!room) return;
    const target = role === 'peer' ? room.host : room.peer;
    if (target) {
      this.sendJson(target.ws, { type: 'peer_left', sessionId, userId, role, reason });
    }
    if (role === 'peer' && room.peer?.userId === userId) {
      room.peer.roomId = null;
      room.peer.role = null;
      room.peer = null;
    }
    this.cleanupRoomIfEmpty(room);
  }

  public getStats(): RelayStats {
    return {
      activeRooms: this.rooms.size,
      connectedSockets: this.clients.size,
      onlineUsers: this.userSockets.size,
      binaryRelayed: this.binaryRelayed,
      binaryDroppedInvalid: this.binaryDroppedInvalid,
      binaryDroppedRateLimit: this.binaryDroppedRateLimit,
      bytesRelayed: this.bytesRelayed,
    };
  }

  public async close(): Promise<void> {
    clearInterval(this.heartbeatTimer);
    for (const client of this.clients.values()) {
      client.ws.close(1001, 'Server shutting down');
    }
    this.clients.clear();
    this.userSockets.clear();
    this.rooms.clear();
    await new Promise<void>((resolve) => {
      this.wss.close(() => resolve());
    });
  }

  private onConnection(ws: WebSocket, userId: string, username: string): void {
    const client: ClientConnection = {
      id: randomUUID(),
      userId,
      username,
      ws,
      roomId: null,
      role: null,
      lastErrorSentAtMs: 0,
      isAlive: true,
    };

    const wasOffline = !this.isUserOnline(userId);
    this.clients.set(client.id, client);
    let set = this.userSockets.get(userId);
    if (!set) {
      set = new Set();
      this.userSockets.set(userId, set);
    }
    set.add(client);

    const nowIso = new Date().toISOString();
    this.deps.onUserSeen(userId, nowIso);

    this.sendJson(ws, {
      type: 'welcome',
      userId,
      username,
      connectionId: client.id,
      serverTs: Date.now(),
    });

    if (wasOffline) {
      this.broadcastPresenceToFriends(userId, true, nowIso);
    }

    ws.on('pong', () => {
      client.isAlive = true;
    });

    ws.on('message', (data, isBinary) => {
      if (isBinary) {
        this.handleBinaryFrame(client, data);
      } else {
        this.handleControlMessage(client, data);
      }
    });

    ws.on('close', () => {
      this.onDisconnect(client);
    });

    ws.on('error', (err) => {
      this.deps.logger('warn', 'WebSocket client error', {
        connectionId: client.id,
        userId: client.userId,
        error: err.message,
      });
    });
  }

  private onDisconnect(client: ClientConnection): void {
    this.detachFromRoom(client, 'disconnected');
    this.clients.delete(client.id);

    const set = this.userSockets.get(client.userId);
    if (set) {
      set.delete(client);
      if (set.size === 0) {
        this.userSockets.delete(client.userId);
        const nowIso = new Date().toISOString();
        this.deps.onUserSeen(client.userId, nowIso);
        this.broadcastPresenceToFriends(client.userId, false, nowIso);
      }
    }
  }

  private broadcastPresenceToFriends(userId: string, online: boolean, lastSeenAt: string): void {
    const friendIds = this.deps.getAcceptedFriendIds(userId);
    if (friendIds.length === 0) return;
    const payload = JSON.stringify({
      type: 'friend_presence',
      userId,
      online,
      lastSeenAt,
    });
    for (const friendId of friendIds) {
      const sockets = this.userSockets.get(friendId);
      if (!sockets) continue;
      for (const socket of sockets) {
        this.sendRawJson(socket.ws, payload);
      }
    }
  }

  /**
   * ZERO-KNOWLEDGE BINARY HOT PATH:
   * - Validates envelope size bounds (36..140B), magic 0x4550, version 0x01, length match
   *   OR cleartext X25519 handshake frames (0x5053, 0x20/72B or 0x21/104B).
   * - Enforces per-session-direction TokenBucketRateLimiter (300 pkt/s, burst 32).
   * - Forwards the exact opaque Buffer without decrypting or inspecting payload bytes.
   */
  private handleBinaryFrame(client: ClientConnection, rawData: RawData): void {
    if (!client.roomId || !client.role) {
      this.binaryDroppedInvalid++;
      this.sendRateLimitedError(client, 'NOT_IN_ROOM', 'Join a session room before sending binary frames.');
      return;
    }

    const room = this.rooms.get(client.roomId);
    if (!room) {
      this.binaryDroppedInvalid++;
      return;
    }

    const buf = rawDataToBuffer(rawData);
    const isHandshake = isCleartextHandshakeFrame(buf);
    if (!isHandshake) {
      try {
        validateOpaqueEnvelopeForRelay(buf);
      } catch {
        this.binaryDroppedInvalid++;
        this.sendRateLimitedError(
          client,
          'INVALID_BINARY_FRAME',
          'Dropped malformed or out-of-bounds binary relay frame.',
        );
        return;
      }
    }

    const limiter = client.role === 'host' ? room.hostToPeerLimiter : room.peerToHostLimiter;
    if (!limiter.consume(1)) {
      this.binaryDroppedRateLimit++;
      this.sendRateLimitedError(
        client,
        'RATE_LIMITED',
        'Binary relay rate limit exceeded (300 pkt/s, burst 32).',
      );
      return;
    }

    const target = client.role === 'host' ? room.peer : room.host;
    if (!target || target.ws.readyState !== WebSocket.OPEN) {
      return;
    }

    target.ws.send(buf, { binary: true, compress: false });
    this.binaryRelayed++;
    this.bytesRelayed += buf.byteLength;
  }

  private handleControlMessage(client: ClientConnection, rawData: RawData): void {
    const buf = rawDataToBuffer(rawData);
    if (buf.byteLength > MAX_JSON_CONTROL_BYTES) {
      this.sendError(client.ws, 'PAYLOAD_TOO_LARGE', 'Control message exceeds 32 KB limit.');
      return;
    }

    let parsed: unknown;
    try {
      parsed = JSON.parse(buf.toString('utf8'));
    } catch {
      this.sendError(client.ws, 'INVALID_JSON', 'Control message must be valid JSON.');
      return;
    }

    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
      this.sendError(client.ws, 'INVALID_MESSAGE', 'Control message must be a JSON object.');
      return;
    }

    const msg = parsed as Record<string, unknown>;
    const type = msg['type'];
    if (typeof type !== 'string') {
      this.sendError(client.ws, 'INVALID_MESSAGE', 'Control message is missing "type".');
      return;
    }

    switch (type) {
      case 'join_room':
        this.handleJoinRoom(client, msg);
        return;
      case 'leave_room':
        this.handleLeaveRoom(client, msg);
        return;
      case 'webrtc_offer':
      case 'webrtc_answer':
      case 'ice_candidate':
      case 'transport_mode':
        this.handleRelayedSignaling(client, type, msg);
        return;
      case 'session_invite_ack':
        this.handleInviteAck(client, msg);
        return;
      case 'presence_ping':
        this.sendJson(client.ws, {
          type: 'presence_pong',
          ...(typeof msg['clientTs'] === 'number' ? { clientTs: msg['clientTs'] } : {}),
          serverTs: Date.now(),
        });
        return;
      default:
        this.sendError(client.ws, 'UNKNOWN_MESSAGE_TYPE', `Unsupported control message type: ${type}`, type);
    }
  }

  private handleJoinRoom(client: ClientConnection, msg: Record<string, unknown>): void {
    const sessionId = typeof msg['sessionId'] === 'string' ? msg['sessionId'].trim() : '';
    const ticket = typeof msg['ticket'] === 'string' ? msg['ticket'].trim() : undefined;
    if (!sessionId) {
      this.sendError(client.ws, 'VALIDATION_ERROR', 'join_room requires sessionId.', 'join_room');
      return;
    }

    let role: RoomRole;
    try {
      role = this.deps.authorizeRoomJoin(client.userId, sessionId, ticket).role;
    } catch (error) {
      if (error instanceof AppError) {
        this.sendError(client.ws, error.code, error.message, 'join_room');
      } else {
        this.sendError(client.ws, 'FORBIDDEN_ROOM_JOIN', 'Not authorized to join room.', 'join_room');
      }
      return;
    }

    if (client.roomId && client.roomId !== sessionId) {
      this.detachFromRoom(client, 'switched_room');
    }

    let room = this.rooms.get(sessionId);
    if (!room) {
      room = {
        sessionId,
        host: null,
        peer: null,
        hostToPeerLimiter: new TokenBucketRateLimiter({
          ratePerSecond: this.deps.relayMaxPacketsPerSec,
          burstCapacity: this.deps.relayBurstPackets,
        }),
        peerToHostLimiter: new TokenBucketRateLimiter({
          ratePerSecond: this.deps.relayMaxPacketsPerSec,
          burstCapacity: this.deps.relayBurstPackets,
        }),
      };
      this.rooms.set(sessionId, room);
    }

    // If a previous socket holds the same role slot, cleanly supersede it.
    const existing = role === 'host' ? room.host : room.peer;
    if (existing && existing.id !== client.id) {
      existing.roomId = null;
      existing.role = null;
      this.sendError(existing.ws, 'SLOT_REPLACED', 'Another connection joined this session role.');
    }

    if (role === 'host') {
      room.host = client;
    } else {
      room.peer = client;
    }
    client.roomId = sessionId;
    client.role = role;

    const counterpart = role === 'host' ? room.peer : room.host;
    this.sendJson(client.ws, {
      type: 'room_joined',
      sessionId,
      role,
      peerConnected: counterpart !== null && counterpart.ws.readyState === WebSocket.OPEN,
    });

    if (counterpart && counterpart.ws.readyState === WebSocket.OPEN) {
      this.sendJson(counterpart.ws, {
        type: 'peer_joined',
        sessionId,
        userId: client.userId,
        username: client.username,
        role,
      });
    }
  }

  private handleLeaveRoom(client: ClientConnection, msg: Record<string, unknown>): void {
    const requestedSessionId = typeof msg['sessionId'] === 'string' ? msg['sessionId'].trim() : undefined;
    if (requestedSessionId && client.roomId && requestedSessionId !== client.roomId) {
      this.sendError(client.ws, 'SESSION_MISMATCH', 'Cannot leave a room you have not joined.', 'leave_room');
      return;
    }
    const previousRoomId = client.roomId;
    this.detachFromRoom(client, 'left');
    if (previousRoomId) {
      this.sendJson(client.ws, { type: 'room_left', sessionId: previousRoomId });
    }
  }

  private handleRelayedSignaling(
    client: ClientConnection,
    type: 'webrtc_offer' | 'webrtc_answer' | 'ice_candidate' | 'transport_mode',
    msg: Record<string, unknown>,
  ): void {
    const sessionId = typeof msg['sessionId'] === 'string' ? msg['sessionId'].trim() : '';
    if (!client.roomId || !client.role) {
      this.sendError(client.ws, 'NOT_IN_ROOM', `Join a session room before sending ${type}.`, type);
      return;
    }
    if (sessionId && sessionId !== client.roomId) {
      this.sendError(client.ws, 'SESSION_MISMATCH', 'Cross-session signaling is forbidden.', type);
      return;
    }

    const room = this.rooms.get(client.roomId);
    if (!room) return;
    const target = client.role === 'host' ? room.peer : room.host;

    let forwardPayload: Record<string, unknown>;
    if (type === 'webrtc_offer' || type === 'webrtc_answer') {
      if (msg['sdp'] === undefined || msg['sdp'] === null) {
        this.sendError(client.ws, 'VALIDATION_ERROR', `${type} requires "sdp".`, type);
        return;
      }
      forwardPayload = {
        type,
        sessionId: client.roomId,
        fromUserId: client.userId,
        fromRole: client.role,
        sdp: msg['sdp'],
      };
    } else if (type === 'ice_candidate') {
      if (msg['candidate'] === undefined || msg['candidate'] === null) {
        this.sendError(client.ws, 'VALIDATION_ERROR', 'ice_candidate requires "candidate".', type);
        return;
      }
      forwardPayload = {
        type,
        sessionId: client.roomId,
        fromUserId: client.userId,
        fromRole: client.role,
        candidate: msg['candidate'],
      };
    } else {
      const mode = msg['mode'];
      if (typeof mode !== 'string' || !VALID_TRANSPORT_MODES.has(mode)) {
        this.sendError(client.ws, 'VALIDATION_ERROR', 'Invalid transport_mode value.', type);
        return;
      }
      forwardPayload = {
        type,
        sessionId: client.roomId,
        fromUserId: client.userId,
        fromRole: client.role,
        mode: mode as TransportMode,
      };
    }

    if (target && target.ws.readyState === WebSocket.OPEN) {
      this.sendJson(target.ws, forwardPayload);
    }
  }

  private handleInviteAck(client: ClientConnection, msg: Record<string, unknown>): void {
    const sessionId = typeof msg['sessionId'] === 'string' ? msg['sessionId'].trim() : '';
    const accepted = msg['accepted'];
    if (!sessionId || typeof accepted !== 'boolean') {
      this.sendError(
        client.ws,
        'VALIDATION_ERROR',
        'session_invite_ack requires sessionId and boolean accepted.',
        'session_invite_ack',
      );
      return;
    }
    this.deps.onInviteAck(client.userId, sessionId, accepted);
  }

  private detachFromRoom(client: ClientConnection, reason: string): void {
    if (!client.roomId || !client.role) return;
    const room = this.rooms.get(client.roomId);
    const roomId = client.roomId;
    const role = client.role;
    client.roomId = null;
    client.role = null;
    if (!room) return;

    if (role === 'host' && room.host?.id === client.id) {
      room.host = null;
    } else if (role === 'peer' && room.peer?.id === client.id) {
      room.peer = null;
    } else {
      return;
    }

    const counterpart = role === 'host' ? room.peer : room.host;
    if (counterpart && counterpart.ws.readyState === WebSocket.OPEN) {
      this.sendJson(counterpart.ws, {
        type: 'peer_left',
        sessionId: roomId,
        userId: client.userId,
        role,
        reason,
      });
    }
    this.cleanupRoomIfEmpty(room);
  }

  private cleanupRoomIfEmpty(room: SessionRoom): void {
    if (!room.host && !room.peer) {
      this.rooms.delete(room.sessionId);
    }
  }

  private sendRateLimitedError(client: ClientConnection, code: string, message: string): void {
    const nowMs = Date.now();
    if (nowMs - client.lastErrorSentAtMs < 250) return;
    client.lastErrorSentAtMs = nowMs;
    this.sendError(client.ws, code, message);
  }

  private sendError(ws: WebSocket, code: string, message: string, requestType?: string): void {
    this.sendJson(ws, {
      type: 'error',
      code,
      message,
      ...(requestType ? { requestType } : {}),
    });
  }

  private sendJson(ws: WebSocket, payload: Record<string, unknown>): void {
    this.sendRawJson(ws, JSON.stringify(payload));
  }

  private sendRawJson(ws: WebSocket, serialized: string): void {
    if (ws.readyState === WebSocket.OPEN) {
      ws.send(serialized, { binary: false, compress: false });
    }
  }
}
