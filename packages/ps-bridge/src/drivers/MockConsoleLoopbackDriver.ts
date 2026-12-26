import { performance } from 'node:perf_hooks';
import {
  cloneNormalizedState,
  createNeutralPlayStationState,
  isStateZeroed,
  type ConsoleConnectionStatus,
  type DriverTargetConfig,
  type IPlayStationOutputDriver,
  type NormalizedPlayStationState,
  type WatchdogResetReason,
} from './IPlayStationOutputDriver.js';

export interface RecordedDriverEvent {
  readonly index: number;
  readonly receivedAtMs: number;
  readonly kind: 'STATE' | 'NEUTRAL';
  readonly reason?: WatchdogResetReason;
  readonly state: NormalizedPlayStationState;
  readonly applyLatencyMs: number;
}

export interface MockDriverTelemetrySummary {
  readonly totalEvents: number;
  readonly stateEvents: number;
  readonly neutralPulseCount: number;
  readonly lastSequenceNumber: number;
  readonly lastReceivedAtMs: number | null;
  readonly minApplyLatencyMs: number;
  readonly maxApplyLatencyMs: number;
  readonly avgApplyLatencyMs: number;
  readonly p99ApplyLatencyMs: number;
}

export class MockConsoleLoopbackDriver implements IPlayStationOutputDriver {
  public readonly driverId = 'mock-loopback' as const;

  private connected = false;
  private consoleType: 'PS4' | 'PS5' | 'LOOPBACK' = 'LOOPBACK';
  private connectedAtMs: number | undefined;
  private events: RecordedDriverEvent[] = [];
  private currentState: NormalizedPlayStationState = createNeutralPlayStationState('DRIVER_DISCONNECT');
  private neutralPulseCount = 0;
  private stateEventCount = 0;
  private maxHistory: number;
  private onStateApplied?: (event: RecordedDriverEvent) => void;

  public constructor(options?: {
    maxHistory?: number;
    onStateApplied?: (event: RecordedDriverEvent) => void;
  }) {
    this.maxHistory = options?.maxHistory ?? 10_000;
    this.onStateApplied = options?.onStateApplied;
  }

  public async connect(config: DriverTargetConfig): Promise<ConsoleConnectionStatus> {
    this.connected = true;
    this.consoleType = config.consoleType ?? 'LOOPBACK';
    this.connectedAtMs = performance.now();
    return this.getStatus();
  }

  public applyControllerState(state: NormalizedPlayStationState): void {
    const start = performance.now();
    const cloned = cloneNormalizedState(state);
    this.currentState = cloned;
    this.stateEventCount += 1;
    const applyLatencyMs = performance.now() - start;
    const event: RecordedDriverEvent = {
      index: this.stateEventCount + this.neutralPulseCount,
      receivedAtMs: start,
      kind: 'STATE',
      state: cloned,
      applyLatencyMs,
    };
    this.pushEvent(event);
    this.onStateApplied?.(event);
  }

  public applyNeutralSafeState(reason: WatchdogResetReason): void {
    const start = performance.now();
    const neutral = createNeutralPlayStationState(
      reason,
      this.currentState.sequenceNumber,
      BigInt(Math.round(start * 1000)),
    );
    this.currentState = neutral;
    this.neutralPulseCount += 1;
    const applyLatencyMs = performance.now() - start;
    const event: RecordedDriverEvent = {
      index: this.stateEventCount + this.neutralPulseCount,
      receivedAtMs: start,
      kind: 'NEUTRAL',
      reason,
      state: neutral,
      applyLatencyMs,
    };
    this.pushEvent(event);
    this.onStateApplied?.(event);
  }

  public async disconnect(): Promise<void> {
    this.connected = false;
    this.applyNeutralSafeState('DRIVER_DISCONNECT');
  }

  public getStatus(): ConsoleConnectionStatus {
    return {
      driverId: this.driverId,
      connected: this.connected,
      consoleType: this.consoleType,
      host: 'loopback',
      detail: this.connected
        ? `Mock console loopback active (${this.stateEventCount} states, ${this.neutralPulseCount} neutral pulses)`
        : 'Mock console loopback disconnected',
      connectedAtMs: this.connectedAtMs,
    };
  }

  public getCurrentState(): NormalizedPlayStationState {
    return cloneNormalizedState(this.currentState);
  }

  public getEvents(): readonly RecordedDriverEvent[] {
    return this.events;
  }

  public getNeutralEvents(): readonly RecordedDriverEvent[] {
    return this.events.filter((e) => e.kind === 'NEUTRAL');
  }

  public getStateEvents(): readonly RecordedDriverEvent[] {
    return this.events.filter((e) => e.kind === 'STATE');
  }

  public getNeutralPulseCount(): number {
    return this.neutralPulseCount;
  }

  public isCurrentStateNeutral(): boolean {
    return isStateZeroed(this.currentState);
  }

  public getTelemetrySummary(): MockDriverTelemetrySummary {
    const latencies = this.events.map((e) => e.applyLatencyMs).sort((a, b) => a - b);
    const total = this.stateEventCount + this.neutralPulseCount;
    const sum = latencies.reduce((acc, v) => acc + v, 0);
    const p99Index = latencies.length === 0 ? 0 : Math.min(latencies.length - 1, Math.floor(latencies.length * 0.99));
    return {
      totalEvents: total,
      stateEvents: this.stateEventCount,
      neutralPulseCount: this.neutralPulseCount,
      lastSequenceNumber: this.currentState.sequenceNumber,
      lastReceivedAtMs: this.events.length > 0 ? this.events[this.events.length - 1]!.receivedAtMs : null,
      minApplyLatencyMs: latencies.length > 0 ? latencies[0]! : 0,
      maxApplyLatencyMs: latencies.length > 0 ? latencies[latencies.length - 1]! : 0,
      avgApplyLatencyMs: latencies.length > 0 ? sum / latencies.length : 0,
      p99ApplyLatencyMs: latencies.length > 0 ? latencies[p99Index]! : 0,
    };
  }

  /** Assertion helper for E2E and unit tests. */
  public assertCurrentNeutral(label = 'current state'): void {
    if (!this.isCurrentStateNeutral()) {
      throw new Error(
        `Expected ${label} to be neutral, got buttons=0x${this.currentState.buttons.toString(16)} lx=${this.currentState.leftStickX} ly=${this.currentState.leftStickY} l2=${this.currentState.l2Trigger} r2=${this.currentState.r2Trigger}`,
      );
    }
  }

  /** Assertion helper verifying sequence number never regressed on STATE events. */
  public assertMonotonicSequences(): void {
    let last = -1;
    for (const ev of this.events) {
      if (ev.kind !== 'STATE') continue;
      if (ev.state.sequenceNumber <= last) {
        throw new Error(
          `Non-monotonic sequence detected at event #${ev.index}: ${ev.state.sequenceNumber} <= ${last}`,
        );
      }
      last = ev.state.sequenceNumber;
    }
  }

  public reset(): void {
    this.events = [];
    this.neutralPulseCount = 0;
    this.stateEventCount = 0;
    this.currentState = createNeutralPlayStationState('DRIVER_DISCONNECT');
  }

  private pushEvent(event: RecordedDriverEvent): void {
    if (this.events.length >= this.maxHistory) {
      this.events.shift();
    }
    this.events.push(event);
  }
}
