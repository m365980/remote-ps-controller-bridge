import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import {
  CipherSuite,
  MAGIC_ENVELOPE,
  PROTOCOL_VERSION,
} from '@ps-bridge/shared-protocol';
import { TestWsClient, httpJson, registerUser, startTestServer } from './helpers.js';

describe('Prometheus /metrics Endpoint & Relay Counters', () => {
  it('exposes text/plain v0.0.4 metrics with zero PII and increments counters on real relay traffic', async () => {
    const ctx = await startTestServer({
      relayMaxPacketsPerSec: 300,
      relayBurstPackets: 32,
      logLevel: 'silent',
    });
    try {
      const host = await registerUser(ctx.httpUrl, 'MetricsHost', 'mhost@example.com');
      const peer = await registerUser(ctx.httpUrl, 'MetricsPeer', 'mpeer@example.com');

      const created = await httpJson(ctx.httpUrl, '/api/v1/sessions', {
        method: 'POST',
        token: host.accessToken,
      });
      const sessionId: string = created.body.sessionId;
      const joined = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: created.body.joinCode },
      });

      const wsHost = await TestWsClient.connect(ctx.wsUrl, host.accessToken);
      const wsPeer = await TestWsClient.connect(ctx.wsUrl, peer.accessToken);
      await wsHost.waitForJson((m) => m['type'] === 'welcome');
      await wsPeer.waitForJson((m) => m['type'] === 'welcome');

      wsHost.sendJson({ type: 'join_room', sessionId, ticket: created.body.hostTicket });
      await wsHost.waitForJson((m) => m['type'] === 'room_joined');
      wsPeer.sendJson({ type: 'join_room', sessionId, ticket: joined.body.peerTicket });
      await wsPeer.waitForJson((m) => m['type'] === 'room_joined');

      // Send 2 valid opaque 80B frames + 1 invalid frame
      const valid = Buffer.alloc(80);
      valid.writeUInt16LE(MAGIC_ENVELOPE, 0);
      valid.writeUInt8(PROTOCOL_VERSION, 2);
      valid.writeUInt8(CipherSuite.CHACHA20_POLY1305, 3);
      valid.writeUInt16LE(52, 6);
      valid.writeUInt32LE(1, 8);
      wsPeer.sendBinary(Buffer.from(valid));
      await wsHost.waitForBinary();

      valid.writeUInt32LE(2, 8);
      wsPeer.sendBinary(Buffer.from(valid));
      await wsHost.waitForBinary();

      const invalid = Buffer.alloc(200);
      wsPeer.sendBinary(invalid);
      await wsPeer.waitForJson((m) => m['type'] === 'error' && m['code'] === 'INVALID_BINARY_FRAME');

      const res = await fetch(`${ctx.httpUrl}/metrics`);
      assert.equal(res.status, 200);
      assert.match(res.headers.get('content-type') ?? '', /^text\/plain;\s*version=0\.0\.4/i);
      const body = await res.text();

      assert.match(body, /# TYPE ps_bridge_uptime_seconds gauge/);
      assert.match(body, /ps_bridge_db_healthy\{driver="sqlite"\} 1/);
      assert.match(body, /ps_bridge_http_requests_total\{method="POST",status="201"\} \d+/);
      assert.match(body, /ps_bridge_ws_connections_active 2/);
      assert.match(body, /ps_bridge_sessions_active 1/);
      assert.match(body, /ps_bridge_relay_binary_frames_forwarded_total 2/);
      assert.match(body, /ps_bridge_relay_binary_bytes_forwarded_total 160/);
      assert.match(body, /ps_bridge_relay_invalid_frames_dropped_total 1/);
      assert.match(body, /ps_bridge_relay_binary_frames_dropped_total 1/);

      // Ensure zero PII / tokens leak into /metrics
      assert.ok(!body.includes('mhost@example.com'));
      assert.ok(!body.includes(host.accessToken));
      assert.ok(!body.includes(sessionId));

      await Promise.all([wsHost.close(), wsPeer.close()]);
    } finally {
      await ctx.cleanup();
    }
  });
});
