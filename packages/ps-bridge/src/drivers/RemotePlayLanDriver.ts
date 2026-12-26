import crypto from 'node:crypto';
import dgram, { type Socket } from 'node:dgram';
import http from 'node:http';
import { performance } from 'node:perf_hooks';
import {
  createNeutralPlayStationState,
  type ConsoleConnectionStatus,
  type DriverTargetConfig,
  type IPlayStationOutputDriver,
  type NormalizedPlayStationState,
  type WatchdogResetReason,
} from './IPlayStationOutputDriver.js';
import {
  buildRegistInnerPayload,
  decryptRegistPayloadAes128Cbc,
  deriveRegistAesKeyMaterial,
  encryptRegistPayloadAes128Cbc,
  normalizePairingPin,
  parseRegistInnerResponse,
  type StoredConsoleCredentials,
} from './remotePlayCrypto.js';
import {
  buildTakionFeedbackEventPacket,
  buildTakionFeedbackStatePacket,
  parseTakionHeader,
  TAKION_PKT_AUDIO_STREAM,
  TAKION_PKT_RUMBLE_EVENT,
  TAKION_PKT_VIDEO_STREAM,
} from './takionFeedback.js';
import { runSenkushaProbe, type SenkushaProbeResult } from './senkushaProbe.js';
import {
  createSessionCtrlKeyShare,
  negotiateRpVersion,
  requestSessionCtrl,
  type SessionCtrlResponse,
} from './sessionCtrl.js';

export const DDP_PORT_PS4 = 987;
export const DDP_PORT_PS5 = 9302;
export const DDP_VERSION_PS4 = '00020020';
export const DDP_VERSION_PS5 = '00030010';
export const RP_SESSION_CTRL_PORT = 9295;
export const RP_TAKION_PORT = 9296;
export const RP_SENKUSHA_PORT = 9297;

export interface DiscoveredConsole {
  readonly host: string;
  readonly consoleType: 'PS4' | 'PS5';
  readonly hostId: string;
  readonly hostName: string;
  readonly hostType: string;
  readonly systemVersion: string;
  readonly statusCode: number;
  readonly statusText: string;
  readonly isStandby: boolean;
  readonly ddpVersion: string;
  readonly requestPort: number;
}

export interface RemotePlayDriverMetrics {
  readonly feedbackStatePacketsSent: number;
  readonly feedbackEventPacketsSent: number;
  readonly videoPacketsDiscarded: number;
  readonly audioPacketsDiscarded: number;
  readonly otherIncomingPacketsDiscarded: number;
  readonly rumbleEventsReceived: number;
}

/** Builds a Sony DDP `SRCH * HTTP/1.1` discovery datagram. */
export function buildDdpSearchPacket(consoleType: 'PS4' | 'PS5'): Buffer {
  const version = consoleType === 'PS5' ? DDP_VERSION_PS5 : DDP_VERSION_PS4;
  return Buffer.from(
    `SRCH * HTTP/1.1\r\ndevice-discovery-protocol-version:${version}\r\n\r\n`,
    'utf8',
  );
}

/** Builds a Sony DDP `WAKEUP * HTTP/1.1` packet for waking a console from Rest Mode. */
export function buildDdpWakeupPacket(params: {
  consoleType: 'PS4' | 'PS5';
  registKey: string;
}): Buffer {
  const version = params.consoleType === 'PS5' ? DDP_VERSION_PS5 : DDP_VERSION_PS4;
  const lines = [
    'WAKEUP * HTTP/1.1',
    'client-type:vr',
    'auth-type:R',
    'model:w',
    'app-type:r',
    `user-credential:${params.registKey}`,
    `device-discovery-protocol-version:${version}`,
    '',
    '',
  ];
  return Buffer.from(lines.join('\r\n'), 'utf8');
}

/** Parses a Sony DDP `SRCH` UDP response into structured console metadata. */
export function parseDdpSearchResponse(
  raw: Uint8Array,
  senderHost: string,
  fallbackType: 'PS4' | 'PS5',
): DiscoveredConsole | null {
  const text = Buffer.from(raw.buffer, raw.byteOffset, raw.byteLength).toString('utf8');
  const lines = text.split(/\r?\n/);
  const statusLine = lines[0]?.trim() ?? '';
  const statusMatch = /^HTTP\/1\.1\s+(\d{3})\s*(.*)$/i.exec(statusLine);
  if (!statusMatch) return null;

  const statusCode = Number.parseInt(statusMatch[1]!, 10);
  const statusText = statusMatch[2]?.trim() ?? '';

  const headers = new Map<string, string>();
  for (let i = 1; i < lines.length; i += 1) {
    const line = lines[i]!;
    const sep = line.indexOf(':');
    if (sep <= 0) continue;
    headers.set(line.slice(0, sep).trim().toLowerCase(), line.slice(sep + 1).trim());
  }

  const hostType = headers.get('host-type') ?? fallbackType;
  const consoleType: 'PS4' | 'PS5' = /ps5/i.test(hostType)
    ? 'PS5'
    : /ps4/i.test(hostType)
      ? 'PS4'
      : fallbackType;

  return {
    host: senderHost,
    consoleType,
    hostId: headers.get('host-id') ?? '',
    hostName: headers.get('host-name') ?? `PlayStation (${senderHost})`,
    hostType,
    systemVersion: headers.get('system-version') ?? 'unknown',
    statusCode,
    statusText,
    isStandby: statusCode === 620 || /standby/i.test(statusText),
    ddpVersion:
      headers.get('device-discovery-protocol-version') ??
      (consoleType === 'PS5' ? DDP_VERSION_PS5 : DDP_VERSION_PS4),
    requestPort: Number.parseInt(headers.get('host-request-port') ?? '997', 10) || 997,
  };
}

export class RemotePlayLanDriver implements IPlayStationOutputDriver {
  public readonly driverId = 'remote-play-lan' as const;

  private takionSocket: Socket | null = null;
  private host = '127.0.0.1';
  private takionPort = RP_TAKION_PORT;
  private senkushaPort = RP_SENKUSHA_PORT;
  private sessionCtrlPort = RP_SESSION_CTRL_PORT;
  private consoleType: 'PS4' | 'PS5' = 'PS5';
  private takionVersion: 9 | 10 | 12 = 12;
  private sessionKey: Buffer | undefined;
  private connected = false;
  private connectedAtMs: number | undefined;
  private seqNum = 1;
  private keyPos = 1;
  private prevState: NormalizedPlayStationState | null = null;
  private onRumble: ((lowFreq: number, highFreq: number) => void) | undefined;

  private feedbackStatePacketsSent = 0;
  private feedbackEventPacketsSent = 0;
  private videoPacketsDiscarded = 0;
  private audioPacketsDiscarded = 0;
  private otherIncomingPacketsDiscarded = 0;
  private rumbleEventsReceived = 0;
  private lastSenkushaProbe: SenkushaProbeResult | null = null;
  private negotiatedRpVersion: string | null = null;

  /**
   * Sends UDP `SRCH * HTTP/1.1` probes on ports 987 (PS4) and 9302 (PS5) and returns
   * all unique responding consoles discovered before `timeoutMs`.
   */
  public async discoverConsoles(options?: {
    targetHost?: string;
    timeoutMs?: number;
    ps4Port?: number;
    ps5Port?: number;
  }): Promise<DiscoveredConsole[]> {
    const targetHost = options?.targetHost ?? '255.255.255.255';
    const timeoutMs = options?.timeoutMs ?? 1200;
    const ps4Port = options?.ps4Port ?? DDP_PORT_PS4;
    const ps5Port = options?.ps5Port ?? DDP_PORT_PS5;

    const results = new Map<string, DiscoveredConsole>();
    const socket = dgram.createSocket('udp4');

    await new Promise<void>((resolve, reject) => {
      socket.once('error', reject);
      socket.bind(0, () => {
        socket.removeListener('error', reject);
        if (targetHost === '255.255.255.255') {
          socket.setBroadcast(true);
        }
        resolve();
      });
    });

    await new Promise<void>((resolve) => {
      socket.on('message', (msg, rinfo) => {
        const fallbackType: 'PS4' | 'PS5' = rinfo.port === ps5Port ? 'PS5' : 'PS4';
        const parsed = parseDdpSearchResponse(msg, rinfo.address, fallbackType);
        if (!parsed) return;
        const key = `${parsed.consoleType}:${parsed.hostId || parsed.host}`;
        results.set(key, parsed);
      });

      socket.send(buildDdpSearchPacket('PS4'), ps4Port, targetHost);
      socket.send(buildDdpSearchPacket('PS5'), ps5Port, targetHost);

      setTimeout(() => {
        socket.close(() => resolve());
      }, timeoutMs);
    });

    return [...results.values()];
  }

  /** Sends a UDP `WAKEUP * HTTP/1.1` packet with the paired console `regist-key`. */
  public async sendWakeup(params: {
    host: string;
    consoleType: 'PS4' | 'PS5';
    registKey: string;
    port?: number;
  }): Promise<void> {
    if (!params.registKey) {
      throw new Error('Cannot send WAKEUP without registKey');
    }
    const port = params.port ?? (params.consoleType === 'PS5' ? DDP_PORT_PS5 : DDP_PORT_PS4);
    const packet = buildDdpWakeupPacket({
      consoleType: params.consoleType,
      registKey: params.registKey,
    });

    const socket = dgram.createSocket('udp4');
    await new Promise<void>((resolve, reject) => {
      socket.once('error', reject);
      socket.send(packet, port, params.host, (err) => {
        socket.close(() => {
          if (err) reject(err);
          else resolve();
        });
      });
    });
  }

  /**
   * Performs one-time `RP-Regist` pairing (`POST /sce/rp/regist` on TCP 9295) using
   * the 8-digit console pairing PIN and 64-bit base64 PSN Account ID with AES-128-CBC.
   *
   * Note: Retail PlayStation consoles expect firmware-specific Sony `RP-Version` and
   * `regist_aes_key` constants (configurable via `domainSalt`). This method never fakes
   * PSN authentication — it performs a real HTTP + AES-128-CBC exchange and surfaces
   * HTTP/protocol errors cleanly.
   */
  public async registerConsole(params: {
    host: string;
    consoleType: 'PS4' | 'PS5';
    pin: string;
    psnAccountIdBase64: string;
    clientName?: string;
    port?: number;
    domainSalt?: Buffer;
    timeoutMs?: number;
  }): Promise<StoredConsoleCredentials> {
    const port = params.port ?? RP_SESSION_CTRL_PORT;
    const pin = normalizePairingPin(params.pin);
    const nonce = crypto.randomBytes(16);
    const keyMaterial = deriveRegistAesKeyMaterial({
      pin,
      psnAccountIdBase64: params.psnAccountIdBase64,
      nonce,
      domainSalt: params.domainSalt,
    });

    const innerPlain = buildRegistInnerPayload({
      psnAccountIdBase64: params.psnAccountIdBase64,
      clientName: params.clientName ?? 'PS-Controller-Bridge',
      consoleType: params.consoleType,
    });
    const encryptedBody = encryptRegistPayloadAes128Cbc(innerPlain, keyMaterial);
    const rpVersion = params.consoleType === 'PS5' ? '12.0' : '10.0';

    const responseBuffer = await new Promise<Buffer>((resolve, reject) => {
      const req = http.request(
        {
          hostname: params.host,
          port,
          path: '/sce/rp/regist',
          method: 'POST',
          timeout: params.timeoutMs ?? 5000,
          headers: {
            'Host': `${params.host}:${port}`,
            'User-Agent': 'remoteplay Windows',
            'RP-Version': rpVersion,
            'RP-Regist-Nonce': nonce.toString('base64'),
            'Content-Type': 'application/octet-stream',
            'Content-Length': encryptedBody.byteLength,
          },
        },
        (res) => {
          const chunks: Buffer[] = [];
          res.on('data', (chunk: Buffer) => chunks.push(chunk));
          res.on('end', () => {
            const body = Buffer.concat(chunks);
            if ((res.statusCode ?? 500) >= 400) {
              reject(
                new Error(
                  `RP-Regist rejected with HTTP ${res.statusCode ?? 0}. Ensure console Link Device screen is open, PIN is valid, and RP-Version/key schedule matches firmware.`,
                ),
              );
              return;
            }
            resolve(body);
          });
        },
      );

      req.on('timeout', () => {
        req.destroy(new Error(`RP-Regist request timed out after ${params.timeoutMs ?? 5000}ms`));
      });
      req.on('error', reject);
      req.write(encryptedBody);
      req.end();
    });

    const decrypted = decryptRegistPayloadAes128Cbc(responseBuffer, keyMaterial);
    const parsed = parseRegistInnerResponse(decrypted);

    return {
      consoleId: parsed.consoleId ?? `${params.consoleType}-${params.host}`,
      consoleName: parsed.consoleName ?? `${params.consoleType} (${params.host})`,
      consoleType: params.consoleType,
      host: params.host,
      registKey: parsed.registKey,
      rpKeyBase64: parsed.rpKeyBase64,
      psnAccountIdBase64: params.psnAccountIdBase64.trim(),
      registeredAtIso: new Date().toISOString(),
    };
  }

  public async connect(config: DriverTargetConfig): Promise<ConsoleConnectionStatus> {
    this.host = config.host ?? '127.0.0.1';
    this.consoleType = config.consoleType ?? 'PS5';
    this.takionPort = config.takionPort ?? config.port ?? RP_TAKION_PORT;
    this.senkushaPort = config.senkushaPort ?? RP_SENKUSHA_PORT;
    this.sessionCtrlPort = config.sessionCtrlPort ?? RP_SESSION_CTRL_PORT;
    const negotiated = negotiateRpVersion(this.consoleType);
    this.negotiatedRpVersion = negotiated.rpVersion;
    this.takionVersion = config.takionVersion ?? negotiated.takionVersion;
    this.onRumble = config.enableRumbleCallback;
    this.sessionKey = config.rpKeyBase64
      ? Buffer.from(config.rpKeyBase64, 'base64')
      : undefined;

    if (this.takionSocket) {
      await this.disconnect();
    }

    const socket = dgram.createSocket('udp4');
    this.takionSocket = socket;

    // Incoming UDP handler: immediately discard A/V packets with zero video decode overhead.
    socket.on('message', (msg: Buffer) => {
      const hdr = parseTakionHeader(msg);
      if (!hdr) {
        this.otherIncomingPacketsDiscarded += 1;
        return;
      }
      if (hdr.packetType === TAKION_PKT_VIDEO_STREAM) {
        this.videoPacketsDiscarded += 1;
        return;
      }
      if (hdr.packetType === TAKION_PKT_AUDIO_STREAM) {
        this.audioPacketsDiscarded += 1;
        return;
      }
      if (hdr.packetType === TAKION_PKT_RUMBLE_EVENT && msg.byteLength >= 14) {
        this.rumbleEventsReceived += 1;
        this.onRumble?.(msg[12]!, msg[13]!);
        return;
      }
      this.otherIncomingPacketsDiscarded += 1;
    });

    await new Promise<void>((resolve, reject) => {
      socket.once('error', reject);
      socket.bind(0, () => {
        socket.removeListener('error', reject);
        resolve();
      });
    });

    this.seqNum = 1;
    this.keyPos = 1;
    this.prevState = null;
    this.connected = true;
    this.connectedAtMs = performance.now();

    return this.getStatus();
  }

  public applyControllerState(state: NormalizedPlayStationState): void {
    if (!this.takionSocket || !this.connected) return;

    // 1. Emit discrete FEEDBACK_EVENT packet when buttons/triggers/touchpad changed.
    const eventPkt = buildTakionFeedbackEventPacket({
      prev: this.prevState,
      curr: state,
      seqNum: this.nextSeq(),
      keyPos: this.nextKeyPos(),
      consoleType: this.consoleType,
      sessionKey: this.sessionKey,
    });
    if (eventPkt) {
      this.takionSocket.send(eventPkt, this.takionPort, this.host);
      this.feedbackEventPacketsSent += 1;
    }

    // 2. Emit continuous FEEDBACK_STATE packet (sticks, L2/R2, 6-axis IMU, summary buttons).
    const statePkt = buildTakionFeedbackStatePacket({
      state,
      seqNum: this.nextSeq(),
      keyPos: this.nextKeyPos(),
      takionVersion: this.takionVersion,
      sessionKey: this.sessionKey,
    });
    this.takionSocket.send(statePkt, this.takionPort, this.host);
    this.feedbackStatePacketsSent += 1;

    this.prevState = state;
  }

  public applyNeutralSafeState(reason: WatchdogResetReason): void {
    const neutral = createNeutralPlayStationState(reason);
    this.applyControllerState(neutral);
  }

  public async disconnect(): Promise<void> {
    if (this.takionSocket && this.connected) {
      this.applyNeutralSafeState('DRIVER_DISCONNECT');
    }
    this.connected = false;
    const socket = this.takionSocket;
    this.takionSocket = null;
    if (socket) {
      await new Promise<void>((resolve) => socket.close(() => resolve()));
    }
  }

  /** Runs an optional Senkusha UDP 9297 RTT & MTU probe against the target console. */
  public async probeSenkusha(options?: {
    host?: string;
    port?: number;
    pingCount?: number;
    timeoutMs?: number;
  }): Promise<SenkushaProbeResult> {
    const result = await runSenkushaProbe({
      host: options?.host ?? this.host,
      port: options?.port ?? this.senkushaPort,
      pingCount: options?.pingCount,
      timeoutMs: options?.timeoutMs,
    });
    this.lastSenkushaProbe = result;
    return result;
  }

  /** Issues a `/sce/rp/session/ctrl` request over TCP 9295 with ECDH P-256 key share. */
  public async requestSessionControl(params: {
    host?: string;
    port?: number;
    registKey: string;
    rpKeyBase64: string;
    rpVersion?: string;
    timeoutMs?: number;
  }): Promise<SessionCtrlResponse> {
    const keyShare = createSessionCtrlKeyShare();
    return requestSessionCtrl({
      host: params.host ?? this.host,
      port: params.port ?? this.sessionCtrlPort,
      consoleType: this.consoleType,
      registKey: params.registKey,
      rpKeyBase64: params.rpKeyBase64,
      rpVersion: params.rpVersion ?? this.negotiatedRpVersion ?? undefined,
      keyShare,
      timeoutMs: params.timeoutMs,
    });
  }

  public getLastSenkushaProbe(): SenkushaProbeResult | null {
    return this.lastSenkushaProbe;
  }

  public getMetrics(): RemotePlayDriverMetrics {
    return {
      feedbackStatePacketsSent: this.feedbackStatePacketsSent,
      feedbackEventPacketsSent: this.feedbackEventPacketsSent,
      videoPacketsDiscarded: this.videoPacketsDiscarded,
      audioPacketsDiscarded: this.audioPacketsDiscarded,
      otherIncomingPacketsDiscarded: this.otherIncomingPacketsDiscarded,
      rumbleEventsReceived: this.rumbleEventsReceived,
    };
  }

  public getStatus(): ConsoleConnectionStatus {
    return {
      driverId: this.driverId,
      connected: this.connected,
      consoleType: this.consoleType,
      host: this.host,
      port: this.takionPort,
      detail: `Remote Play LAN (RP-v${this.negotiatedRpVersion ?? (this.consoleType === 'PS5' ? '12.0' : '10.0')}, Takion v${this.takionVersion}) -> ${this.host}:${this.takionPort} (ctrl:${this.sessionCtrlPort}, probe:${this.senkushaPort}${this.lastSenkushaProbe?.reachable && this.lastSenkushaProbe.rttMs !== null ? `, rtt:${this.lastSenkushaProbe.rttMs.toFixed(2)}ms, mtu:${this.lastSenkushaProbe.probedMtuBytes}` : ''}) | state:${this.feedbackStatePacketsSent} evt:${this.feedbackEventPacketsSent} avDropped:${this.videoPacketsDiscarded + this.audioPacketsDiscarded}`,
      compatibilityNote:
        'Supports native PS5 & PS4 games with zero extra hardware by dropping incoming A/V UDP packets. Retail console session_ctrl requires valid paired rpKey/registKey matching Sony RP-Version (v10 PS4 / v12 PS5).',
      connectedAtMs: this.connectedAtMs,
    };
  }

  private nextSeq(): number {
    const s = this.seqNum;
    this.seqNum = (this.seqNum + 1) & 0xffff;
    return s;
  }

  private nextKeyPos(): number {
    const k = this.keyPos;
    this.keyPos = (this.keyPos + 1) >>> 0;
    return k;
  }
}
