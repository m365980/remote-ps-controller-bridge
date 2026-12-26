import type {
  CreateSessionInput,
  CreateSessionInviteInput,
  ISessionRepository,
} from './interfaces.js';
import type { SqliteDatabase } from './SqliteDatabase.js';
import type {
  ConsoleType,
  DriverMode,
  SessionInviteRecord,
  SessionInviteStatus,
  SessionRecord,
  SessionStatus,
  UserRecord,
} from '../types.js';

interface SessionRow {
  id: string;
  join_code: string;
  host_user_id: string;
  peer_user_id: string | null;
  host_ticket_hash: string;
  peer_ticket_hash: string | null;
  status: SessionStatus;
  driver_mode: DriverMode;
  console_type: ConsoleType;
  console_name: string | null;
  created_at: string;
  updated_at: string;
  peer_joined_at: string | null;
  expires_at: string;
  closed_at: string | null;
}

interface SessionInviteRow {
  id: string;
  session_id: string;
  inviter_user_id: string;
  invitee_user_id: string;
  status: SessionInviteStatus;
  created_at: string;
  updated_at: string;
  expires_at: string;
}

interface JoinedInviteRow extends SessionInviteRow {
  s_id: string;
  s_join_code: string;
  s_host_user_id: string;
  s_peer_user_id: string | null;
  s_host_ticket_hash: string;
  s_peer_ticket_hash: string | null;
  s_status: SessionStatus;
  s_driver_mode: DriverMode;
  s_console_type: ConsoleType;
  s_console_name: string | null;
  s_created_at: string;
  s_updated_at: string;
  s_peer_joined_at: string | null;
  s_expires_at: string;
  s_closed_at: string | null;
  u_id: string;
  u_username: string;
  u_email: string;
  u_password_hash: string;
  u_display_name: string;
  u_bio: string;
  u_avatar_url: string | null;
  u_created_at: string;
  u_updated_at: string;
  u_last_seen_at: string | null;
}

function mapSession(row: SessionRow): SessionRecord {
  return {
    id: row.id,
    joinCode: row.join_code,
    hostUserId: row.host_user_id,
    peerUserId: row.peer_user_id,
    hostTicketHash: row.host_ticket_hash,
    peerTicketHash: row.peer_ticket_hash,
    status: row.status,
    driverMode: row.driver_mode,
    consoleType: row.console_type,
    consoleName: row.console_name,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    peerJoinedAt: row.peer_joined_at,
    expiresAt: row.expires_at,
    closedAt: row.closed_at,
  };
}

function mapInvite(row: SessionInviteRow): SessionInviteRecord {
  return {
    id: row.id,
    sessionId: row.session_id,
    inviterUserId: row.inviter_user_id,
    inviteeUserId: row.invitee_user_id,
    status: row.status,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    expiresAt: row.expires_at,
  };
}

export class SqliteSessionRepository implements ISessionRepository {
  private readonly sqlite: SqliteDatabase;

  constructor(sqlite: SqliteDatabase) {
    this.sqlite = sqlite;
  }

  public create(input: CreateSessionInput): SessionRecord {
    this.sqlite.db
      .prepare(`
        INSERT INTO sessions (
          id, join_code, host_user_id, peer_user_id, host_ticket_hash, peer_ticket_hash,
          status, driver_mode, console_type, console_name,
          created_at, updated_at, peer_joined_at, expires_at, closed_at
        ) VALUES (?, ?, ?, NULL, ?, NULL, 'waiting', ?, ?, ?, ?, ?, NULL, ?, NULL)
      `)
      .run(
        input.id,
        input.joinCode,
        input.hostUserId,
        input.hostTicketHash,
        input.driverMode,
        input.consoleType,
        input.consoleName,
        input.createdAt,
        input.createdAt,
        input.expiresAt,
      );
    const created = this.findById(input.id);
    if (!created) {
      throw new Error('Failed to retrieve newly created session');
    }
    return created;
  }

  public findById(id: string): SessionRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM sessions WHERE id = ?')
      .get(id) as SessionRow | undefined;
    return row ? mapSession(row) : null;
  }

  public findActiveByCode(joinCode: string, nowIso: string): SessionRecord | null {
    const row = this.sqlite.db
      .prepare(`
        SELECT * FROM sessions
        WHERE join_code = ?
          AND status <> 'closed'
          AND expires_at > ?
        ORDER BY created_at DESC
        LIMIT 1
      `)
      .get(joinCode, nowIso) as SessionRow | undefined;
    return row ? mapSession(row) : null;
  }

  public listByHost(hostUserId: string): SessionRecord[] {
    const rows = this.sqlite.db
      .prepare(`
        SELECT * FROM sessions
        WHERE host_user_id = ?
        ORDER BY created_at DESC
        LIMIT 50
      `)
      .all(hostUserId) as unknown as SessionRow[];
    return rows.map(mapSession);
  }

  public setPeer(
    sessionId: string,
    peerUserId: string,
    peerTicketHash: string,
    peerJoinedAt: string,
  ): SessionRecord | null {
    const result = this.sqlite.db
      .prepare(`
        UPDATE sessions
        SET peer_user_id = ?, peer_ticket_hash = ?, status = 'active',
            peer_joined_at = ?, updated_at = ?
        WHERE id = ? AND status <> 'closed'
      `)
      .run(peerUserId, peerTicketHash, peerJoinedAt, peerJoinedAt, sessionId);
    if (result.changes === 0) return null;
    return this.findById(sessionId);
  }

  public clearPeer(sessionId: string, updatedAt: string): SessionRecord | null {
    const result = this.sqlite.db
      .prepare(`
        UPDATE sessions
        SET peer_user_id = NULL, peer_ticket_hash = NULL, status = 'waiting',
            peer_joined_at = NULL, updated_at = ?
        WHERE id = ? AND status <> 'closed'
      `)
      .run(updatedAt, sessionId);
    if (result.changes === 0) return null;
    return this.findById(sessionId);
  }

  public updateStatus(
    sessionId: string,
    status: SessionStatus,
    updatedAt: string,
  ): SessionRecord | null {
    const result = this.sqlite.db
      .prepare('UPDATE sessions SET status = ?, updated_at = ? WHERE id = ?')
      .run(status, updatedAt, sessionId);
    if (result.changes === 0) return null;
    return this.findById(sessionId);
  }

  public close(sessionId: string, closedAt: string): SessionRecord | null {
    const result = this.sqlite.db
      .prepare(`
        UPDATE sessions
        SET status = 'closed', closed_at = ?, updated_at = ?
        WHERE id = ?
      `)
      .run(closedAt, closedAt, sessionId);
    if (result.changes === 0) return null;
    return this.findById(sessionId);
  }

  public createInvite(input: CreateSessionInviteInput): SessionInviteRecord {
    this.sqlite.db
      .prepare(`
        INSERT INTO session_invites (
          id, session_id, inviter_user_id, invitee_user_id, status, created_at, updated_at, expires_at
        ) VALUES (?, ?, ?, ?, 'pending', ?, ?, ?)
        ON CONFLICT(session_id, invitee_user_id) DO UPDATE SET
          status = 'pending',
          updated_at = excluded.updated_at,
          expires_at = excluded.expires_at
      `)
      .run(
        input.id,
        input.sessionId,
        input.inviterUserId,
        input.inviteeUserId,
        input.createdAt,
        input.createdAt,
        input.expiresAt,
      );
    const invite = this.findInviteForUser(input.sessionId, input.inviteeUserId);
    if (!invite) {
      throw new Error('Failed to retrieve session invite');
    }
    return invite;
  }

  public findInviteById(id: string): SessionInviteRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM session_invites WHERE id = ?')
      .get(id) as SessionInviteRow | undefined;
    return row ? mapInvite(row) : null;
  }

  public findInviteForUser(sessionId: string, inviteeUserId: string): SessionInviteRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM session_invites WHERE session_id = ? AND invitee_user_id = ?')
      .get(sessionId, inviteeUserId) as SessionInviteRow | undefined;
    return row ? mapInvite(row) : null;
  }

  public updateInviteStatus(
    inviteId: string,
    status: SessionInviteStatus,
    updatedAt: string,
  ): SessionInviteRecord | null {
    const result = this.sqlite.db
      .prepare('UPDATE session_invites SET status = ?, updated_at = ? WHERE id = ?')
      .run(status, updatedAt, inviteId);
    if (result.changes === 0) return null;
    return this.findInviteById(inviteId);
  }

  public listPendingInvitesForUser(
    userId: string,
    nowIso: string,
  ): Array<{ invite: SessionInviteRecord; session: SessionRecord; inviter: UserRecord }> {
    const rows = this.sqlite.db
      .prepare(`
        SELECT
          i.*,
          s.id AS s_id,
          s.join_code AS s_join_code,
          s.host_user_id AS s_host_user_id,
          s.peer_user_id AS s_peer_user_id,
          s.host_ticket_hash AS s_host_ticket_hash,
          s.peer_ticket_hash AS s_peer_ticket_hash,
          s.status AS s_status,
          s.driver_mode AS s_driver_mode,
          s.console_type AS s_console_type,
          s.console_name AS s_console_name,
          s.created_at AS s_created_at,
          s.updated_at AS s_updated_at,
          s.peer_joined_at AS s_peer_joined_at,
          s.expires_at AS s_expires_at,
          s.closed_at AS s_closed_at,
          u.id AS u_id,
          u.username AS u_username,
          u.email AS u_email,
          u.password_hash AS u_password_hash,
          u.display_name AS u_display_name,
          u.bio AS u_bio,
          u.avatar_url AS u_avatar_url,
          u.created_at AS u_created_at,
          u.updated_at AS u_updated_at,
          u.last_seen_at AS u_last_seen_at
        FROM session_invites i
        JOIN sessions s ON s.id = i.session_id
        JOIN users u ON u.id = i.inviter_user_id
        WHERE i.invitee_user_id = ?
          AND i.status = 'pending'
          AND i.expires_at > ?
          AND s.status <> 'closed'
          AND s.expires_at > ?
        ORDER BY i.created_at DESC
      `)
      .all(userId, nowIso, nowIso) as unknown as JoinedInviteRow[];

    return rows.map((row) => ({
      invite: mapInvite(row),
      session: {
        id: row.s_id,
        joinCode: row.s_join_code,
        hostUserId: row.s_host_user_id,
        peerUserId: row.s_peer_user_id,
        hostTicketHash: row.s_host_ticket_hash,
        peerTicketHash: row.s_peer_ticket_hash,
        status: row.s_status,
        driverMode: row.s_driver_mode,
        consoleType: row.s_console_type,
        consoleName: row.s_console_name,
        createdAt: row.s_created_at,
        updatedAt: row.s_updated_at,
        peerJoinedAt: row.s_peer_joined_at,
        expiresAt: row.s_expires_at,
        closedAt: row.s_closed_at,
      },
      inviter: {
        id: row.u_id,
        username: row.u_username,
        email: row.u_email,
        passwordHash: row.u_password_hash,
        displayName: row.u_display_name,
        bio: row.u_bio,
        avatarUrl: row.u_avatar_url,
        createdAt: row.u_created_at,
        updatedAt: row.u_updated_at,
        lastSeenAt: row.u_last_seen_at,
      },
    }));
  }
}
