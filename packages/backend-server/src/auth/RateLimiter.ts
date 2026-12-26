/**
 * Fixed-window sliding counter rate limiter for HTTP brute-force endpoints
 * (login/register, 6-char session join code guessing).
 *
 * For high-frequency binary WebSocket relay packet limiting (300 pkt/s, burst 32),
 * the signaling-relay hub uses `@ps-bridge/shared-protocol`'s `TokenBucketRateLimiter`.
 */
export class WindowRateLimiter {
  private readonly maxAttempts: number;
  private readonly windowMs: number;
  private readonly buckets = new Map<string, number[]>();
  private lastCleanupMs = 0;

  constructor(maxAttempts: number, windowMs: number) {
    this.maxAttempts = maxAttempts;
    this.windowMs = windowMs;
  }

  public consume(key: string, nowMs = Date.now()): { allowed: boolean; retryAfterSeconds: number; remaining: number } {
    this.maybeCleanup(nowMs);
    const cutoff = nowMs - this.windowMs;
    const existing = this.buckets.get(key) ?? [];
    const active = existing.filter((ts) => ts > cutoff);

    if (active.length >= this.maxAttempts) {
      const oldest = active[0] ?? nowMs;
      const retryAfterMs = Math.max(1000, oldest + this.windowMs - nowMs);
      this.buckets.set(key, active);
      return {
        allowed: false,
        retryAfterSeconds: Math.ceil(retryAfterMs / 1000),
        remaining: 0,
      };
    }

    active.push(nowMs);
    this.buckets.set(key, active);
    return {
      allowed: true,
      retryAfterSeconds: 0,
      remaining: Math.max(0, this.maxAttempts - active.length),
    };
  }

  public reset(key: string): void {
    this.buckets.delete(key);
  }

  private maybeCleanup(nowMs: number): void {
    if (nowMs - this.lastCleanupMs < this.windowMs) return;
    this.lastCleanupMs = nowMs;
    const cutoff = nowMs - this.windowMs;
    for (const [key, timestamps] of this.buckets.entries()) {
      const active = timestamps.filter((ts) => ts > cutoff);
      if (active.length === 0) {
        this.buckets.delete(key);
      } else {
        this.buckets.set(key, active);
      }
    }
  }
}
