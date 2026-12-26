import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { TelemetryTracker } from '../src/index.js';

describe('TelemetryTracker', () => {
  it('computes instantaneous RTT and EWMA average latency (alpha = 0.125)', () => {
    const tracker = new TelemetryTracker();
    const rtt1 = tracker.recordPong(1000n, 21500n, 500n); // (20500 - 500)/1000 = 20.0 ms
    assert.equal(rtt1, 20.0);
    assert.equal(tracker.getSnapshot().avgLatencyMs, 20.0);

    tracker.recordRttMs(36.0); // 0.125 * 36 + 0.875 * 20 = 4.5 + 17.5 = 22.0 ms
    const snap = tracker.getSnapshot();
    assert.equal(snap.pingMs, 36.0);
    assert.equal(snap.avgLatencyMs, 22.0);
  });

  it('computes RFC 3550 smoothed jitter', () => {
    const tracker = new TelemetryTracker();
    tracker.recordTransitSample(0n, 10.0); // transit = 10
    tracker.recordTransitSample(8000n, 22.0); // transit = 14 -> delta = 4 -> J = 4/16 = 0.25
    assert.equal(tracker.getSnapshot().jitterMs, 0.25);

    tracker.recordTransitSample(16000n, 30.0); // transit = 14 -> delta = 0 -> J = 0.25 - 0.25/16
    assert.ok(Math.abs(tracker.getSnapshot().jitterMs - 0.234375) < 1e-9);
  });

  it('computes 256-seq sliding packet loss and guards out-of-order frames', () => {
    const tracker = new TelemetryTracker();
    // Send 1, 2, 4, 5 (missing 3 -> 20% loss over span 5)
    assert.equal(tracker.recordInputFrame(1, 80, 1000).shouldApply, true);
    assert.equal(tracker.recordInputFrame(2, 80, 1008).shouldApply, true);
    assert.equal(tracker.recordInputFrame(4, 80, 1024).shouldApply, true);
    assert.equal(tracker.recordInputFrame(5, 80, 1032).shouldApply, true);
    assert.ok(Math.abs(tracker.packetLossPct - 20.0) < 1e-6);

    // Delayed #3 arrives: NOT applied (Gate 5), IS counted in telemetry -> 0% loss!
    const delayed = tracker.recordInputFrame(3, 80, 1040);
    assert.equal(delayed.shouldApply, false);
    assert.equal(delayed.isOutOfOrder, true);
    assert.equal(delayed.isDuplicate, false);
    assert.equal(tracker.packetLossPct, 0);

    // Duplicate #4 arrives: NOT applied, flagged duplicate
    const dup = tracker.recordInputFrame(4, 80, 1048);
    assert.equal(dup.shouldApply, false);
    assert.equal(dup.isDuplicate, true);

    const snap = tracker.getSnapshot(1048);
    assert.equal(snap.lastAppliedSequence, 5);
    assert.equal(snap.receivedCount, 6);
    assert.equal(snap.outOfOrderCount, 2);
    assert.equal(snap.duplicateCount, 1);
    assert.equal(snap.packetsPerSecond, 6);
    assert.ok(Math.abs(snap.bitrateKbps - (6 * 80 * 8) / 1000) < 1e-6);
  });
});
