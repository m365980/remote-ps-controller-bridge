import {
  ANTI_REPLAY_WINDOW_SIZE,
  MAX_PACKET_COUNTER,
} from '../frames/constants.js';
import {
  ProtocolErrorCode,
  type ProtocolErrorCodeValue,
} from '../validation/errors.js';

export type AntiReplayCheckResult =
  | { ok: true }
  | { ok: false; code: ProtocolErrorCodeValue; reason: string };

const WINDOW_MASK_64 = (1n << BigInt(ANTI_REPLAY_WINDOW_SIZE)) - 1n;

/**
 * RFC 6479 64-packet sliding bitmap anti-replay window.
 *
 * Strictly separates pre-crypto check (`check`) from post-AEAD commit (`commit`)
 * so unauthenticated/tampered packets can NEVER advance the window.
 */
export class AntiReplayWindow {
  private initialized = false;
  private maxAuthenticatedCounter = 0;
  private bitmap = 0n;

  public get maxCounter(): number {
    return this.maxAuthenticatedCounter;
  }

  public get isInitialized(): boolean {
    return this.initialized;
  }

  public get bitmapSnapshot(): bigint {
    return this.bitmap;
  }

  public reset(): void {
    this.initialized = false;
    this.maxAuthenticatedCounter = 0;
    this.bitmap = 0n;
  }

  /**
   * Non-mutating check executed BEFORE AEAD decryption (Gate 2).
   */
  public check(packetCounter: number): AntiReplayCheckResult {
    if (
      !Number.isInteger(packetCounter) ||
      packetCounter <= 0 ||
      packetCounter > MAX_PACKET_COUNTER
    ) {
      return {
        ok: false,
        code: ProtocolErrorCode.ERR_REPLAY_EXPIRED,
        reason: `Invalid packet counter: ${packetCounter}`,
      };
    }

    if (!this.initialized) {
      return { ok: true };
    }

    if (packetCounter > this.maxAuthenticatedCounter) {
      return { ok: true };
    }

    const diff = this.maxAuthenticatedCounter - packetCounter;
    if (diff >= ANTI_REPLAY_WINDOW_SIZE) {
      return {
        ok: false,
        code: ProtocolErrorCode.ERR_REPLAY_EXPIRED,
        reason: `Counter ${packetCounter} expired behind max ${this.maxAuthenticatedCounter}`,
      };
    }

    const mask = 1n << BigInt(diff);
    if ((this.bitmap & mask) !== 0n) {
      return {
        ok: false,
        code: ProtocolErrorCode.ERR_REPLAY_DUPLICATE,
        reason: `Counter ${packetCounter} already authenticated`,
      };
    }

    return { ok: true };
  }

  /**
   * Mutate the sliding bitmap ONLY AFTER AEAD authentication succeeds (Gate 3).
   */
  public commit(packetCounter: number): void {
    if (
      !Number.isInteger(packetCounter) ||
      packetCounter <= 0 ||
      packetCounter > MAX_PACKET_COUNTER
    ) {
      return;
    }

    if (!this.initialized) {
      this.initialized = true;
      this.maxAuthenticatedCounter = packetCounter;
      this.bitmap = 1n;
      return;
    }

    if (packetCounter > this.maxAuthenticatedCounter) {
      const diff = packetCounter - this.maxAuthenticatedCounter;
      if (diff >= ANTI_REPLAY_WINDOW_SIZE) {
        this.bitmap = 1n;
      } else {
        this.bitmap = ((this.bitmap << BigInt(diff)) | 1n) & WINDOW_MASK_64;
      }
      this.maxAuthenticatedCounter = packetCounter;
      return;
    }

    const diff = this.maxAuthenticatedCounter - packetCounter;
    if (diff < ANTI_REPLAY_WINDOW_SIZE) {
      this.bitmap |= 1n << BigInt(diff);
    }
  }
}
