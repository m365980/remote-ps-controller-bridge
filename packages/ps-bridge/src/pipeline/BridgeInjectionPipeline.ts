import { performance } from 'node:perf_hooks';
import {
  DEFAULT_RATE_LIMIT_BURST,
  DEFAULT_RATE_LIMIT_PPS,
  encodePingPongFrame,
  encodeRumbleFeedbackFrame,
  isCleartextHandshakeFrame,
  MsgType,
  ProtocolErrorCode,
  ProtocolValidationError,
  respondToKeyExchangeInit,
  SessionE2eeCipher,
  TelemetryTracker,
  TokenBucketRateLimiter,
  validateAndDecryptPacket,
  type CompletedHandshake,
  type PingPongFrame,
  type TelemetrySnapshot,
} from '@ps-bridge/shared-protocol';
import {
  frameToNormalizedState,
  type IPlayStationOutputDriver,
  type WatchdogResetReason,
} from '../drivers/IPlayStationOutputDriver.js';
import { WatchdogSupervisor, type WatchdogState } from './WatchdogSupervisor.js';

export interface PipelineRejectionStats {
  readonly rateLimited: number;
  readonly invalidSizeOrHeader: number;
  readonly replayExpired: number;
  readonly replayDuplicate: number;
  readonly aeadAuthFailed: number;
  readonly schemaBoundsFailed: number;
  readonly unencryptedAfterHandshake: number;
  readonly other: number;
}

export interface PipelineDiagnosticsSnapshot {
  readonly sessionId: string | null;
  readonly handshakeComplete: boolean;
  readonly sasCode: string | null;
  readonly cipherSuite: number | null;
  readonly keyEpoch: number | null;
  readonly paused: boolean;
  readonly watchdogState: WatchdogState;
  readonly watchdogTripCount: number;
  readonly lastTripReason: WatchdogResetReason | null;
  readonly msSinceLastValidInput: number | null;
  readonly lastAppliedSequence: number;
  readonly outOfOrderDropped: number;
  readonly telemetry: TelemetrySnapshot;
  readonly rejections: PipelineRejectionStats;
  readonly p99ProcessLatencyMs: number;
}

export interface BridgeInjectionPipelineOptions {
  readonly driver: IPlayStationOutputDriver;
  readonly sessionId?: string;
  readonly watchdogTimeoutMs?: number;
  readonly watchdogTickMs?: number;
  readonly rateLimitPps?: number;
  readonly rateLimitBurst?: number;
  readonly onOutboundBinary?: (datagram: Uint8Array) => void;
  readonly onSasCode?: (sasCode: string, handshake: CompletedHandshake) => void;
  readonly onWatchdogTrip?: (reason: WatchdogResetReason, tripCount: number) => void;
  readonly onSessionClose?: (reasonCode: number) => void;
  readonly onRejection?: (code: string, detail: string) => void;
}

export interface PacketProcessResult {
  readonly accepted: boolean;
  readonly action:
    | 'HANDSHAKE_ACK'
    | 'INPUT_APPLIED'
    | 'INPUT_OUT_OF_ORDER'
    | 'PONG_SENT'
    | 'PONG_RECORDED'
    | 'SESSION_CLOSED'
    | 'PAUSED_DROPPED'
    | 'REJECTED';
  readonly errorCode?: string;
  readonly outbound?: Uint8Array;
  readonly processLatencyMs: number;
}

/**
 * Core User A PlayStation Input Injection Pipeline executing the strict 5-gate
 * validation specification (docs/02-system-architecture-and-mvp.md §3.3):
 *
 *  Gate 1: Token-bucket rate limit (300 pkt/s, burst 32), envelope size & header
 *  Gate 2: 64-bit RFC 6479 pre-crypto sliding anti-replay bitmap
 *  Gate 3: AEAD decryption & 128-bit auth tag check (SessionE2eeCipher)
 *  Gate 4: Inner 52B schema, reserved bits, SOCD/stick/touchpad/battery validation
 *  Gate 5: Monotonic sequence guard (delayed out-of-order packets logged but not applied)
 *
 * Also handles cleartext X25519 KEY_EXCHANGE_INIT -> KEY_EXCHANGE_ACK responder
 * handshake + 6-digit SAS emission, PING -> immediate PONG echo, RUMBLE feedback
 * sealing, and SESSION_CLOSE / disconnect / manual pause neutralization.
 */
export class BridgeInjectionPipeline {
  private driver: IPlayStationOutputDriver;
  private readonly watchdog: WatchdogSupervisor;
  private readonly rateLimiter: TokenBucketRateLimiter;
  private readonly telemetry = new TelemetryTracker();

  private sessionId: string | null;
  private cipher: SessionE2eeCipher | null = null;
  private handshake: CompletedHandshake | null = null;
  private paused = false;
  private lastAppliedSeq = 0;
  private rumbleSeq = 1;
  private processLatencies: number[] = [];

  private onOutboundBinary?: (datagram: Uint8Array) => void;
  private onSasCode?: (sasCode: string, handshake: CompletedHandshake) => void;
  private onSessionClose?: (reasonCode: number) => void;
  private onRejection?: (code: string, detail: string) => void;

  private rejectionStats = {
    rateLimited: 0,
    invalidSizeOrHeader: 0,
    replayExpired: 0,
    replayDuplicate: 0,
    aeadAuthFailed: 0,
    schemaBoundsFailed: 0,
    unencryptedAfterHandshake: 0,
    other: 0,
  };

  public constructor(options: BridgeInjectionPipelineOptions) {
    this.driver = options.driver;
    this.sessionId = options.sessionId ?? null;
    this.onOutboundBinary = options.onOutboundBinary;
    this.onSasCode = options.onSasCode;
    this.onSessionClose = options.onSessionClose;
    this.onRejection = options.onRejection;

    this.rateLimiter = new TokenBucketRateLimiter({
      ratePerSecond: options.rateLimitPps ?? DEFAULT_RATE_LIMIT_PPS,
      burstCapacity: options.rateLimitBurst ?? DEFAULT_RATE_LIMIT_BURST,
    });

    this.watchdog = new WatchdogSupervisor(this.driver, {
      timeoutMs: options.watchdogTimeoutMs,
      tickIntervalMs: options.watchdogTickMs,
      onTrip: (reason, tripCount) => {
        this.telemetry.recordWatchdogTrip();
        options.onWatchdogTrip?.(reason, tripCount);
      },
    });
  }

  public start(): void {
    this.watchdog.start();
  }

  public stop(): void {
    this.watchdog.stop();
  }

  public setOutboundSender(sender: (datagram: Uint8Array) => void): void {
    this.onOutboundBinary = sender;
  }

  public setDriver(driver: IPlayStationOutputDriver): void {
    this.driver = driver;
    this.watchdog.setDriver(driver);
  }

  public setSessionId(sessionId: string): void {
    this.sessionId = sessionId;
    this.resetSessionCrypto();
  }

  public resetSessionCrypto(): void {
    this.cipher = null;
    this.handshake = null;
    this.lastAppliedSeq = 0;
    this.telemetry.reset();
  }

  public setPaused(paused: boolean): void {
    this.paused = paused;
    if (paused) {
      this.watchdog.trip('MANUAL_PAUSE');
    }
  }

  public isPaused(): boolean {
    return this.paused;
  }

  public emergencyNeutralRelease(): void {
    this.watchdog.trip('EMERGENCY_RELEASE');
  }

  public notifyTransportDisconnected(): void {
    this.watchdog.trip('TRANSPORT_DISCONNECT');
  }

  public getSasCode(): string | null {
    return this.handshake?.keys.sasCode ?? null;
  }

  public getCipher(): SessionE2eeCipher | null {
    return this.cipher;
  }

  public getWatchdog(): WatchdogSupervisor {
    return this.watchdog;
  }

  public sendRumbleFeedback(lowFreqMotor: number, highFreqMotor: number, durationMs = 150): boolean {
    if (!this.cipher || !this.onOutboundBinary) return false;
    const plain = encodeRumbleFeedbackFrame({
      sequenceNumber: this.rumbleSeq++,
      lowFreqMotor: Math.max(0, Math.min(255, Math.round(lowFreqMotor))),
      highFreqMotor: Math.max(0, Math.min(255, Math.round(highFreqMotor))),
      durationMs: Math.max(0, Math.min(65535, Math.round(durationMs))),
    });
    this.onOutboundBinary(this.cipher.seal(plain));
    return true;
  }

  /**
   * Processes a single raw binary datagram arriving from User B over WebRTC,
   * WebSocket Binary Relay, or Direct UDP. Never throws on malformed input.
   */
  public handleIncomingDatagram(datagram: Uint8Array, nowMs = performance.now()): PacketProcessResult {
    const startMs = nowMs;

    // 0. Check cleartext KEY_EXCHANGE_INIT (72B) handshake frame
    if (datagram.byteLength === 72 && isCleartextHandshakeFrame(datagram)) {
      return this.handleKeyExchangeInit(datagram, startMs);
    }

    // Reject unencrypted non-handshake packets or packets before E2EE is ready
    if (!this.cipher) {
      this.rejectionStats.unencryptedAfterHandshake += 1;
      this.telemetry.recordRejectedPacket();
      this.onRejection?.('ERR_NO_E2EE_SESSION', 'Received datagram before X25519 handshake completed');
      return {
        accepted: false,
        action: 'REJECTED',
        errorCode: 'ERR_NO_E2EE_SESSION',
        processLatencyMs: this.recordLatency(performance.now() - startMs),
      };
    }

    // Gates 1 -> 4 executed in strict order by shared-protocol
    let validated;
    try {
      validated = validateAndDecryptPacket({
        datagram,
        cipher: this.cipher,
        rateLimiter: this.rateLimiter,
        nowMs,
      });
    } catch (err) {
      const code =
        err instanceof ProtocolValidationError ? err.code : 'ERR_UNKNOWN_VALIDATION';
      const detail = err instanceof Error ? err.message : String(err);
      this.countRejection(code);
      this.telemetry.recordRejectedPacket();
      this.onRejection?.(code, detail);
      return {
        accepted: false,
        action: 'REJECTED',
        errorCode: code,
        processLatencyMs: this.recordLatency(performance.now() - startMs),
      };
    }

    const { decoded } = validated;

    switch (decoded.kind) {
      case 'input': {
        const frame = decoded.frame;
        // Record in telemetry & evaluate Gate 5 monotonic sequence guard
        const seqResult = this.telemetry.recordInputFrame(
          frame.sequenceNumber,
          datagram.byteLength,
          nowMs,
          frame.timestampUs,
        );

        if (!seqResult.shouldApply) {
          return {
            accepted: true,
            action: 'INPUT_OUT_OF_ORDER',
            processLatencyMs: this.recordLatency(performance.now() - startMs),
          };
        }

        if (this.paused) {
          return {
            accepted: true,
            action: 'PAUSED_DROPPED',
            processLatencyMs: this.recordLatency(performance.now() - startMs),
          };
        }

        // Fresh authenticated frame with sequenceNumber > lastAppliedSeq unlocks watchdog!
        this.lastAppliedSeq = frame.sequenceNumber >>> 0;
        this.watchdog.recordValidInput(nowMs);
        this.driver.applyControllerState(frameToNormalizedState(frame));

        return {
          accepted: true,
          action: 'INPUT_APPLIED',
          processLatencyMs: this.recordLatency(performance.now() - startMs),
        };
      }

      case 'ping_pong': {
        const frame = decoded.frame;
        if (frame.msgType === MsgType.PING) {
          const processDeltaUs = BigInt(Math.max(0, Math.round((performance.now() - startMs) * 1000)));
          const pongFrame: PingPongFrame = {
            msgType: MsgType.PONG,
            pingSeq: frame.pingSeq,
            originSendUs: frame.originSendUs,
            peerProcessDeltaUs: processDeltaUs,
          };
          const outbound = this.cipher.seal(encodePingPongFrame(pongFrame));
          this.onOutboundBinary?.(outbound);
          return {
            accepted: true,
            action: 'PONG_SENT',
            outbound,
            processLatencyMs: this.recordLatency(performance.now() - startMs),
          };
        }
        // Received PONG echoing our own PING
        const nowUs = BigInt(Math.round(performance.now() * 1000));
        this.telemetry.recordPong(frame.originSendUs, nowUs, frame.peerProcessDeltaUs);
        return {
          accepted: true,
          action: 'PONG_RECORDED',
          processLatencyMs: this.recordLatency(performance.now() - startMs),
        };
      }

      case 'close': {
        this.watchdog.trip('SESSION_CLOSE');
        this.onSessionClose?.(decoded.frame.reasonCode);
        return {
          accepted: true,
          action: 'SESSION_CLOSED',
          processLatencyMs: this.recordLatency(performance.now() - startMs),
        };
      }

      case 'rumble': {
        return {
          accepted: true,
          action: 'INPUT_OUT_OF_ORDER',
          processLatencyMs: this.recordLatency(performance.now() - startMs),
        };
      }
    }
  }

  public getDiagnostics(nowMs = performance.now()): PipelineDiagnosticsSnapshot {
    const telemetry = this.telemetry.getSnapshot(nowMs);
    return {
      sessionId: this.sessionId,
      handshakeComplete: this.cipher !== null,
      sasCode: this.getSasCode(),
      cipherSuite: this.handshake?.cipherSuite ?? null,
      keyEpoch: this.handshake?.keyEpoch ?? null,
      paused: this.paused,
      watchdogState: this.watchdog.getState(),
      watchdogTripCount: this.watchdog.getTripCount(),
      lastTripReason: this.watchdog.getLastTripReason(),
      msSinceLastValidInput: this.watchdog.getMsSinceLastValidInput(nowMs),
      lastAppliedSequence: this.lastAppliedSeq,
      outOfOrderDropped: telemetry.outOfOrderCount,
      telemetry,
      rejections: { ...this.rejectionStats },
      p99ProcessLatencyMs: this.computeP99LatencyMs(),
    };
  }

  private handleKeyExchangeInit(
    initFrameBytes: Uint8Array,
    startMs: number,
  ): PacketProcessResult {
    if (!this.sessionId) {
      this.rejectionStats.other += 1;
      this.telemetry.recordRejectedPacket();
      this.onRejection?.('ERR_NO_SESSION_ID', 'Cannot accept KEY_EXCHANGE_INIT without active sessionId');
      return {
        accepted: false,
        action: 'REJECTED',
        errorCode: 'ERR_NO_SESSION_ID',
        processLatencyMs: this.recordLatency(performance.now() - startMs),
      };
    }

    // Apply Gate 1 rate limiting to handshake attempts too
    if (!this.rateLimiter.consume(1, startMs)) {
      this.rejectionStats.rateLimited += 1;
      this.telemetry.recordRejectedPacket();
      return {
        accepted: false,
        action: 'REJECTED',
        errorCode: ProtocolErrorCode.ERR_RATE_LIMITED,
        processLatencyMs: this.recordLatency(performance.now() - startMs),
      };
    }

    try {
      const { ackFrameBytes, handshake } = respondToKeyExchangeInit({
        sessionId: this.sessionId,
        initFrameBytes,
      });

      this.handshake = handshake;
      this.lastAppliedSeq = 0;
      this.telemetry.reset();
      this.cipher = new SessionE2eeCipher({
        encryptKey: handshake.keys.keyAToB,
        decryptKey: handshake.keys.keyBToA,
        sendDirection: 'A->B',
        recvDirection: 'B->A',
        cipherSuite: handshake.cipherSuite,
        keyEpoch: handshake.keyEpoch,
      });

      this.onSasCode?.(handshake.keys.sasCode, handshake);
      this.onOutboundBinary?.(ackFrameBytes);

      return {
        accepted: true,
        action: 'HANDSHAKE_ACK',
        outbound: ackFrameBytes,
        processLatencyMs: this.recordLatency(performance.now() - startMs),
      };
    } catch (err) {
      const code =
        err instanceof ProtocolValidationError ? err.code : 'ERR_HANDSHAKE_FAILED';
      const detail = err instanceof Error ? err.message : String(err);
      this.countRejection(code);
      this.telemetry.recordRejectedPacket();
      this.onRejection?.(code, detail);
      return {
        accepted: false,
        action: 'REJECTED',
        errorCode: code,
        processLatencyMs: this.recordLatency(performance.now() - startMs),
      };
    }
  }

  private countRejection(code: string): void {
    switch (code) {
      case ProtocolErrorCode.ERR_RATE_LIMITED:
        this.rejectionStats.rateLimited += 1;
        break;
      case ProtocolErrorCode.ERR_INVALID_SIZE:
      case ProtocolErrorCode.ERR_INVALID_MAGIC:
      case ProtocolErrorCode.ERR_UNSUPPORTED_VERSION:
      case ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER:
      case ProtocolErrorCode.ERR_LENGTH_MISMATCH:
      case ProtocolErrorCode.ERR_KEY_EPOCH_MISMATCH:
        this.rejectionStats.invalidSizeOrHeader += 1;
        break;
      case ProtocolErrorCode.ERR_REPLAY_EXPIRED:
        this.rejectionStats.replayExpired += 1;
        break;
      case ProtocolErrorCode.ERR_REPLAY_DUPLICATE:
        this.rejectionStats.replayDuplicate += 1;
        break;
      case ProtocolErrorCode.ERR_AEAD_AUTH_FAILED:
      case ProtocolErrorCode.ERR_TRANSCRIPT_MAC_INVALID:
        this.rejectionStats.aeadAuthFailed += 1;
        break;
      case ProtocolErrorCode.ERR_AXIS_OUT_OF_RANGE:
      case ProtocolErrorCode.ERR_TRIGGER_OUT_OF_RANGE:
      case ProtocolErrorCode.ERR_RESERVED_BITS_SET:
      case ProtocolErrorCode.ERR_TOUCHPAD_OUT_OF_RANGE:
      case ProtocolErrorCode.ERR_INVALID_CONTROLLER_TYPE:
      case ProtocolErrorCode.ERR_INVALID_BATTERY_STATUS:
      case ProtocolErrorCode.ERR_INVALID_FIELD:
      case ProtocolErrorCode.ERR_UNKNOWN_MSG_TYPE:
        this.rejectionStats.schemaBoundsFailed += 1;
        break;
      default:
        this.rejectionStats.other += 1;
        break;
    }
  }

  private recordLatency(ms: number): number {
    if (this.processLatencies.length >= 2000) {
      this.processLatencies.shift();
    }
    this.processLatencies.push(ms);
    return ms;
  }

  private computeP99LatencyMs(): number {
    if (this.processLatencies.length === 0) return 0;
    const sorted = [...this.processLatencies].sort((a, b) => a - b);
    const idx = Math.min(sorted.length - 1, Math.floor(sorted.length * 0.99));
    return sorted[idx]!;
  }
}
