import {
  DEFAULT_RATE_LIMIT_BURST,
  DEFAULT_RATE_LIMIT_PPS,
} from '../frames/constants.js';

export interface TokenBucketOptions {
  /** Sustained rate in packets per second (default: 300 pkt/s). */
  ratePerSecond?: number;
  /** Maximum burst capacity in packets (default: 32). */
  burstCapacity?: number;
}

/**
 * High-precision monotonic token-bucket rate limiter (§3.3 Gate 1: 300 pkt/s, burst 32).
 */
export class TokenBucketRateLimiter {
  public readonly ratePerSecond: number;
  public readonly burstCapacity: number;
  private tokens: number;
  private lastRefillMs: number;
  private readonly clock: () => number;

  constructor(
    options: TokenBucketOptions = {},
    clock: () => number = () => performance.now(),
  ) {
    this.ratePerSecond = options.ratePerSecond ?? DEFAULT_RATE_LIMIT_PPS;
    this.burstCapacity = options.burstCapacity ?? DEFAULT_RATE_LIMIT_BURST;
    this.tokens = this.burstCapacity;
    this.clock = clock;
    this.lastRefillMs = clock();
  }

  public get availableTokens(): number {
    return this.tokens;
  }

  public reset(nowMs: number = this.clock()): void {
    this.tokens = this.burstCapacity;
    this.lastRefillMs = nowMs;
  }

  private refill(nowMs: number): void {
    if (nowMs <= this.lastRefillMs) return;
    const elapsedSec = (nowMs - this.lastRefillMs) / 1000;
    this.tokens = Math.min(
      this.burstCapacity,
      this.tokens + elapsedSec * this.ratePerSecond,
    );
    this.lastRefillMs = nowMs;
  }

  /**
   * Attempt to consume `cost` tokens. Returns true if allowed, false if rate-limited.
   */
  public consume(cost = 1, nowMs: number = this.clock()): boolean {
    this.refill(nowMs);
    if (this.tokens >= cost) {
      this.tokens -= cost;
      return true;
    }
    return false;
  }
}
