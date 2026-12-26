import type { IFriendRepository } from './interfaces.js';
import type { SqliteDatabase } from './SqliteDatabase.js';
import type { FriendshipRecord, FriendshipStatus, UserRecord } from '../types.js';

interface FriendshipRow {
  id: string;
  requester_id: string;
  addressee_id: string;
  status: FriendshipStatus;
  created_at: string;
  updated_at: string;
}

interface FriendshipWithUserRow extends FriendshipRow {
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

function mapFriendship(row: FriendshipRow): FriendshipRecord {
  return {
    id: row.id,
    requesterId: row.requester_id,
    addresseeId: row.addressee_id,
    status: row.status,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

export class SqliteFriendRepository implements IFriendRepository {
  private readonly sqlite: SqliteDatabase;

  constructor(sqlite: SqliteDatabase) {
    this.sqlite = sqlite;
  }

  public createRequest(input: {
    id: string;
    requesterId: string;
    addresseeId: string;
    createdAt: string;
  }): FriendshipRecord {
    this.sqlite.db
      .prepare(`
        INSERT INTO friendships (id, requester_id, addressee_id, status, created_at, updated_at)
        VALUES (?, ?, ?, 'pending', ?, ?)
      `)
      .run(input.id, input.requesterId, input.addresseeId, input.createdAt, input.createdAt);
    const created = this.findById(input.id);
    if (!created) {
      throw new Error('Failed to retrieve newly created friendship request');
    }
    return created;
  }

  public findById(id: string): FriendshipRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM friendships WHERE id = ?')
      .get(id) as FriendshipRow | undefined;
    return row ? mapFriendship(row) : null;
  }

  public findBetweenUsers(userA: string, userB: string): FriendshipRecord | null {
    const row = this.sqlite.db
      .prepare(`
        SELECT * FROM friendships
        WHERE (requester_id = ? AND addressee_id = ?)
           OR (requester_id = ? AND addressee_id = ?)
      `)
      .get(userA, userB, userB, userA) as FriendshipRow | undefined;
    return row ? mapFriendship(row) : null;
  }

  public listForUser(userId: string): Array<{ friendship: FriendshipRecord; peer: UserRecord }> {
    const rows = this.sqlite.db
      .prepare(`
        SELECT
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
          WHEN f.requester_id = ? THEN f.addressee_id
          ELSE f.requester_id
        END
        WHERE f.requester_id = ? OR f.addressee_id = ?
        ORDER BY f.updated_at DESC
      `)
      .all(userId, userId, userId) as unknown as FriendshipWithUserRow[];

    return rows.map((row) => ({
      friendship: mapFriendship(row),
      peer: {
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

  public listAcceptedFriendIds(userId: string): string[] {
    const rows = this.sqlite.db
      .prepare(`
        SELECT CASE
          WHEN requester_id = ? THEN addressee_id
          ELSE requester_id
        END AS friend_id
        FROM friendships
        WHERE status = 'accepted'
          AND (requester_id = ? OR addressee_id = ?)
      `)
      .all(userId, userId, userId) as unknown as Array<{ friend_id: string }>;
    return rows.map((row) => row.friend_id);
  }

  public updateStatus(id: string, status: FriendshipStatus, updatedAt: string): FriendshipRecord | null {
    const result = this.sqlite.db
      .prepare('UPDATE friendships SET status = ?, updated_at = ? WHERE id = ?')
      .run(status, updatedAt, id);
    if (result.changes === 0) return null;
    return this.findById(id);
  }

  public delete(id: string): boolean {
    const result = this.sqlite.db.prepare('DELETE FROM friendships WHERE id = ?').run(id);
    return Number(result.changes) > 0;
  }
}
