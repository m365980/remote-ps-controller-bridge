import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { DatabaseSync } from 'node:sqlite';

interface Migration {
  version: number;
  name: string;
  sql: string;
}

const MIGRATIONS: Migration[] = [
  {
    version: 1,
    name: 'initial_schema',
    sql: `
      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL,
        username_normalized TEXT NOT NULL UNIQUE,
        email TEXT NOT NULL,
        email_normalized TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        display_name TEXT NOT NULL,
        bio TEXT NOT NULL DEFAULT '',
        avatar_url TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        last_seen_at TEXT
      );

      CREATE INDEX IF NOT EXISTS idx_users_username_norm ON users(username_normalized);
      CREATE INDEX IF NOT EXISTS idx_users_email_norm ON users(email_normalized);
      CREATE INDEX IF NOT EXISTS idx_users_display_name ON users(display_name COLLATE NOCASE);

      CREATE TABLE IF NOT EXISTS refresh_tokens (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        token_hash TEXT NOT NULL UNIQUE,
        family_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        revoked_at TEXT,
        replaced_by_id TEXT,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      );

      CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user_id ON refresh_tokens(user_id);
      CREATE INDEX IF NOT EXISTS idx_refresh_tokens_family_id ON refresh_tokens(family_id);
      CREATE INDEX IF NOT EXISTS idx_refresh_tokens_expires_at ON refresh_tokens(expires_at);

      CREATE TABLE IF NOT EXISTS friendships (
        id TEXT PRIMARY KEY,
        requester_id TEXT NOT NULL,
        addressee_id TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined')),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK (requester_id <> addressee_id),
        FOREIGN KEY (requester_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (addressee_id) REFERENCES users(id) ON DELETE CASCADE
      );

      CREATE UNIQUE INDEX IF NOT EXISTS idx_friendships_pair
        ON friendships(
          CASE WHEN requester_id < addressee_id THEN requester_id ELSE addressee_id END,
          CASE WHEN requester_id < addressee_id THEN addressee_id ELSE requester_id END
        );
      CREATE INDEX IF NOT EXISTS idx_friendships_requester ON friendships(requester_id, status);
      CREATE INDEX IF NOT EXISTS idx_friendships_addressee ON friendships(addressee_id, status);

      CREATE TABLE IF NOT EXISTS sessions (
        id TEXT PRIMARY KEY,
        join_code TEXT NOT NULL,
        host_user_id TEXT NOT NULL,
        peer_user_id TEXT,
        host_ticket_hash TEXT NOT NULL,
        peer_ticket_hash TEXT,
        status TEXT NOT NULL CHECK (status IN ('waiting', 'active', 'closed')),
        driver_mode TEXT NOT NULL CHECK (driver_mode IN ('remote-play-lan', 'virtual-gamepad', 'gimx-udp', 'mock-loopback')),
        console_type TEXT NOT NULL CHECK (console_type IN ('ps4', 'ps5')),
        console_name TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        peer_joined_at TEXT,
        expires_at TEXT NOT NULL,
        closed_at TEXT,
        FOREIGN KEY (host_user_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (peer_user_id) REFERENCES users(id) ON DELETE SET NULL
      );

      CREATE INDEX IF NOT EXISTS idx_sessions_join_code ON sessions(join_code, status);
      CREATE INDEX IF NOT EXISTS idx_sessions_host ON sessions(host_user_id, status);

      CREATE TABLE IF NOT EXISTS session_invites (
        id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        inviter_user_id TEXT NOT NULL,
        invitee_user_id TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'expired')),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE,
        FOREIGN KEY (inviter_user_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (invitee_user_id) REFERENCES users(id) ON DELETE CASCADE
      );

      CREATE UNIQUE INDEX IF NOT EXISTS idx_session_invites_unique
        ON session_invites(session_id, invitee_user_id);
      CREATE INDEX IF NOT EXISTS idx_session_invites_invitee
        ON session_invites(invitee_user_id, status, expires_at);
    `,
  },
];

export class SqliteDatabase {
  public readonly db: DatabaseSync;
  public readonly filePath: string;
  private closed = false;

  constructor(filePath: string) {
    this.filePath = filePath;
    if (filePath !== ':memory:') {
      mkdirSync(dirname(filePath), { recursive: true });
    }
    this.db = new DatabaseSync(filePath);
    this.db.exec('PRAGMA journal_mode = WAL;');
    this.db.exec('PRAGMA foreign_keys = ON;');
    this.db.exec('PRAGMA busy_timeout = 5000;');
    this.db.exec('PRAGMA synchronous = NORMAL;');
    this.migrate();
  }

  public migrate(): void {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS schema_migrations (
        version INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        applied_at TEXT NOT NULL
      );
    `);

    const appliedRows = this.db
      .prepare('SELECT version FROM schema_migrations')
      .all() as Array<{ version: number }>;
    const applied = new Set(appliedRows.map((row) => row.version));

    for (const migration of MIGRATIONS) {
      if (applied.has(migration.version)) continue;
      this.transaction(() => {
        this.db.exec(migration.sql);
        this.db
          .prepare('INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?)')
          .run(migration.version, migration.name, new Date().toISOString());
      });
    }
  }

  public transaction<T>(fn: () => T): T {
    this.db.exec('BEGIN IMMEDIATE;');
    try {
      const result = fn();
      this.db.exec('COMMIT;');
      return result;
    } catch (error) {
      this.db.exec('ROLLBACK;');
      throw error;
    }
  }

  public isHealthy(): boolean {
    if (this.closed) return false;
    try {
      const row = this.db.prepare('SELECT 1 AS ok').get() as { ok: number } | undefined;
      return row?.ok === 1;
    } catch {
      return false;
    }
  }

  public close(): void {
    if (!this.closed) {
      this.closed = true;
      this.db.close();
    }
  }
}
