import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { TestWsClient, httpJson, registerUser, startTestServer } from './helpers.js';

describe('Sessions, Invites, Rate Limits & ICE Servers', () => {
  it('handles full private session lifecycle, friend invite WS push, and close notification', async () => {
    const ctx = await startTestServer({
      iceServers: [
        { urls: 'stun:stun.example.com:3478' },
        { urls: 'turn:turn.example.com:3478', username: 'u', credential: 'p' },
      ],
    });
    try {
      const host = await registerUser(ctx.httpUrl, 'PsHostA', 'host@ps.local');
      const peer = await registerUser(ctx.httpUrl, 'RemoteB', 'peer@ps.local');
      const stranger = await registerUser(ctx.httpUrl, 'StrangerC', 'stranger@ps.local');

      // ICE servers endpoint
      const iceRes = await httpJson(ctx.httpUrl, '/api/v1/ice-servers', { token: host.accessToken });
      assert.equal(iceRes.status, 200);
      assert.equal(iceRes.body.iceServers.length, 2);

      // Make host & peer friends
      const fr = await httpJson(ctx.httpUrl, '/api/v1/friends/request', {
        method: 'POST',
        token: host.accessToken,
        body: { targetUserId: peer.user.id },
      });
      await httpJson(ctx.httpUrl, `/api/v1/friends/${fr.body.friendship.id}/accept`, {
        method: 'POST',
        token: peer.accessToken,
      });

      const wsPeer = await TestWsClient.connect(ctx.wsUrl, peer.accessToken);
      await wsPeer.waitForJson((m) => m['type'] === 'welcome');

      // Host creates private session
      const createRes = await httpJson(ctx.httpUrl, '/api/v1/sessions', {
        method: 'POST',
        token: host.accessToken,
        body: { driverMode: 'mock-loopback', consoleType: 'ps5', consoleName: 'Living Room PS5' },
      });
      assert.equal(createRes.status, 201);
      const { sessionId, joinCode, hostTicket } = createRes.body;
      assert.match(joinCode, /^[0-9A-HJKMNP-TV-Z]{6}$/);
      assert.ok(hostTicket.length >= 24);

      // Inviting a non-friend is rejected
      const badInvite = await httpJson(ctx.httpUrl, `/api/v1/sessions/${sessionId}/invite`, {
        method: 'POST',
        token: host.accessToken,
        body: { friendUserId: stranger.user.id },
      });
      assert.equal(badInvite.status, 403);

      // Host invites accepted friend -> live WS push
      const inviteRes = await httpJson(ctx.httpUrl, `/api/v1/sessions/${sessionId}/invite`, {
        method: 'POST',
        token: host.accessToken,
        body: { friendUserId: peer.user.id },
      });
      assert.equal(inviteRes.status, 201);

      const invitePush = await wsPeer.waitForJson((m) => m['type'] === 'session_invite');
      assert.equal(invitePush['sessionId'], sessionId);
      assert.equal(invitePush['joinCode'], joinCode);

      // Pending invites REST endpoint returns it too
      const pending = await httpJson(ctx.httpUrl, '/api/v1/sessions/invites', { token: peer.accessToken });
      assert.equal(pending.status, 200);
      assert.equal(pending.body.invites.length, 1);

      // Stranger cannot read private session
      const strangerGet = await httpJson(ctx.httpUrl, `/api/v1/sessions/${sessionId}`, {
        token: stranger.accessToken,
      });
      assert.equal(strangerGet.status, 403);

      // Host cannot join own session as peer
      const selfJoin = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: host.accessToken,
        body: { code: joinCode },
      });
      assert.equal(selfJoin.status, 400);

      // Peer joins with lowercase / hyphenated code (Crockford normalization)
      const joinRes = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: `${joinCode.slice(0, 3).toLowerCase()}-${joinCode.slice(3).toLowerCase()}` },
      });
      assert.equal(joinRes.status, 200);
      assert.equal(joinRes.body.session.status, 'active');
      assert.ok(joinRes.body.peerTicket.length >= 24);

      // Session full -> stranger rejected
      const fullJoin = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: stranger.accessToken,
        body: { code: joinCode },
      });
      assert.equal(fullJoin.status, 409);

      // Peer leaves session -> becomes waiting again
      const leaveRes = await httpJson(ctx.httpUrl, `/api/v1/sessions/${sessionId}/leave`, {
        method: 'POST',
        token: peer.accessToken,
      });
      assert.equal(leaveRes.status, 200);
      assert.equal(leaveRes.body.session.status, 'waiting');
      assert.equal(leaveRes.body.session.peerUserId, null);

      // Peer rejoins, connects WS room, then host closes session -> session_closed push
      const rejoin = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: joinCode },
      });
      wsPeer.sendJson({ type: 'join_room', sessionId, ticket: rejoin.body.peerTicket });
      await wsPeer.waitForJson((m) => m['type'] === 'room_joined');

      const closeRes = await httpJson(ctx.httpUrl, `/api/v1/sessions/${sessionId}`, {
        method: 'DELETE',
        token: host.accessToken,
      });
      assert.equal(closeRes.status, 200);

      const closedPush = await wsPeer.waitForJson((m) => m['type'] === 'session_closed');
      assert.equal(closedPush['sessionId'], sessionId);

      await wsPeer.close();
    } finally {
      await ctx.cleanup();
    }
  });

  it('rate-limits brute-force session join attempts with 429', async () => {
    const ctx = await startTestServer({ joinMaxAttemptsPerMinute: 3 });
    try {
      const peer = await registerUser(ctx.httpUrl, 'BruteUser', 'brute@ps.local');

      for (let i = 0; i < 3; i++) {
        const res = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
          method: 'POST',
          token: peer.accessToken,
          body: { code: '000000' },
        });
        assert.equal(res.status, 404);
      }

      const blocked = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: '000000' },
      });
      assert.equal(blocked.status, 429);
      assert.ok(Number(blocked.headers.get('retry-after')) >= 1);
    } finally {
      await ctx.cleanup();
    }
  });
});
