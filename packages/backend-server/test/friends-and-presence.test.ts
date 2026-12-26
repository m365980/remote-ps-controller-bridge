import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { TestWsClient, httpJson, registerUser, startTestServer } from './helpers.js';

describe('Friends & Online Presence Notifications', () => {
  it('supports search, request, accept, decline, remove, and real-time WS presence pushes', async () => {
    const ctx = await startTestServer();
    try {
      const alice = await registerUser(ctx.httpUrl, 'HostAlice', 'alice@ps.local', 'Password123!');
      const bob = await registerUser(ctx.httpUrl, 'PlayerBob', 'bob@ps.local', 'Password123!');
      const charlie = await registerUser(ctx.httpUrl, 'PlayerCharlie', 'charlie@ps.local', 'Password123!');

      // Search excludes self
      const search = await httpJson(ctx.httpUrl, '/api/v1/friends/search?q=player', {
        token: alice.accessToken,
      });
      assert.equal(search.status, 200);
      assert.equal(search.body.users.length, 2);

      // Cannot request self
      const selfReq = await httpJson(ctx.httpUrl, '/api/v1/friends/request', {
        method: 'POST',
        token: alice.accessToken,
        body: { targetUserId: alice.user.id },
      });
      assert.equal(selfReq.status, 400);

      // Connect Alice WS to receive live friend events
      const wsAlice = await TestWsClient.connect(ctx.wsUrl, alice.accessToken);
      await wsAlice.waitForJson((m) => m['type'] === 'welcome');

      // Alice sends friend request to Bob
      const reqRes = await httpJson(ctx.httpUrl, '/api/v1/friends/request', {
        method: 'POST',
        token: alice.accessToken,
        body: { username: 'PlayerBob' },
      });
      assert.equal(reqRes.status, 201);
      const friendshipId: string = reqRes.body.friendship.id;

      // Requester cannot accept their own request
      const selfAccept = await httpJson(ctx.httpUrl, `/api/v1/friends/${friendshipId}/accept`, {
        method: 'POST',
        token: alice.accessToken,
      });
      assert.equal(selfAccept.status, 403);

      // Duplicate pending request rejected
      const dupReq = await httpJson(ctx.httpUrl, '/api/v1/friends/request', {
        method: 'POST',
        token: alice.accessToken,
        body: { targetUserId: bob.user.id },
      });
      assert.equal(dupReq.status, 409);

      // Bob lists incoming requests & accepts
      const bobList = await httpJson(ctx.httpUrl, '/api/v1/friends', { token: bob.accessToken });
      assert.equal(bobList.status, 200);
      assert.equal(bobList.body.incomingRequests.length, 1);

      const acceptRes = await httpJson(ctx.httpUrl, `/api/v1/friends/${friendshipId}/accept`, {
        method: 'POST',
        token: bob.accessToken,
      });
      assert.equal(acceptRes.status, 200);
      assert.equal(acceptRes.body.friendship.status, 'accepted');

      // Alice gets live friend_accepted notification
      const acceptedPush = await wsAlice.waitForJson(
        (m) => m['type'] === 'friend_presence' && m['event'] === 'friend_accepted',
      );
      assert.equal(acceptedPush['userId'], bob.user.id);

      // When Bob connects WS -> Alice receives online presence push
      const wsBob = await TestWsClient.connect(ctx.wsUrl, bob.accessToken);
      await wsBob.waitForJson((m) => m['type'] === 'welcome');
      const onlinePush = await wsAlice.waitForJson(
        (m) => m['type'] === 'friend_presence' && m['userId'] === bob.user.id && m['online'] === true,
      );
      assert.equal(onlinePush['online'], true);

      // Friends list shows Bob as online
      const aliceList = await httpJson(ctx.httpUrl, '/api/v1/friends', { token: alice.accessToken });
      assert.equal(aliceList.body.friends.length, 1);
      assert.equal(aliceList.body.friends[0].online, true);

      // When Bob disconnects WS -> Alice receives offline presence push
      await wsBob.close();
      const offlinePush = await wsAlice.waitForJson(
        (m) => m['type'] === 'friend_presence' && m['userId'] === bob.user.id && m['online'] === false,
      );
      assert.equal(offlinePush['online'], false);

      // Decline workflow with Charlie
      const reqCharlie = await httpJson(ctx.httpUrl, '/api/v1/friends/request', {
        method: 'POST',
        token: alice.accessToken,
        body: { targetUserId: charlie.user.id },
      });
      assert.equal(reqCharlie.status, 201);
      const declineRes = await httpJson(
        ctx.httpUrl,
        `/api/v1/friends/${reqCharlie.body.friendship.id}/decline`,
        { method: 'POST', token: charlie.accessToken },
      );
      assert.equal(declineRes.status, 200);
      assert.equal(declineRes.body.friendship.status, 'declined');

      // Remove friendship with Bob
      const delRes = await httpJson(ctx.httpUrl, `/api/v1/friends/${friendshipId}`, {
        method: 'DELETE',
        token: alice.accessToken,
      });
      assert.equal(delRes.status, 200);
      const afterDel = await httpJson(ctx.httpUrl, '/api/v1/friends', { token: alice.accessToken });
      assert.equal(afterDel.body.friends.length, 0);

      await wsAlice.close();
    } finally {
      await ctx.cleanup();
    }
  });
});
