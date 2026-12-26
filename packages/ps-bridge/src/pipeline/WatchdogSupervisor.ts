import { performance } from 'node:perf_hooks';
import { WATCHDOG_TIMEOUT_MS } from '@ps-bridge/shared-protocol';
import type {
  IPlayStationOutputDriver,
  WatchdogResetReason,
} from '../drivers/IPlayStationOutputDriver.js';

export type WatchdogState = 'ARMED' | 'ACTIVE' | 'WATCHDOG_NEUTRAL_TRIPPED' | 'STOPPED';

export interface WatchdogSupervisorOptions {
  readonly timeoutMs?: number;
  readonly tickIntervalMs?: number;
  readonly neutralPulseCount?: number;
  readonly neutralPulseSpacingMs?: number;
  readonly onTrip?: (reason: WatchdogResetReason, tripCount: number) => void;
}

/**
 * Independent high-precision dead-man switch (`10 ms` tick via `performance.now()`).
 *
 * If no valid newer authenticated input arrives within `timeoutMs` (default `120 ms`),
 * or on `SESSION_CLOSE` / disconnect / manual pause / emergency release:
 *   1. Transitions state to `WATCHDOG_NEUTRAL_TRIPPED`
 *   2. Increments `watchdogTripCount`
 *   3. Dispatches 3 consecutive neutral safe state pulses spaced `8 ms` apart
 *   4. Remains locked in neutral until explicitly unlocked by a fresh authenticated
 *      INPUT_FRAME with `sequenceNumber > lastAppliedSeq`.
 */
export class WatchdogSupervisor {
  public readonly timeoutMs: number;
  public readonly tickIntervalMs: number;
  public readonly neutralPulseCount: number;
  public readonly neutralPulseSpacingMs: number;

  private driver: IPlayStationOutputDriver;
  private onTrip?: (reason: WatchdogResetReason, tripCount: number) => void;

  private state: WatchdogState = 'STOPPED';
  private tickTimer: ReturnType<typeof setInterval> | null = null;
  private pulseTimers: Set<ReturnType<typeof setTimeout>> = new Set();

  private lastValidInputMs: number | null = null;
  private watchdogTripCount = 0;
  private lastTripReason: WatchdogResetReason | null = null;
  private lastTripAtMs: number | null = null;

  public constructor(driver: IPlayStationOutputDriver, options?: WatchdogSupervisorOptions) {
    this.driver = driver;
    this.timeoutMs = options?.timeoutMs ?? WATCHDOG_TIMEOUT_MS;
    this.tickIntervalMs = options?.tickIntervalMs ?? 10;
    this.neutralPulseCount = options?.neutralPulseCount ?? 3;
    this.neutralPulseSpacingMs = options?.neutralPulseSpacingMs ?? 8;
    this.onTrip = options?.onTrip;
  }

  public setDriver(driver: IPlayStationOutputDriver): void {
    this.driver = driver;
  }

  public start(): void {
    if (this.tickTimer !== null) return;
    this.state = 'ARMED';
    this.lastValidInputMs = null;
    this.tickTimer = setInterval(() => this.check(), this.tickIntervalMs);
    this.tickTimer.unref?.();
  }

  public stop(): void {
    if (this.tickTimer !== null) {
      clearInterval(this.tickTimer);
      this.tickTimer = null;
    }
    this.clearPendingPulses();
    this.state = 'STOPPED';
  }

  /** Records arrival of a valid authenticated input frame or keepalive. */
  public recordValidInput(nowMs = performance.now()): void {
    this.lastValidInputMs = nowMs;
    if (this.state === 'ARMED' || this.state === 'WATCHDOG_NEUTRAL_TRIPPED') {
      this.state = 'ACTIVE';
    }
  }

  /**
   * Manually triggers the dead-man neutral safety sequence immediately
   * (used on SESSION_CLOSE, transport disconnect, manual pause, emergency release).
   */
  public trip(reason: WatchdogResetReason): void {
    this.clearPendingPulses();
    this.state = 'WATCHDOG_NEUTRAL_TRIPPED';
    this.watchdogTripCount += 1;
    this.lastTripReason = reason;
    this.lastTripAtMs = performance.now();
    this.lastValidInputMs = null;

    // Emit pulse #1 immediately, then remaining pulses spaced `neutralPulseSpacingMs` apart.
    this.driver.applyNeutralSafeState(reason);
    for (let i = 1; i < this.neutralPulseCount; i += 1) {
      const delayMs = i * this.neutralPulseSpacingMs;
      const timer = setTimeout(() => {
        this.pulseTimers.delete(timer);
        if (this.state === 'WATCHDOG_NEUTRAL_TRIPPED') {
          this.driver.applyNeutralSafeState(reason);
        }
      }, delayMs);
      timer.unref?.();
      this.pulseTimers.add(timer);
    }

    this.onTrip?.(reason, this.watchdogTripCount);
  }

  /** Returns whether the watchdog currently locks output to neutral. */
  public isTripped(): boolean {
    return this.state === 'WATCHDOG_NEUTRAL_TRIPPED';
  }

  public getState(): WatchdogState {
    return this.state;
  }

  public getTripCount(): number {
    return this.watchdogTripCount;
  }

  public getLastTripReason(): WatchdogResetReason | null {
    return this.lastTripReason;
  }

  public getLastTripAtMs(): number | null {
    return this.lastTripAtMs;
  }

  public getMsSinceLastValidInput(nowMs = performance.now()): number | null {
    if (this.lastValidInputMs === null) return null;
    return Math.max(0, nowMs - this.lastValidInputMs);
  }

  private check(): void {
    if (this.state !== 'ACTIVE' || this.lastValidInputMs === null) {
      return;
    }
    const elapsed = performance.now() - this.lastValidInputMs;
    if (elapsed > this.timeoutMs) {
      this.trip('WATCHDOG_TIMEOUT');
    }
  }

  private clearPendingPulses(): void {
    for (const timer of this.pulseTimers) {
      clearTimeout(timer);
    }
    this.pulseTimers.clear();
  }
}
