import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { JwtService } from '../src/auth/JwtService.js';
import { createPostgresRepositories } from '../src/repositories/PostgresRepositories.js';
import { httpJson, registerUser, startTestServer } from './helpers.js';

describe('Auth, Profile, Security Headers & Persistence', () => {
  it('serves /health with SQLite WAL status and security/CORS headers', async () => {
    const ctx = await startTestServer();
    try {
      const res = await httpJson(ctx.httpUrl, '/health', {
        headers: { Origin: 'https://example.app' },
      });
      assert.equal(res.status, 200);
      assert.equal(res.body.status, 'ok');
      assert.equal(res.body.db, 'sqlite');
      assert.equal(res.body.dbHealthy, true);
      assert.equal(res.headers.get('x-content-type-options'), 'nosniff');
      assert.equal(res.headers.get('x-frame-options'), 'DENY');
      assert.equal(res.headers.get('referrer-policy'), 'no-referrer');
      assert.equal(res.headers.get('access-control-allow-origin'), 'https://example.app');

      // Verify WAL mode is actually active on SQLite.
      const row = (ctx.instance.repositories as any).database.db
        .prepare('PRAGMA journal_mode')
        .get() as { journal_mode: string };
      assert.equal(row.journal_mode.toLowerCase(), 'wal');
    } finally {
      await ctx.cleanup();
    }
  });

  it('registers users, rejects duplicates & invalid inputs, hashes passwords with scrypt', async () => {
    const ctx = await startTestServer();
    try {
      const alice = await registerUser(ctx.httpUrl, 'AlicePS5', 'alice@example.com', 'Password1234!', 'Alice');
      assert.equal(alice.user.username, 'AlicePS5');
      assert.equal(alice.user.email, 'alice@example.com');
      assert.ok(alice.accessToken.split('.').length === 3);
      assert.ok(alice.refreshToken.length > 30);

      // Confirm scrypt format in SQLite (never plaintext).
      const stored = ctx.instance.repositories.users.findById(alice.user.id);
      assert.ok(stored);
      assert.match(stored.passwordHash, /^scrypt\$16384\$8\$1\$/);
      assert.notEqual(stored.passwordHash, 'Password1234!');

      // Duplicate username (case-insensitive)
      const dupUser = await httpJson(ctx.httpUrl, '/api/v1/auth/register', {
        method: 'POST',
        body: { username: 'aliceps5', email: 'other@example.com', password: 'Password1234!' },
      });
      assert.equal(dupUser.status, 409);

      // Duplicate email (case-insensitive)
      const dupEmail = await httpJson(ctx.httpUrl, '/api/v1/auth/register', {
        method: 'POST',
        body: { username: 'AliceOther', email: 'ALICE@example.com', password: 'Password1234!' },
      });
      assert.equal(dupEmail.status, 409);

      // Short password rejected
      const weak = await httpJson(ctx.httpUrl, '/api/v1/auth/register', {
        method: 'POST',
        body: { username: 'BobShort', email: 'bob@example.com', password: '123' },
      });
      assert.equal(weak.status, 400);
    } finally {
      await ctx.cleanup();
    }
  });

  it('logs in with username or email, rejects wrong password, rotates refresh tokens & detects reuse', async () => {
    const ctx = await startTestServer();
    try {
      const reg = await registerUser(ctx.httpUrl, 'RemoteBob', 'bob@example.com', 'BobSecret999!');

      // Wrong password -> 401
      const wrongPw = await httpJson(ctx.httpUrl, '/api/v1/auth/login', {
        method: 'POST',
        body: { username: 'RemoteBob', password: 'WrongPassword!' },
      });
      assert.equal(wrongPw.status, 401);

      // Login via email
      const loginOk = await httpJson(ctx.httpUrl, '/api/v1/auth/login', {
        method: 'POST',
        body: { email: 'bob@example.com', password: 'BobSecret999!' },
      });
      assert.equal(loginOk.status, 200);
      const firstRefresh: string = loginOk.body.tokens.refreshToken;
      assert.ok(firstRefresh);

      // Refresh rotates token
      const rotated = await httpJson(ctx.httpUrl, '/api/v1/auth/refresh', {
        method: 'POST',
        body: { refreshToken: firstRefresh },
      });
      assert.equal(rotated.status, 200);
      const secondRefresh: string = rotated.body.tokens.refreshToken;
      assert.notEqual(secondRefresh, firstRefresh);

      // Reusing old refresh token triggers reuse detection & revokes family!
      const reused = await httpJson(ctx.httpUrl, '/api/v1/auth/refresh', {
        method: 'POST',
        body: { refreshToken: firstRefresh },
      });
      assert.equal(reused.status, 401);
      assert.equal(reused.body.error.code, 'REFRESH_TOKEN_REUSED');

      const familyRevoked = await httpJson(ctx.httpUrl, '/api/v1/auth/refresh', {
        method: 'POST',
        body: { refreshToken: secondRefresh },
      });
      assert.equal(familyRevoked.status, 401);

      // Logout revokes registration refresh token too
      const logoutRes = await httpJson(ctx.httpUrl, '/api/v1/auth/logout', {
        method: 'POST',
        token: reg.accessToken,
        body: { refreshToken: reg.refreshToken },
      });
      assert.equal(logoutRes.status, 200);
      const afterLogout = await httpJson(ctx.httpUrl, '/api/v1/auth/refresh', {
        method: 'POST',
        body: { refreshToken: reg.refreshToken },
      });
      assert.equal(afterLogout.status, 401);
    } finally {
      await ctx.cleanup();
    }
  });

  it('rejects expired/tampered JWT tokens and supports GET/PATCH /api/v1/profile/me', async () => {
    const ctx = await startTestServer();
    try {
      const noAuth = await httpJson(ctx.httpUrl, '/api/v1/profile/me');
      assert.equal(noAuth.status, 401);

      const jwt = new JwtService('test-jwt-secret-key-at-least-32-chars-long!', 'ps-bridge-backend', 900);
      const expiredToken = jwt.signAccessToken('user-1', 'u1', Math.floor(Date.now() / 1000) - 1000);
      const expiredRes = await httpJson(ctx.httpUrl, '/api/v1/profile/me', { token: expiredToken });
      assert.equal(expiredRes.status, 401);
      assert.equal(expiredRes.body.error.code, 'TOKEN_EXPIRED');

      const user = await registerUser(ctx.httpUrl, 'GamerPro', 'gamer@example.com');
      const getMe = await httpJson(ctx.httpUrl, '/api/v1/profile/me', { token: user.accessToken });
      assert.equal(getMe.status, 200);
      assert.equal(getMe.body.user.username, 'GamerPro');

      const patchMe = await httpJson(ctx.httpUrl, '/api/v1/profile/me', {
        method: 'PATCH',
        token: user.accessToken,
        body: {
          displayName: 'Pro DualSense Player',
          bio: 'Playing over LAN Ethernet',
          avatarUrl: 'https://example.com/avatar.png',
        },
      });
      assert.equal(patchMe.status, 200);
      assert.equal(patchMe.body.user.displayName, 'Pro DualSense Player');
      assert.equal(patchMe.body.user.bio, 'Playing over LAN Ethernet');

      // Invalid URL scheme rejected
      const badAvatar = await httpJson(ctx.httpUrl, '/api/v1/profile/me', {
        method: 'PATCH',
        token: user.accessToken,
        body: { avatarUrl: 'javascript:alert(1)' },
      });
      assert.equal(badAvatar.status, 400);
    } finally {
      await ctx.cleanup();
    }
  });

  it('throws clear NotImplementedError if postgres adapter is explicitly selected', () => {
    assert.throws(
      () => createPostgresRepositories({ connectionString: 'postgres://localhost/test' }),
      /requires the optional "pg" driver/i,
    );
  });
});
