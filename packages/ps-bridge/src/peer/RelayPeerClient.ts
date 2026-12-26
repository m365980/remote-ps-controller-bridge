import WebSocket from 'ws';
import type { BridgeInjectionPipeline } from '../pipeline/BridgeInjectionPipeline.js';

export const RECONNECT_BACKOFF_SCHEDULE_MS = [100, 250, 500, 1000, 2000, 5000] as const;

export type RelayPeerState = 'DISCONNECTED' | 'CONNECTING' | 'CONNECTED' | 'RECONNECTING' | 'STOPPED';

export interface WebRtcSignalingMessage {
  readonly type: string;
  readonly sessionId?: string;
  readonly sdp?: unknown;
  readonly candidate?: unknown;
  readonly fromUserId?: string;
  readonly [key: string]: unknown;
}

export interface RelayPeerClientOptions {
  readonly wsUrl: string;
  readonly sessionCode: string;
  readonly sessionId?: string;
  readonly token?: string;
  readonly ticket?: string;
  readonly pipeline: BridgeInjectionPipeline;
  readonly autoReconnect?: boolean;
  readonly onStateChange?: (state: RelayPeerState) => void;
  readonly onSignalingMessage?: (msg: WebRtcSignalingMessage) => void;
  readonly onError?: (err: Error) => void;
}

/**
 * Connects User A's PlayStation Input Bridge daemon to the backend `/ws` endpoint,
 * joins the session room, routes WebRTC signaling messages, relays opaque binary
 * 80B E2EE frames directly into `BridgeInjectionPipeline` (`perMessageDeflate: false`),
 * and automatically reconnects with exponential backoff (`100ms..5000ms`).
 */
export class RelayPeerClient {
  private readonly wsUrl: string;
  private readonly sessionCode: string;
  private sessionId: string | undefined;
  private readonly token: string | undefined;
  private readonly ticket: string | undefined;
  private readonly pipeline: BridgeInjectionPipeline;
  private readonly autoReconnect: boolean;
  private readonly onStateChange?: (state: RelayPeerState) => void;
  private readonly onSignalingMessage?: (msg: WebRtcSignalingMessage) => void;
  private readonly onError?: (err: Error) => void;

  private ws: WebSocket | null = null;
  private state: RelayPeerState = 'DISCONNECTED';
  private reconnectAttempt = 0;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private stopped = false;

  public constructor(options: RelayPeerClientOptions) {
    this.wsUrl = options.wsUrl;
    this.sessionCode = options.sessionCode;
    this.sessionId = options.sessionId;
    this.token = options.token;
    this.ticket = options.ticket;
    this.pipeline = options.pipeline;
    this.autoReconnect = options.autoReconnect ?? true;
    this.onStateChange = options.onStateChange;
    this.onSignalingMessage = options.onSignalingMessage;
    this.onError = options.onError;
  }

  public getState(): RelayPeerState {
    return this.state;
  }

  public start(): void {
    this.stopped = false;
    this.pipeline.setOutboundSender((datagram) => this.sendBinary(datagram));
    this.connect();
  }

  public stop(): void {
    this.stopped = true;
    if (this.reconnectTimer !== null) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    this.setState('STOPPED');
    const ws = this.ws;
    this.ws = null;
    if (ws) {
      ws.removeAllListeners();
      ws.close(1000, 'Bridge shutting down');
    }
  }

  public sendBinary(datagram: Uint8Array): boolean {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) {
      return false;
    }
    this.ws.send(datagram, { binary: true });
    return true;
  }

  public sendSignaling(payload: WebRtcSignalingMessage): boolean {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) {
      return false;
    }
    this.ws.send(JSON.stringify(payload));
    return true;
  }

  private connect(): void {
    if (this.stopped) return;
    this.setState(this.reconnectAttempt === 0 ? 'CONNECTING' : 'RECONNECTING');

    const headers: Record<string, string> = {};
    if (this.token) {
      headers.Authorization = `Bearer ${this.token}`;
    }

    const ws = new WebSocket(this.wsUrl, {
      perMessageDeflate: false,
      headers,
    });
    this.ws = ws;

    ws.on('open', () => {
      this.reconnectAttempt = 0;
      this.setState('CONNECTED');
      // Disable Nagle on underlying socket when accessible
      const rawSocket = (ws as unknown as { _socket?: { setNoDelay?: (v: boolean) => void } })._socket;
      rawSocket?.setNoDelay?.(true);

      // Join session room as host bridge
      const joinPayload: WebRtcSignalingMessage = {
        type: 'join_room',
        role: 'bridge',
        sessionCode: this.sessionCode,
        sessionId: this.sessionId,
        ...(this.ticket ? { ticket: this.ticket } : {}),
      };
      this.sendSignaling(joinPayload);
    });

    ws.on('message', (data, isBinary) => {
      if (isBinary) {
        const bytes = toUint8Array(data);
        this.pipeline.handleIncomingDatagram(bytes);
        return;
      }

      try {
        const text = typeof data === 'string' ? data : Buffer.from(data as Buffer).toString('utf8');
        const msg = JSON.parse(text) as WebRtcSignalingMessage;
        if (typeof msg.sessionId === 'string' && !this.sessionId) {
          this.sessionId = msg.sessionId;
          this.pipeline.setSessionId(msg.sessionId);
        }
        if (
          msg.type === 'peer_left' ||
          msg.type === 'peer_disconnected' ||
          msg.type === 'session_closed'
        ) {
          this.pipeline.notifyTransportDisconnected();
        }
        this.onSignalingMessage?.(msg);
      } catch (err) {
        this.onError?.(err instanceof Error ? err : new Error(String(err)));
      }
    });

    ws.on('close', () => {
      this.ws = null;
      this.pipeline.notifyTransportDisconnected();
      if (this.stopped) return;
      this.setState('DISCONNECTED');
      if (this.autoReconnect) {
        this.scheduleReconnect();
      }
    });

    ws.on('error', (err) => {
      this.onError?.(err instanceof Error ? err : new Error(String(err)));
    });
  }

  private scheduleReconnect(): void {
    const idx = Math.min(this.reconnectAttempt, RECONNECT_BACKOFF_SCHEDULE_MS.length - 1);
    const delayMs = RECONNECT_BACKOFF_SCHEDULE_MS[idx]!;
    this.reconnectAttempt += 1;
    this.setState('RECONNECTING');
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      this.connect();
    }, delayMs);
    this.reconnectTimer.unref?.();
  }

  private setState(state: RelayPeerState): void {
    if (this.state === state) return;
    this.state = state;
    this.onStateChange?.(state);
  }
}

function toUint8Array(data: WebSocket.RawData): Uint8Array {
  if (data instanceof Buffer) {
    return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
  }
  if (data instanceof ArrayBuffer) {
    return new Uint8Array(data);
  }
  if (Array.isArray(data)) {
    const joined = Buffer.concat(data);
    return new Uint8Array(joined.buffer, joined.byteOffset, joined.byteLength);
  }
  return new Uint8Array(data);
}
