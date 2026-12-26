import type { CreateRefreshTokenInput, IRefreshTokenRepository } from './interfaces.js';
import type { SqliteDatabase } from './SqliteDatabase.js';
import type { RefreshTokenRecord } from '../types.js';

interface RefreshTokenRow {
  id: string;
  user_id: string;
  token_hash: string;
  family_id: string;
  created_at: string;
  expires_at: string;
  revoked_at: string | null;
  replaced_by_id: string | null;
}

function mapRow(row: RefreshTokenRow): RefreshTokenRecord {
  return {
    id: row.id,
    userId: row.user_id,
    tokenHash: row.token_hash,
    familyId: row.family_id,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    revokedAt: row.revoked_at,
    replacedById: row.replaced_by_id,
  };
}

export class SqliteRefreshTokenRepository implements IRefreshTokenRepository {
  private readonly sqlite: SqliteDatabase;

  constructor(sqlite: SqliteDatabase) {
    this.sqlite = sqlite;
  }

  public create(input: CreateRefreshTokenInput): RefreshTokenRecord {
    this.sqlite.db
      .prepare(`
        INSERT INTO refresh_tokens (
          id, user_id, token_hash, family_id, created_at, expires_at, revoked_at, replaced_by_id
        ) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL)
      `)
      .run(
        input.id,
        input.userId,
        input.tokenHash,
        input.familyId,
        input.createdAt,
        input.expiresAt,
      );
    const created = this.findByTokenHash(input.tokenHash);
    if (!created) {
      throw new Error('Failed to retrieve newly created refresh token');
    }
    return created;
  }

  public findByTokenHash(tokenHash: string): RefreshTokenRecord | null {
    const row = this.sqlite.db
      .prepare('SELECT * FROM refresh_tokens WHERE token_hash = ?')
      .get(tokenHash) as RefreshTokenRow | undefined;
    return row ? mapRow(row) : null;
  }

  public revokeById(id: string, revokedAt: string, replacedById: string | null = null): void {
    this.sqlite.db
      .prepare(`
        UPDATE refresh_tokens
        SET revoked_at = COALESCE(revoked_at, ?),
            replaced_by_id = COALESCE(replaced_by_id, ?)
        WHERE id = ?
      `)
      .run(revokedAt, replacedById, id);
  }

  public revokeByFamilyId(familyId: string, revokedAt: string): void {
    this.sqlite.db
      .prepare(`
        UPDATE refresh_tokens
        SET revoked_at = COALESCE(revoked_at, ?)
        WHERE family_id = ? AND revoked_at IS NULL
      `)
      .run(revokedAt, familyId);
  }

  public revokeAllForUser(userId: string, revokedAt: string): void {
    this.sqlite.db
      .prepare(`
        UPDATE refresh_tokens
        SET revoked_at = COALESCE(revoked_at, ?)
        WHERE user_id = ? AND revoked_at IS NULL
      `)
      .run(revokedAt, userId);
  }

  public deleteExpired(nowIso: string): number {
    const result = this.sqlite.db
      .prepare('DELETE FROM refresh_tokens WHERE expires_at <= ?')
      .run(nowIso);
    return Number(result.changes);
  }
}
