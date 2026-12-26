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
import type {
  CreateRefreshTokenInput,
  CreateSessionInput,
  CreateSessionInviteInput,
  CreateUserInput,
  UpdateUserProfileInput,
} from './interfaces.js';

/**
 * Minimal parameterized PostgreSQL query executor interface compatible with `pg.Pool`
 * and `pg.PoolClient`. Avoids taking a hard runtime dependency on `pg` in default
 * SQLite deployments while providing full production PostgreSQL repository logic.
 */
export interface PgQueryResult<R extends Record<string, unknown> = Record<string, unknown>> {
  rows: R[];
  rowCount: number | null;
}

export interface PgQueryExecutor {
  query<R extends Record<string, unknown> = Record<string, unknown>>(
    text: string,
    params?: readonly unknown[],
  ): Promise<PgQueryResult<R>>;
}

export interface PgPoolLike extends PgQueryExecutor {
  connect?(): Promise<PgQueryExecutor & { release(err?: Error | boolean): void }>;
  end?(): Promise<void>;
}

export interface AsyncUserRepository {
  create(input: CreateUserInput): Promise<UserRecord>;
  findById(id: string): Promise<UserRecord | null>;
  findByUsername(username: string): Promise<UserRecord | null>;
  findByEmail(email: string): Promise<UserRecord | null>;
  search(query: string, excludeUserId: string, limit?: number): Promise<UserRecord[]>;
  updateProfile(id: string, patch: UpdateUserProfileInput): Promise<UserRecord | null>;
  updateLastSeen(id: string, isoTimestamp: string): Promise<void>;
}

export interface AsyncFriendRepository {
  createRequest(input: {
    id: string;
    requesterId: string;
    addresseeId: string;
    createdAt: string;
  }): Promise<FriendshipRecord>;
  findById(id: string): Promise<FriendshipRecord | null>;
  findBetweenUsers(userA: string, userB: string): Promise<FriendshipRecord | null>;
  listForUser(userId: string): Promise<Array<{ friendship: FriendshipRecord; peer: UserRecord }>>;
  listAcceptedFriendIds(userId: string): Promise<string[]>;
  updateStatus(id: string, status: FriendshipStatus, updatedAt: string): Promise<FriendshipRecord | null>;
  delete(id: string): Promise<boolean>;
}

export interface AsyncSessionRepository {
  create(input: CreateSessionInput): Promise<SessionRecord>;
  findById(id: string): Promise<SessionRecord | null>;
  findActiveByCode(joinCode: string, nowIso: string): Promise<SessionRecord | null>;
  listByHost(hostUserId: string): Promise<SessionRecord[]>;
  setPeer(
    sessionId: string,
    peerUserId: string,
    peerTicketHash: string,
    peerJoinedAt: string,
  ): Promise<SessionRecord | null>;
  clearPeer(sessionId: string, updatedAt: string): Promise<SessionRecord | null>;
  updateStatus(sessionId: string, status: SessionStatus, updatedAt: string): Promise<SessionRecord | null>;
  close(sessionId: string, closedAt: string): Promise<SessionRecord | null>;
  createInvite(input: CreateSessionInviteInput): Promise<SessionInviteRecord>;
  findInviteById(id: string): Promise<SessionInviteRecord | null>;
  findInviteForUser(sessionId: string, inviteeUserId: string): Promise<SessionInviteRecord | null>;
  updateInviteStatus(
    inviteId: string,
    status: SessionInviteStatus,
    updatedAt: string,
  ): Promise<SessionInviteRecord | null>;
  listPendingInvitesForUser(
    userId: string,
    nowIso: string,
  ): Promise<Array<{ invite: SessionInviteRecord; session: SessionRecord; inviter: UserRecord }>>;
}

export interface AsyncRefreshTokenRepository {
  create(input: CreateRefreshTokenInput): Promise<RefreshTokenRecord>;
  findByTokenHash(tokenHash: string): Promise<RefreshTokenRecord | null>;
  revokeById(id: string, revokedAt: string, replacedById?: string | null): Promise<void>;
  revokeByFamilyId(familyId: string, revokedAt: string): Promise<void>;
  revokeAllForUser(userId: string, revokedAt: string): Promise<void>;
  deleteExpired(nowIso: string): Promise<number>;
}

export interface PostgresRepositoryBundle {
  readonly driver: 'postgres';
  readonly users: PostgresUserRepository;
  readonly friends: PostgresFriendRepository;
  readonly sessions: PostgresSessionRepository;
  readonly refreshTokens: PostgresRefreshTokenRepository;
  withTransaction<T>(fn: (tx: PgQueryExecutor) => Promise<T>): Promise<T>;
  close(): Promise<void>;
}

function toIsoString(value: unknown): string {
  if (value instanceof Date) return value.toISOString();
  return String(value);
}

function toNullableIso(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  return toIsoString(value);
}

function mapUserRow(row: Record<string, unknown>, prefix = ''): UserRecord {
  return {
    id: String(row[`${prefix}id`]),
    username: String(row[`${prefix}username`]),
    email: String(row[`${prefix}email`]),
    passwordHash: String(row[`${prefix}password_hash`]),
    displayName: String(row[`${prefix}display_name`]),
    bio: String(row[`${prefix}bio`] ?? ''),
    avatarUrl: row[`${prefix}avatar_url`] == null ? null : String(row[`${prefix}avatar_url`]),
    createdAt: toIsoString(row[`${prefix}created_at`]),
    updatedAt: toIsoString(row[`${prefix}updated_at`]),
    lastSeenAt: toNullableIso(row[`${prefix}last_seen_at`]),
  };
}

function mapFriendshipRow(row: Record<string, unknown>): FriendshipRecord {
  return {
    id: String(row['id']),
    requesterId: String(row['requester_id']),
    addresseeId: String(row['addressee_id']),
    status: String(row['status']) as FriendshipStatus,
    createdAt: toIsoString(row['created_at']),
    updatedAt: toIsoString(row['updated_at']),
  };
}

function mapSessionRow(row: Record<string, unknown>, prefix = ''): SessionRecord {
  return {
    id: String(row[`${prefix}id`]),
    joinCode: String(row[`${prefix}join_code`]),
    hostUserId: String(row[`${prefix}host_user_id`]),
    peerUserId: row[`${prefix}peer_user_id`] == null ? null : String(row[`${prefix}peer_user_id`]),
    hostTicketHash: String(row[`${prefix}host_ticket_hash`]),
    peerTicketHash: row[`${prefix}peer_ticket_hash`] == null ? null : String(row[`${prefix}peer_ticket_hash`]),
    status: String(row[`${prefix}status`]) as SessionStatus,
    driverMode: String(row[`${prefix}driver_mode`]) as DriverMode,
    consoleType: String(row[`${prefix}console_type`]) as ConsoleType,
    consoleName: row[`${prefix}console_name`] == null ? null : String(row[`${prefix}console_name`]),
    createdAt: toIsoString(row[`${prefix}created_at`]),
    updatedAt: toIsoString(row[`${prefix}updated_at`]),
    peerJoinedAt: toNullableIso(row[`${prefix}peer_joined_at`]),
    expiresAt: toIsoString(row[`${prefix}expires_at`]),
    closedAt: toNullableIso(row[`${prefix}closed_at`]),
  };
}

function mapInviteRow(row: Record<string, unknown>): SessionInviteRecord {
  return {
    id: String(row['id']),
    sessionId: String(row['session_id']),
    inviterUserId: String(row['inviter_user_id']),
    inviteeUserId: String(row['invitee_user_id']),
    status: String(row['status']) as SessionInviteStatus,
    createdAt: toIsoString(row['created_at']),
    updatedAt: toIsoString(row['updated_at']),
    expiresAt: toIsoString(row['expires_at']),
  };
}

function mapRefreshTokenRow(row: Record<string, unknown>): RefreshTokenRecord {
  return {
    id: String(row['id']),
    userId: String(row['user_id']),
    tokenHash: String(row['token_hash']),
    familyId: String(row['family_id']),
    createdAt: toIsoString(row['created_at']),
    expiresAt: toIsoString(row['expires_at']),
    revokedAt: toNullableIso(row['revoked_at']),
    replacedById: row['replaced_by_id'] == null ? null : String(row['replaced_by_id']),
  };
}

/**
 * Run a callback inside a PostgreSQL BEGIN / COMMIT / ROLLBACK transaction.
 * If a pooled client factory (`connect()`) is present, acquires a dedicated client
 * so concurrent queries cannot interleave across transaction boundaries.
 */
export async function withPgTransaction<T>(
  executor: PgPoolLike,
  fn: (tx: PgQueryExecutor) => Promise<T>,
): Promise<T> {
  if (typeof executor.connect === 'function') {
    const client = await executor.connect();
    try {
      await client.query('BEGIN');
      const result = await fn(client);
      await client.query('COMMIT');
      return result;
    } catch (error) {
      try {
        await client.query('ROLLBACK');
      } catch {
        // Ignore rollback failure so the original error propagates cleanly.
      }
      throw error;
    } finally {
      client.release();
    }
  }

  await executor.query('BEGIN');
  try {
    const result = await fn(executor);
    await executor.query('COMMIT');
    return result;
  } catch (error) {
    try {
      await executor.query('ROLLBACK');
    } catch {
      // Ignore rollback failure so the original error propagates cleanly.
    }
    throw error;
  }
}

export class PostgresUserRepository implements AsyncUserRepository {
  private readonly db: PgQueryExecutor;

  constructor(db: PgQueryExecutor) {
    this.db = db;
  }

  public async create(input: CreateUserInput): Promise<UserRecord> {
    const res = await this.db.query(
      `INSERT INTO users (
         id, username, username_normalized, email, email_normalized,
         password_hash, display_name, bio, avatar_url, created_at, updated_at, last_seen_at
       ) VALUES ($1, $2, $3, $4, $5, $6, $7, '', NULL, $8, $9, $10)
       RETURNING *`,
      [
        input.id,
        input.username,
        input.username.toLowerCase(),
        input.email,
        input.email.toLowerCase(),
        input.passwordHash,
        input.displayName,
        input.createdAt,
        input.createdAt,
        input.createdAt,
      ],
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error('Failed to insert user row');
    }
    return mapUserRow(row);
  }

  public async findById(id: string): Promise<UserRecord | null> {
    const res = await this.db.query('SELECT * FROM users WHERE id = $1 LIMIT 1', [id]);
    return res.rows[0] ? mapUserRow(res.rows[0]) : null;
  }

  public async findByUsername(username: string): Promise<UserRecord | null> {
    const res = await this.db.query(
      'SELECT * FROM users WHERE username_normalized = $1 LIMIT 1',
      [username.toLowerCase()],
    );
    return res.rows[0] ? mapUserRow(res.rows[0]) : null;
  }

  public async findByEmail(email: string): Promise<UserRecord | null> {
    const res = await this.db.query(
      'SELECT * FROM users WHERE email_normalized = $1 LIMIT 1',
      [email.toLowerCase()],
    );
    return res.rows[0] ? mapUserRow(res.rows[0]) : null;
  }

  public async search(query: string, excludeUserId: string, limit = 20): Promise<UserRecord[]> {
    const escaped = query.trim().toLowerCase().replace(/[\\%_]/g, (m) => `\\${m}`);
    const pattern = `%${escaped}%`;
    const cappedLimit = Math.max(1, Math.min(limit, 50));
    const res = await this.db.query(
      `SELECT * FROM users
       WHERE id <> $1
         AND (
           username_normalized LIKE $2 ESCAPE '\\'
           OR LOWER(display_name) LIKE $3 ESCAPE '\\'
         )
       ORDER BY username_normalized ASC
       LIMIT $4`,
      [excludeUserId, pattern, pattern, cappedLimit],
    );
    return res.rows.map((row) => mapUserRow(row));
  }

  public async updateProfile(id: string, patch: UpdateUserProfileInput): Promise<UserRecord | null> {
    const sets: string[] = [];
    const params: unknown[] = [];

    if (patch.displayName !== undefined) {
      params.push(patch.displayName);
      sets.push(`display_name = $${params.length}`);
    }
    if (patch.bio !== undefined) {
      params.push(patch.bio);
      sets.push(`bio = $${params.length}`);
    }
    if (patch.avatarUrl !== undefined) {
      params.push(patch.avatarUrl);
      sets.push(`avatar_url = $${params.length}`);
    }
    params.push(patch.updatedAt);
    sets.push(`updated_at = $${params.length}`);
    params.push(id);

    const res = await this.db.query(
      `UPDATE users SET ${sets.join(', ')} WHERE id = $${params.length} RETURNING *`,
      params,
    );
    return res.rows[0] ? mapUserRow(res.rows[0]) : null;
  }

  public async updateLastSeen(id: string, isoTimestamp: string): Promise<void> {
    await this.db.query('UPDATE users SET last_seen_at = $1 WHERE id = $2', [isoTimestamp, id]);
  }
}

export class PostgresFriendRepository implements AsyncFriendRepository {
  private readonly db: PgQueryExecutor;

  constructor(db: PgQueryExecutor) {
    this.db = db;
  }

  public async createRequest(input: {
    id: string;
    requesterId: string;
    addresseeId: string;
    createdAt: string;
  }): Promise<FriendshipRecord> {
    const res = await this.db.query(
      `INSERT INTO friendships (id, requester_id, addressee_id, status, created_at, updated_at)
       VALUES ($1, $2, $3, 'pending', $4, $5)
       RETURNING *`,
      [input.id, input.requesterId, input.addresseeId, input.createdAt, input.createdAt],
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error('Failed to insert friendship request row');
    }
    return mapFriendshipRow(row);
  }

  public async findById(id: string): Promise<FriendshipRecord | null> {
    const res = await this.db.query('SELECT * FROM friendships WHERE id = $1 LIMIT 1', [id]);
    return res.rows[0] ? mapFriendshipRow(res.rows[0]) : null;
  }

  public async findBetweenUsers(userA: string, userB: string): Promise<FriendshipRecord | null> {
    const res = await this.db.query(
      `SELECT * FROM friendships
       WHERE (requester_id = $1 AND addressee_id = $2)
          OR (requester_id = $3 AND addressee_id = $4)
       LIMIT 1`,
      [userA, userB, userB, userA],
    );
    return res.rows[0] ? mapFriendshipRow(res.rows[0]) : null;
  }

  public async listForUser(
    userId: string,
  ): Promise<Array<{ friendship: FriendshipRecord; peer: UserRecord }>> {
    const res = await this.db.query(
      `SELECT
         f.*,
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
       FROM friendships f
       JOIN users u ON u.id = CASE
         WHEN f.requester_id = $1 THEN f.addressee_id
         ELSE f.requester_id
       END
       WHERE f.requester_id = $2 OR f.addressee_id = $3
       ORDER BY f.updated_at DESC`,
      [userId, userId, userId],
    );
    return res.rows.map((row) => ({
      friendship: mapFriendshipRow(row),
      peer: mapUserRow(row, 'u_'),
    }));
  }

  public async listAcceptedFriendIds(userId: string): Promise<string[]> {
    const res = await this.db.query<{ friend_id: string }>(
      `SELECT CASE
         WHEN requester_id = $1 THEN addressee_id
         ELSE requester_id
       END AS friend_id
       FROM friendships
       WHERE status = 'accepted'
         AND (requester_id = $2 OR addressee_id = $3)`,
      [userId, userId, userId],
    );
    return res.rows.map((row) => String(row.friend_id));
  }

  public async updateStatus(
    id: string,
    status: FriendshipStatus,
    updatedAt: string,
  ): Promise<FriendshipRecord | null> {
    const res = await this.db.query(
      `UPDATE friendships SET status = $1, updated_at = $2 WHERE id = $3 RETURNING *`,
      [status, updatedAt, id],
    );
    return res.rows[0] ? mapFriendshipRow(res.rows[0]) : null;
  }

  public async delete(id: string): Promise<boolean> {
    const res = await this.db.query('DELETE FROM friendships WHERE id = $1', [id]);
    return (res.rowCount ?? 0) > 0;
  }
}

export class PostgresSessionRepository implements AsyncSessionRepository {
  private readonly db: PgQueryExecutor;

  constructor(db: PgQueryExecutor) {
    this.db = db;
  }

  public async create(input: CreateSessionInput): Promise<SessionRecord> {
    const res = await this.db.query(
      `INSERT INTO sessions (
         id, join_code, host_user_id, peer_user_id, host_ticket_hash, peer_ticket_hash,
         status, driver_mode, console_type, console_name,
         created_at, updated_at, peer_joined_at, expires_at, closed_at
       ) VALUES ($1, $2, $3, NULL, $4, NULL, 'waiting', $5, $6, $7, $8, $9, NULL, $10, NULL)
       RETURNING *`,
      [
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
      ],
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error('Failed to insert session row');
    }
    return mapSessionRow(row);
  }

  public async findById(id: string): Promise<SessionRecord | null> {
    const res = await this.db.query('SELECT * FROM sessions WHERE id = $1 LIMIT 1', [id]);
    return res.rows[0] ? mapSessionRow(res.rows[0]) : null;
  }

  public async findActiveByCode(joinCode: string, nowIso: string): Promise<SessionRecord | null> {
    const res = await this.db.query(
      `SELECT * FROM sessions
       WHERE join_code = $1
         AND status <> 'closed'
         AND expires_at > $2
       ORDER BY created_at DESC
       LIMIT 1`,
      [joinCode, nowIso],
    );
    return res.rows[0] ? mapSessionRow(res.rows[0]) : null;
  }

  public async listByHost(hostUserId: string): Promise<SessionRecord[]> {
    const res = await this.db.query(
      `SELECT * FROM sessions
       WHERE host_user_id = $1
       ORDER BY created_at DESC
       LIMIT 50`,
      [hostUserId],
    );
    return res.rows.map((row) => mapSessionRow(row));
  }

  public async setPeer(
    sessionId: string,
    peerUserId: string,
    peerTicketHash: string,
    peerJoinedAt: string,
  ): Promise<SessionRecord | null> {
    const res = await this.db.query(
      `UPDATE sessions
       SET peer_user_id = $1, peer_ticket_hash = $2, status = 'active',
           peer_joined_at = $3, updated_at = $4
       WHERE id = $5 AND status <> 'closed'
       RETURNING *`,
      [peerUserId, peerTicketHash, peerJoinedAt, peerJoinedAt, sessionId],
    );
    return res.rows[0] ? mapSessionRow(res.rows[0]) : null;
  }

  public async clearPeer(sessionId: string, updatedAt: string): Promise<SessionRecord | null> {
    const res = await this.db.query(
      `UPDATE sessions
       SET peer_user_id = NULL, peer_ticket_hash = NULL, status = 'waiting',
           peer_joined_at = NULL, updated_at = $1
       WHERE id = $2 AND status <> 'closed'
       RETURNING *`,
      [updatedAt, sessionId],
    );
    return res.rows[0] ? mapSessionRow(res.rows[0]) : null;
  }

  public async updateStatus(
    sessionId: string,
    status: SessionStatus,
    updatedAt: string,
  ): Promise<SessionRecord | null> {
    const res = await this.db.query(
      `UPDATE sessions SET status = $1, updated_at = $2 WHERE id = $3 RETURNING *`,
      [status, updatedAt, sessionId],
    );
    return res.rows[0] ? mapSessionRow(res.rows[0]) : null;
  }

  public async close(sessionId: string, closedAt: string): Promise<SessionRecord | null> {
    const res = await this.db.query(
      `UPDATE sessions SET status = 'closed', closed_at = $1, updated_at = $2 WHERE id = $3 RETURNING *`,
      [closedAt, closedAt, sessionId],
    );
    return res.rows[0] ? mapSessionRow(res.rows[0]) : null;
  }

  public async createInvite(input: CreateSessionInviteInput): Promise<SessionInviteRecord> {
    const res = await this.db.query(
      `INSERT INTO session_invites (
         id, session_id, inviter_user_id, invitee_user_id, status, created_at, updated_at, expires_at
       ) VALUES ($1, $2, $3, $4, 'pending', $5, $6, $7)
       ON CONFLICT (session_id, invitee_user_id) DO UPDATE SET
         status = 'pending',
         updated_at = EXCLUDED.updated_at,
         expires_at = EXCLUDED.expires_at
       RETURNING *`,
      [
        input.id,
        input.sessionId,
        input.inviterUserId,
        input.inviteeUserId,
        input.createdAt,
        input.createdAt,
        input.expiresAt,
      ],
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error('Failed to upsert session invite row');
    }
    return mapInviteRow(row);
  }

  public async findInviteById(id: string): Promise<SessionInviteRecord | null> {
    const res = await this.db.query('SELECT * FROM session_invites WHERE id = $1 LIMIT 1', [id]);
    return res.rows[0] ? mapInviteRow(res.rows[0]) : null;
  }

  public async findInviteForUser(
    sessionId: string,
    inviteeUserId: string,
  ): Promise<SessionInviteRecord | null> {
    const res = await this.db.query(
      `SELECT * FROM session_invites WHERE session_id = $1 AND invitee_user_id = $2 LIMIT 1`,
      [sessionId, inviteeUserId],
    );
    return res.rows[0] ? mapInviteRow(res.rows[0]) : null;
  }

  public async updateInviteStatus(
    inviteId: string,
    status: SessionInviteStatus,
    updatedAt: string,
  ): Promise<SessionInviteRecord | null> {
    const res = await this.db.query(
      `UPDATE session_invites SET status = $1, updated_at = $2 WHERE id = $3 RETURNING *`,
      [status, updatedAt, inviteId],
    );
    return res.rows[0] ? mapInviteRow(res.rows[0]) : null;
  }

  public async listPendingInvitesForUser(
    userId: string,
    nowIso: string,
  ): Promise<Array<{ invite: SessionInviteRecord; session: SessionRecord; inviter: UserRecord }>> {
    const res = await this.db.query(
      `SELECT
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
       WHERE i.invitee_user_id = $1
         AND i.status = 'pending'
         AND i.expires_at > $2
         AND s.status <> 'closed'
         AND s.expires_at > $3
       ORDER BY i.created_at DESC`,
      [userId, nowIso, nowIso],
    );

    return res.rows.map((row) => ({
      invite: mapInviteRow(row),
      session: mapSessionRow(row, 's_'),
      inviter: mapUserRow(row, 'u_'),
    }));
  }
}

export class PostgresRefreshTokenRepository implements AsyncRefreshTokenRepository {
  private readonly db: PgQueryExecutor;

  constructor(db: PgQueryExecutor) {
    this.db = db;
  }

  public async create(input: CreateRefreshTokenInput): Promise<RefreshTokenRecord> {
    const res = await this.db.query(
      `INSERT INTO refresh_tokens (
         id, user_id, token_hash, family_id, created_at, expires_at, revoked_at, replaced_by_id
       ) VALUES ($1, $2, $3, $4, $5, $6, NULL, NULL)
       RETURNING *`,
      [
        input.id,
        input.userId,
        input.tokenHash,
        input.familyId,
        input.createdAt,
        input.expiresAt,
      ],
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error('Failed to insert refresh token row');
    }
    return mapRefreshTokenRow(row);
  }

  public async findByTokenHash(tokenHash: string): Promise<RefreshTokenRecord | null> {
    const res = await this.db.query(
      'SELECT * FROM refresh_tokens WHERE token_hash = $1 LIMIT 1',
      [tokenHash],
    );
    return res.rows[0] ? mapRefreshTokenRow(res.rows[0]) : null;
  }

  public async revokeById(
    id: string,
    revokedAt: string,
    replacedById: string | null = null,
  ): Promise<void> {
    await this.db.query(
      `UPDATE refresh_tokens
       SET revoked_at = COALESCE(revoked_at, $1),
           replaced_by_id = COALESCE(replaced_by_id, $2)
       WHERE id = $3`,
      [revokedAt, replacedById, id],
    );
  }

  public async revokeByFamilyId(familyId: string, revokedAt: string): Promise<void> {
    await this.db.query(
      `UPDATE refresh_tokens
       SET revoked_at = COALESCE(revoked_at, $1)
       WHERE family_id = $2 AND revoked_at IS NULL`,
      [revokedAt, familyId],
    );
  }

  public async revokeAllForUser(userId: string, revokedAt: string): Promise<void> {
    await this.db.query(
      `UPDATE refresh_tokens
       SET revoked_at = COALESCE(revoked_at, $1)
       WHERE user_id = $2 AND revoked_at IS NULL`,
      [revokedAt, userId],
    );
  }

  public async deleteExpired(nowIso: string): Promise<number> {
    const res = await this.db.query('DELETE FROM refresh_tokens WHERE expires_at <= $1', [nowIso]);
    return res.rowCount ?? 0;
  }
}

export function createPostgresRepositoryBundle(pool: PgPoolLike): PostgresRepositoryBundle {
  return {
    driver: 'postgres',
    users: new PostgresUserRepository(pool),
    friends: new PostgresFriendRepository(pool),
    sessions: new PostgresSessionRepository(pool),
    refreshTokens: new PostgresRefreshTokenRepository(pool),
    withTransaction: (fn) => withPgTransaction(pool, fn),
    close: async () => {
      if (typeof pool.end === 'function') {
        await pool.end();
      }
    },
  };
}
