import type { CreateUserInput, IUserRepository, UpdateUserProfileInput } from './interfaces.js';
import type { SqliteDatabase } from './SqliteDatabase.js';
import type { UserRecord } from '../types.js';

interface UserRow {
  id: string;
  username: string;
  email: string;
  password_hash: string;
  display_name: string;
  bio: string;
  avatar_url: string | null;
  created_at: string;
  updated_at: string;
  last_seen_at: string | null;
}

function mapRow(row: UserRow): UserRecord {
  return {
    id: row.id,
    username: row.username,
    email: row.email,
    passwordHash: row.password_hash,
    displayName: row.display_name,
    bio: row.bio,
    avatarUrl: row.avatar_url,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    lastSeenAt: row.last_seen_at,
  };
}

export class SqliteUserRepository implements IUserRepository {
  private readonly sqlite: SqliteDatabase;

  constructor(sqlite: SqliteDatabase) {
    this.sqlite = sqlite;
  }

  public create(input: CreateUserInput): UserRecord {
    this.sqlite.db
      .prepare(`
        INSERT INTO users (
          id, username, username_normalized, email, email_normalized,
          password_hash, display_name, bio, avatar_url, created_at, updated_at, last_seen_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, '', NULL, ?, ?, ?)
      `)
      .run(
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
      );
    const created = this.findById(input.id);
    if (!created) {
      throw new Error('Failed to retrieve newly created user');
    }
    return created;
  }

  public findById(id: string): UserRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM users WHERE id = ?')
      .get(id) as UserRow | undefined;
    return row ? mapRow(row) : null;
  }

  public findByUsername(username: string): UserRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM users WHERE username_normalized = ?')
      .get(username.toLowerCase()) as UserRow | undefined;
    return row ? mapRow(row) : null;
  }

  public findByEmail(email: string): UserRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM users WHERE email_normalized = ?')
      .get(email.toLowerCase()) as UserRow | undefined;
    return row ? mapRow(row) : null;
  }

  public search(query: string, excludeUserId: string, limit = 20): UserRecord[] {
    const escaped = query.trim().toLowerCase().replace(/[\\%_]/g, (m) => `\\${m}`);
    const pattern = `%${escaped}%`;
    const cappedLimit = Math.max(1, Math.min(limit, 50));
    const rows = this.sqlite.db
      .prepare(`
        SELECT * FROM users
        WHERE id <> ?
          AND (
            username_normalized LIKE ? ESCAPE '\\'
            OR LOWER(display_name) LIKE ? ESCAPE '\\'
          )
        ORDER BY username_normalized ASC
        LIMIT ?
      `)
      .all(excludeUserId, pattern, pattern, cappedLimit) as unknown as UserRow[];
    return rows.map(mapRow);
  }

  public updateProfile(id: string, patch: UpdateUserProfileInput): UserRecord | null {
    const existing = this.findById(id);
    if (!existing) return null;

    const displayName = patch.displayName ?? existing.displayName;
    const bio = patch.bio ?? existing.bio;
    const avatarUrl = patch.avatarUrl === undefined ? existing.avatarUrl : patch.avatarUrl;

    this.sqlite.db
      .prepare(`
        UPDATE users
        SET display_name = ?, bio = ?, avatar_url = ?, updated_at = ?
        WHERE id = ?
      `)
      .run(displayName, bio, avatarUrl, patch.updatedAt, id);

    return this.findById(id);
  }

  public updateLastSeen(id: string, isoTimestamp: string): void {
    this.sqlite.db
      .prepare('UPDATE users SET last_seen_at = ? WHERE id = ?')
      .run(isoTimestamp, id);
  }
}
