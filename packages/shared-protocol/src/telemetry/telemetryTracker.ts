import {
  EWMA_ALPHA,
  TELEMETRY_LOSS_WINDOW_SIZE,
} from '../frames/constants.js';

export interface SequenceRecordResult {
  /** True when the sequence is strictly newer than any previously applied frame. */
  shouldApply: boolean;
  /** True when the frame arrived behind the highest seen sequence. */
  isOutOfOrder: boolean;
  /** True when the exact sequence was already observed in the 256-slot window. */
  isDuplicate: boolean;
}

export interface TelemetrySnapshot {
  /** Most recent instantaneous RTT in ms. */
  pingMs: number;
  /** EWMA average latency in ms (alpha = 0.125). */
  avgLatencyMs: number;
  /** RFC 3550 smoothed jitter in ms. */
  jitterMs: number;
  /** Rolling 256-sequence packet loss percentage (0..100). */
  packetLossPct: number;
  /** Measured receive packet rate (packets/sec) over rolling window. */
  packetsPerSecond: number;
  /** Measured receive wire bitrate (kbps) over rolling window. */
  bitrateKbps: number;
  /** Total received input frames. */
  receivedCount: number;
  /** Total out-of-order input frames observed. */
  outOfOrderCount: number;
  /** Total duplicate input frames observed. */
  duplicateCount: number;
  /** Highest applied input sequence number. */
  lastAppliedSequence: number;
  /** Total security / validation rejections. */
  rejectedCount: number;
  /** Total watchdog neutral trip events. */
  watchdogTripCount: number;
}

interface RateSample {
  timestampMs: number;
  bytes: number;
}

/**
 * Tracks real-time session telemetry matching docs/02-system-architecture-and-mvp.md §3.3 & §3.4:
 * - Instantaneous RTT & EWMA average latency (alpha = 0.125, 1-alpha = 0.875)
 * - RFC 3550 smoothed jitter: J_i = J_{i-1} + (|D| - J_{i-1}) / 16
 * - 256-sequence sliding bitmap packet loss percentage
 * - Rolling bitrate (kbps) and packet rate (pps)
 * - Gate 5 monotonic out-of-order input frame guard
 */
export class TelemetryTracker {
  private readonly ewmaAlpha: number;
  private readonly rateWindowMs: number;
  private readonly lossWindowSize = TELEMETRY_LOSS_WINDOW_SIZE;

  // RTT / EWMA
  private hasRttSample = false;
  private lastPingMs = 0;
  private ewmaLatencyMs = 0;

  // RFC 3550 Jitter
  private hasTransitSample = false;
  private prevTransitMs = 0;
  private jitterMs = 0;

  // 256-seq sliding bitmap (4 x 64-bit chunks? Even simpler in JS: 256-bit bigint!)
  private lossInitialized = false;
  private maxObservedSeq = 0;
  private seqBitmap = 0n;
  private readonly fullWindowMask = (1n << BigInt(TELEMETRY_LOSS_WINDOW_SIZE)) - 1n;

  // Gate 5 monotonic guard
  private lastAppliedSeq = 0;

  // Counters
  private receivedCount = 0;
  private outOfOrderCount = 0;
  private duplicateCount = 0;
  private rejectedCount = 0;
  private watchdogTripCount = 0;

  // Rolling bitrate/pps samples
  private rateSamples: RateSample[] = [];
  private rateWindowBytes = 0;

  constructor(options?: { ewmaAlpha?: number; rateWindowMs?: number }) {
    this.ewmaAlpha = options?.ewmaAlpha ?? EWMA_ALPHA;
    this.rateWindowMs = options?.rateWindowMs ?? 1000;
  }

  public reset(): void {
    this.hasRttSample = false;
    this.lastPingMs = 0;
    this.ewmaLatencyMs = 0;
    this.hasTransitSample = false;
    this.prevTransitMs = 0;
    this.jitterMs = 0;
    this.lossInitialized = false;
    this.maxObservedSeq = 0;
    this.seqBitmap = 0n;
    this.lastAppliedSeq = 0;
    this.receivedCount = 0;
    this.outOfOrderCount = 0;
    this.duplicateCount = 0;
    this.rejectedCount = 0;
    this.watchdogTripCount = 0;
    this.rateSamples = [];
    this.rateWindowBytes = 0;
  }

  /**
   * Compute RTT from a PONG frame and update instantaneous + EWMA latency.
   * Formula (§3.4): ((nowUs - originSendUs) - peerProcessDeltaUs) / 1000.0
   */
  public recordPong(
    originSendUs: bigint,
    nowUs: bigint,
    peerProcessDeltaUs: bigint = 0n,
  ): number {
    const rawUs = nowUs - originSendUs - peerProcessDeltaUs;
    const rttMs = rawUs > 0n ? Number(rawUs) / 1000.0 : 0;
    this.recordRttMs(rttMs);
    return rttMs;
  }

  /**
   * Record a direct RTT measurement in milliseconds.
   */
  public recordRttMs(rttMs: number): void {
    const clamped = Math.max(0, Number.isFinite(rttMs) ? rttMs : 0);
    this.lastPingMs = clamped;
    if (!this.hasRttSample) {
      this.hasRttSample = true;
      this.ewmaLatencyMs = clamped;
    } else {
      this.ewmaLatencyMs =
        this.ewmaAlpha * clamped + (1 - this.ewmaAlpha) * this.ewmaLatencyMs;
    }
  }

  /**
   * Update RFC 3550 smoothed jitter using sender timestamp (us) and receiver timestamp (ms).
   */
  public recordTransitSample(
    senderTimestampUs: bigint,
    receiverTimestampMs: number,
  ): void {
    const senderMs = Number(senderTimestampUs) / 1000.0;
    const transitMs = receiverTimestampMs - senderMs;
    if (!this.hasTransitSample) {
      this.hasTransitSample = true;
      this.prevTransitMs = transitMs;
      return;
    }
    const delta = Math.abs(transitMs - this.prevTransitMs);
    this.prevTransitMs = transitMs;
    this.jitterMs += (delta - this.jitterMs) / 16.0;
  }

  /**
   * Record an incoming authenticated input frame into telemetry AND evaluate
   * the Gate 5 monotonic out-of-order guard.
   */
  public recordInputFrame(
    sequenceNumber: number,
    wireBytes: number,
    nowMs: number = performance.now(),
    senderTimestampUs?: bigint,
  ): SequenceRecordResult {
    const seq = sequenceNumber >>> 0;
    this.receivedCount += 1;

    // Rolling rate window
    this.rateSamples.push({ timestampMs: nowMs, bytes: wireBytes });
    this.rateWindowBytes += wireBytes;
    this.pruneRateWindow(nowMs);

    if (senderTimestampUs !== undefined) {
      this.recordTransitSample(senderTimestampUs, nowMs);
    }

    // 256-seq sliding bitmap update
    let isDuplicate = false;
    let isOutOfOrder = false;

    if (!this.lossInitialized) {
      this.lossInitialized = true;
      this.maxObservedSeq = seq;
      this.seqBitmap = 1n;
    } else if (seq > this.maxObservedSeq) {
      const diff = seq - this.maxObservedSeq;
      if (diff >= this.lossWindowSize) {
        this.seqBitmap = 1n;
      } else {
        this.seqBitmap =
          ((this.seqBitmap << BigInt(diff)) | 1n) & this.fullWindowMask;
      }
      this.maxObservedSeq = seq;
    } else {
      const diff = this.maxObservedSeq - seq;
      isOutOfOrder = true;
      this.outOfOrderCount += 1;
      if (diff < this.lossWindowSize) {
        const bit = 1n << BigInt(diff);
        if ((this.seqBitmap & bit) !== 0n) {
          isDuplicate = true;
          this.duplicateCount += 1;
        } else {
          this.seqBitmap |= bit;
        }
      } else {
        // Too old for bitmap; treat as duplicate/stale
        isDuplicate = true;
        this.duplicateCount += 1;
      }
    }

    // Gate 5 monotonic apply guard
    const shouldApply = seq > this.lastAppliedSeq;
    if (shouldApply) {
      this.lastAppliedSeq = seq;
    }

    return {
      shouldApply,
      isOutOfOrder,
      isDuplicate,
    };
  }

  public recordRejectedPacket(): void {
    this.rejectedCount += 1;
  }

  public recordWatchdogTrip(): void {
    this.watchdogTripCount += 1;
  }

  public get packetLossPct(): number {
    if (!this.lossInitialized) return 0;
    // Span observed inside the sliding 256-sequence window
    // For sequences starting at >=1, span is min(256, maxObservedSeq) when low seqs started at 1,
    // or more generally the distance from the lowest observed bit inside the window + 1.
    // Using exact span between highest and lowest received bit in window accurately handles
    // arbitrary starting sequence numbers AND detects gaps cleanly.
    const expectedWindowCount = Math.min(
      this.lossWindowSize,
      Math.max(1, this.highestBitSpan()),
    );
    const receivedUniqueCount = popCountBigInt(this.seqBitmap);
    const missing = Math.max(0, expectedWindowCount - receivedUniqueCount);
    return (missing / expectedWindowCount) * 100.0;
  }

  private highestBitSpan(): number {
    if (this.seqBitmap === 0n) return 0;
    // Find index of MSB in seqBitmap (0..255)
    let x = this.seqBitmap;
    let msb = 0;
    while (x > 1n) {
      x >>= 1n;
      msb += 1;
    }
    return msb + 1;
  }

  private pruneRateWindow(nowMs: number): void {
    const cutoff = nowMs - this.rateWindowMs;
    while (this.rateSamples.length > 0) {
      const oldest = this.rateSamples[0];
      if (!oldest || oldest.timestampMs >= cutoff) break;
      this.rateWindowBytes -= oldest.bytes;
      this.rateSamples.shift();
    }
  }

  public getSnapshot(nowMs: number = performance.now()): TelemetrySnapshot {
    this.pruneRateWindow(nowMs);
    const windowSec = this.rateWindowMs / 1000.0;
    const pps = windowSec > 0 ? this.rateSamples.length / windowSec : 0;
    const bitrateKbps =
      windowSec > 0 ? (this.rateWindowBytes * 8) / 1000.0 / windowSec : 0;

    return {
      pingMs: this.lastPingMs,
      avgLatencyMs: this.ewmaLatencyMs,
      jitterMs: this.jitterMs,
      packetLossPct: this.packetLossPct,
      packetsPerSecond: pps,
      bitrateKbps,
      receivedCount: this.receivedCount,
      outOfOrderCount: this.outOfOrderCount,
      duplicateCount: this.duplicateCount,
      lastAppliedSequence: this.lastAppliedSeq,
      rejectedCount: this.rejectedCount,
      watchdogTripCount: this.watchdogTripCount,
    };
  }
}

function popCountBigInt(value: bigint): number {
  let count = 0;
  let v = value;
  while (v > 0n) {
    v &= v - 1n;
    count += 1;
  }
  return count;
}
