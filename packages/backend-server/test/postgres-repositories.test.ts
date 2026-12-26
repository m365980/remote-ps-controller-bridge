import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import {
  PostgresFriendRepository,
  PostgresRefreshTokenRepository,
  PostgresSessionRepository,
  PostgresUserRepository,
  createPostgresRepositoryBundle,
  withPgTransaction,
  type PgPoolLike,
  type PgQueryExecutor,
  type PgQueryResult,
} from '../src/repositories/PostgresRepositories.js';

interface RecordedQuery {
  text: string;
  params: readonly unknown[];
}

class RecordingPgExecutor implements PgPoolLike {
  public readonly queries: RecordedQuery[] = [];
  public released = 0;
  public ended = 0;
  private readonly responder: (text: string, params: readonly unknown[]) => PgQueryResult;

  constructor(
    responder: (text: string, params: readonly unknown[]) => PgQueryResult = () => ({
      rows: [],
      rowCount: 0,
    }),
  ) {
    this.responder = responder;
  }

  public async query<R extends Record<string, unknown> = Record<string, unknown>>(
    text: string,
    params: readonly unknown[] = [],
  ): Promise<PgQueryResult<R>> {
    this.queries.push({ text, params });
    return this.responder(text, params) as PgQueryResult<R>;
  }

  public async connect(): Promise<PgQueryExecutor & { release(): void }> {
    return {
      query: (text, params) => this.query(text, params),
      release: () => {
        this.released += 1;
      },
    };
  }

  public async end(): Promise<void> {
    this.ended += 1;
  }
}

describe('PostgreSQL Parameterized Repositories', () => {
  it('PostgresUserRepository uses parameterized $1..$N SQL and maps rows cleanly', async () => {
    const now = '2026-12-26T20:00:00.000Z';
    const userRow = {
      id: 'u-1',
      username: 'AlicePS5',
      email: 'alice@example.com',
      password_hash: 'scrypt$16384$8$1$salt$hash',
      display_name: 'Alice',
      bio: 'DualSense player',
      avatar_url: null,
      created_at: new Date(now),
      updated_at: now,
      last_seen_at: now,
    };

    const pg = new RecordingPgExecutor((text) => {
      if (text.includes('INSERT INTO users') || text.includes('UPDATE users') || text.includes('SELECT * FROM users')) {
        return { rows: [userRow], rowCount: 1 };
      }
      return { rows: [], rowCount: 0 };
    });
    const repo = new PostgresUserRepository(pg);

    const created = await repo.create({
      id: 'u-1',
      username: 'AlicePS5',
      email: 'alice@example.com',
      passwordHash: userRow.password_hash,
      displayName: 'Alice',
      createdAt: now,
    });
    assert.equal(created.username, 'AlicePS5');
    assert.equal(created.createdAt, now);
    assert.equal(pg.queries[0]!.params[2], 'aliceps5');
    assert.ok(pg.queries[0]!.text.includes('$10'));
    assert.ok(!pg.queries[0]!.text.includes('AlicePS5'));

    // SQL-injection-like input stays strictly parameterized
    const evil = "x'; DROP TABLE users; --";
    await repo.findByUsername(evil);
    assert.equal(pg.queries[1]!.params[0], evil.toLowerCase());
    assert.ok(!pg.queries[1]!.text.includes('DROP TABLE'));

    await repo.search('50%_test', 'u-1', 100);
    assert.equal(pg.queries[2]!.params[1], '%50\\%\\_test%');
    assert.equal(pg.queries[2]!.params[3], 50);

    const updated = await repo.updateProfile('u-1', {
      displayName: 'Alice Updated',
      bio: 'PS5 Pro',
      updatedAt: now,
    });
    assert.ok(updated);
    assert.ok(pg.queries[3]!.text.includes('display_name = $1'));
    assert.ok(pg.queries[3]!.text.includes('bio = $2'));
    assert.equal(pg.queries[3]!.params[3], 'u-1');

    await repo.updateLastSeen('u-1', now);
    assert.equal(pg.queries[4]!.params[1], 'u-1');
  });

  it('PostgresFriendRepository maps peer joins, accepted IDs, status updates, and deletes', async () => {
    const now = '2026-12-26T20:00:00.000Z';
    const pg = new RecordingPgExecutor((text) => {
      if (text.includes('INSERT INTO friendships') || text.includes('UPDATE friendships') || text.includes('SELECT * FROM friendships')) {
        return {
          rows: [{ id: 'f-1', requester_id: 'u-1', addressee_id: 'u-2', status: 'accepted', created_at: now, updated_at: now }],
          rowCount: 1,
        };
      }
      if (text.includes('JOIN users u')) {
        return {
          rows: [{
            id: 'f-1',
            requester_id: 'u-1',
            addressee_id: 'u-2',
            status: 'accepted',
            created_at: now,
            updated_at: now,
            u_id: 'u-2',
            u_username: 'Bob',
            u_email: 'bob@example.com',
            u_password_hash: 'h',
            u_display_name: 'Bob',
            u_bio: '',
            u_avatar_url: null,
            u_created_at: now,
            u_updated_at: now,
            u_last_seen_at: now,
          }],
          rowCount: 1,
        };
      }
      if (text.includes('AS friend_id')) {
        return { rows: [{ friend_id: 'u-2' }], rowCount: 1 };
      }
      return { rows: [], rowCount: 1 };
    });

    const repo = new PostgresFriendRepository(pg);
    const created = await repo.createRequest({ id: 'f-1', requesterId: 'u-1', addresseeId: 'u-2', createdAt: now });
    assert.equal(created.id, 'f-1');
    const list = await repo.listForUser('u-1');
    assert.equal(list.length, 1);
    assert.equal(list[0]!.peer.username, 'Bob');
    assert.deepEqual(await repo.listAcceptedFriendIds('u-1'), ['u-2']);
    assert.equal((await repo.updateStatus('f-1', 'accepted', now))?.status, 'accepted');
    assert.equal(await repo.delete('f-1'), true);
  });

  it('PostgresSessionRepository handles session lifecycle, invites, and pending invite joins', async () => {
    const now = '2026-12-26T20:00:00.000Z';
    const sessionRow = {
      id: 's-1',
      join_code: 'AB23CD',
      host_user_id: 'u-1',
      peer_user_id: 'u-2',
      host_ticket_hash: 'hh',
      peer_ticket_hash: 'ph',
      status: 'active',
      driver_mode: 'remote-play-lan',
      console_type: 'ps5',
      console_name: 'PS5',
      created_at: now,
      updated_at: now,
      peer_joined_at: now,
      expires_at: now,
      closed_at: null,
    };
    const inviteRow = {
      id: 'inv-1',
      session_id: 's-1',
      inviter_user_id: 'u-1',
      invitee_user_id: 'u-2',
      status: 'pending',
      created_at: now,
      updated_at: now,
      expires_at: now,
    };

    const pg = new RecordingPgExecutor((text) => {
      if (text.includes('JOIN sessions s')) {
        return {
          rows: [{
            ...inviteRow,
            s_id: sessionRow.id,
            s_join_code: sessionRow.join_code,
            s_host_user_id: sessionRow.host_user_id,
            s_peer_user_id: sessionRow.peer_user_id,
            s_host_ticket_hash: sessionRow.host_ticket_hash,
            s_peer_ticket_hash: sessionRow.peer_ticket_hash,
            s_status: sessionRow.status,
            s_driver_mode: sessionRow.driver_mode,
            s_console_type: sessionRow.console_type,
            s_console_name: sessionRow.console_name,
            s_created_at: now,
            s_updated_at: now,
            s_peer_joined_at: now,
            s_expires_at: now,
            s_closed_at: null,
            u_id: 'u-1',
            u_username: 'Alice',
            u_email: 'a@example.com',
            u_password_hash: 'h',
            u_display_name: 'Alice',
            u_bio: '',
            u_avatar_url: null,
            u_created_at: now,
            u_updated_at: now,
            u_last_seen_at: now,
          }],
          rowCount: 1,
        };
      }
      if (text.includes('session_invites')) {
        return { rows: [inviteRow], rowCount: 1 };
      }
      return { rows: [sessionRow], rowCount: 1 };
    });

    const repo = new PostgresSessionRepository(pg);
    assert.equal((await repo.create({
      id: 's-1',
      joinCode: 'AB23CD',
      hostUserId: 'u-1',
      hostTicketHash: 'hh',
      driverMode: 'remote-play-lan',
      consoleType: 'ps5',
      consoleName: 'PS5',
      createdAt: now,
      expiresAt: now,
    })).joinCode, 'AB23CD');
    assert.equal((await repo.findActiveByCode('AB23CD', now))?.id, 's-1');
    assert.equal((await repo.setPeer('s-1', 'u-2', 'ph', now))?.peerUserId, 'u-2');
    await repo.clearPeer('s-1', now);
    await repo.updateStatus('s-1', 'waiting', now);
    await repo.close('s-1', now);
    assert.equal((await repo.createInvite({
      id: 'inv-1',
      sessionId: 's-1',
      inviterUserId: 'u-1',
      inviteeUserId: 'u-2',
      createdAt: now,
      expiresAt: now,
    })).id, 'inv-1');
    const pending = await repo.listPendingInvitesForUser('u-2', now);
    assert.equal(pending.length, 1);
    assert.equal(pending[0]!.session.joinCode, 'AB23CD');
    assert.equal(pending[0]!.inviter.username, 'Alice');
  });

  it('PostgresRefreshTokenRepository and withPgTransaction handle commit, rollback, and cleanup', async () => {
    const now = '2026-12-26T20:00:00.000Z';
    const pg = new RecordingPgExecutor((text) => {
      if (text.includes('INSERT INTO refresh_tokens') || text.includes('SELECT * FROM refresh_tokens')) {
        return {
          rows: [{
            id: 'rt-1',
            user_id: 'u-1',
            token_hash: 'hash',
            family_id: 'fam-1',
            created_at: now,
            expires_at: now,
            revoked_at: null,
            replaced_by_id: null,
          }],
          rowCount: 1,
        };
      }
      if (text.includes('DELETE FROM refresh_tokens')) {
        return { rows: [], rowCount: 3 };
      }
      return { rows: [], rowCount: 1 };
    });

    const bundle = createPostgresRepositoryBundle(pg);
    const created = await bundle.refreshTokens.create({
      id: 'rt-1',
      userId: 'u-1',
      tokenHash: 'hash',
      familyId: 'fam-1',
      createdAt: now,
      expiresAt: now,
    });
    assert.equal(created.familyId, 'fam-1');
    assert.equal(await bundle.refreshTokens.deleteExpired(now), 3);

    // Commit path
    const val = await withPgTransaction(pg, async (tx) => {
      await tx.query('SELECT 1');
      return 42;
    });
    assert.equal(val, 42);
    const commitTexts = pg.queries.slice(-3).map((q) => q.text);
    assert.deepEqual(commitTexts, ['BEGIN', 'SELECT 1', 'COMMIT']);

    // Rollback path
    await assert.rejects(
      () =>
        withPgTransaction(pg, async (tx) => {
          await tx.query('SELECT 2');
          throw new Error('boom');
        }),
      /boom/,
    );
    const rollbackTexts = pg.queries.slice(-3).map((q) => q.text);
    assert.deepEqual(rollbackTexts, ['BEGIN', 'SELECT 2', 'ROLLBACK']);
    assert.equal(pg.released, 2);

    await bundle.close();
    assert.equal(pg.ended, 1);
  });
});
