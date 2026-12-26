import { WebSocketServer, WebSocket } from 'ws';
import type {
  ConsoleConnectionStatus,
  DriverTargetConfig,
  PlayStationDriverId,
} from '../drivers/IPlayStationOutputDriver.js';
import type { DiscoveredConsole } from '../drivers/RemotePlayLanDriver.js';
import type { StoredConsoleCredentials } from '../drivers/remotePlayCrypto.js';
import type { PipelineDiagnosticsSnapshot } from '../pipeline/BridgeInjectionPipeline.js';

export interface BridgeControlHandlers {
  getStatus(): {
    driver: ConsoleConnectionStatus;
    pipeline: PipelineDiagnosticsSnapshot;
    activeSessionCode?: string | null;
    relayState?: string | null;
  };
  discoverConsoles(options?: {
    targetHost?: string;
    timeoutMs?: number;
  }): Promise<DiscoveredConsole[]>;
  registerConsole(params: {
    host: string;
    consoleType: 'PS4' | 'PS5';
    pin: string;
    psnAccountIdBase64: string;
    clientName?: string;
  }): Promise<StoredConsoleCredentials>;
  selectDriver(
    driverId: PlayStationDriverId,
    config?: DriverTargetConfig,
  ): Promise<ConsoleConnectionStatus>;
  setPaused(paused: boolean): void;
  emergencyRelease(): void;
  setSession(params: { sessionId: string; sessionCode?: string }): void;
  sendWakeup?(params: {
    host: string;
    consoleType: 'PS4' | 'PS5';
    registKey: string;
  }): Promise<void>;
}

export interface BridgeControlServerOptions {
  readonly host?: string;
  readonly port?: number;
  readonly token?: string;
  readonly handlers: BridgeControlHandlers;
}

interface ControlRequest {
  id?: string | number;
  command: string;
  payload?: Record<string, unknown>;
}

/**
 * Local WebSocket control plane (`127.0.0.1:9455` default, token-optional on localhost)
 * exposing live status, console discovery, PIN registration, driver switching,
 * pause/emergency neutral release, 6-digit SAS code, and telemetry snapshots to
 * User A's Flutter mobile app.
 */
export class BridgeControlServer {
  private readonly host: string;
  private readonly port: number;
  private readonly token: string | undefined;
  private readonly handlers: BridgeControlHandlers;

  private wss: WebSocketServer | null = null;
  private boundPort = 0;

  public constructor(options: BridgeControlServerOptions) {
    this.host = options.host ?? '127.0.0.1';
    this.port = options.port ?? 9455;
    this.token = options.token;
    this.handlers = options.handlers;
  }

  public async start(): Promise<{ host: string; port: number }> {
    if (this.wss) {
      return { host: this.host, port: this.boundPort };
    }

    const wss = new WebSocketServer({
      host: this.host,
      port: this.port,
      perMessageDeflate: false,
    });
    this.wss = wss;

    await new Promise<void>((resolve, reject) => {
      wss.once('error', reject);
      wss.once('listening', () => {
        wss.removeListener('error', reject);
        const addr = wss.address();
        this.boundPort = typeof addr === 'string' || addr === null ? this.port : addr.port;
        resolve();
      });
    });

    wss.on('connection', (ws, req) => {
      // Optional bearer/query token auth
      if (this.token) {
        const authHeader = req.headers.authorization;
        const url = new URL(req.url ?? '/', `http://${this.host}:${this.boundPort}`);
        const queryToken = url.searchParams.get('token');
        const provided =
          authHeader?.startsWith('Bearer ')
            ? authHeader.slice(7).trim()
            : queryToken;
        if (provided !== this.token) {
          ws.close(4001, 'Unauthorized');
          return;
        }
      }

      // Immediately push initial status snapshot
      this.sendJson(ws, {
        event: 'status',
        data: this.handlers.getStatus(),
      });

      ws.on('message', async (raw, isBinary) => {
        if (isBinary) {
          this.sendJson(ws, { ok: false, error: 'Binary commands are not supported on control WS' });
          return;
        }
        await this.handleMessage(ws, raw.toString('utf8'));
      });
    });

    return { host: this.host, port: this.boundPort };
  }

  public broadcastEvent(event: string, data: unknown): void {
    if (!this.wss) return;
    const serialized = JSON.stringify({ event, data });
    for (const client of this.wss.clients) {
      if (client.readyState === WebSocket.OPEN) {
        client.send(serialized);
      }
    }
  }

  public getBoundPort(): number {
    return this.boundPort;
  }

  public async stop(): Promise<void> {
    const wss = this.wss;
    this.wss = null;
    if (wss) {
      for (const client of wss.clients) {
        client.close(1001, 'Control server shutting down');
      }
      await new Promise<void>((resolve) => wss.close(() => resolve()));
    }
  }

  private async handleMessage(ws: WebSocket, rawText: string): Promise<void> {
    let req: ControlRequest;
    try {
      req = JSON.parse(rawText) as ControlRequest;
    } catch {
      this.sendJson(ws, { ok: false, error: 'Invalid JSON request' });
      return;
    }

    const id = req.id;
    const p = req.payload ?? {};

    try {
      switch (req.command) {
        case 'get_status':
        case 'get_telemetry': {
          this.sendJson(ws, { id, ok: true, data: this.handlers.getStatus() });
          break;
        }

        case 'discover_consoles': {
          const consoles = await this.handlers.discoverConsoles({
            targetHost: typeof p.targetHost === 'string' ? p.targetHost : undefined,
            timeoutMs: typeof p.timeoutMs === 'number' ? p.timeoutMs : undefined,
          });
          this.sendJson(ws, { id, ok: true, data: { consoles } });
          break;
        }

        case 'register_console': {
          const creds = await this.handlers.registerConsole({
            host: String(p.host ?? ''),
            consoleType: p.consoleType === 'PS4' ? 'PS4' : 'PS5',
            pin: String(p.pin ?? ''),
            psnAccountIdBase64: String(p.psnAccountIdBase64 ?? ''),
            clientName: typeof p.clientName === 'string' ? p.clientName : undefined,
          });
          this.sendJson(ws, { id, ok: true, data: { credentials: creds } });
          break;
        }

        case 'select_driver': {
          const driverId = p.driverId as PlayStationDriverId;
          const validDrivers = new Set<PlayStationDriverId>([
            'remote-play-lan',
            'virtual-gamepad',
            'gimx-udp',
            'mock-loopback',
          ]);
          if (!validDrivers.has(driverId)) {
            throw new Error(`Unsupported driverId: ${String(driverId)}`);
          }
          const status = await this.handlers.selectDriver(
            driverId,
            (p.config as DriverTargetConfig | undefined) ?? undefined,
          );
          this.sendJson(ws, { id, ok: true, data: { driver: status } });
          this.broadcastEvent('driver_changed', status);
          break;
        }

        case 'pause': {
          this.handlers.setPaused(true);
          this.sendJson(ws, { id, ok: true, data: { paused: true } });
          this.broadcastEvent('status', this.handlers.getStatus());
          break;
        }

        case 'resume': {
          this.handlers.setPaused(false);
          this.sendJson(ws, { id, ok: true, data: { paused: false } });
          this.broadcastEvent('status', this.handlers.getStatus());
          break;
        }

        case 'emergency_release': {
          this.handlers.emergencyRelease();
          this.sendJson(ws, { id, ok: true, data: { neutralized: true } });
          this.broadcastEvent('watchdog_trip', { reason: 'EMERGENCY_RELEASE' });
          break;
        }

        case 'set_session': {
          const sessionId = String(p.sessionId ?? '').trim();
          if (!sessionId) throw new Error('sessionId is required');
          this.handlers.setSession({
            sessionId,
            sessionCode: typeof p.sessionCode === 'string' ? p.sessionCode : undefined,
          });
          this.sendJson(ws, { id, ok: true, data: this.handlers.getStatus() });
          break;
        }

        case 'wakeup': {
          if (!this.handlers.sendWakeup) {
            throw new Error('Wakeup is not supported by active configuration');
          }
          await this.handlers.sendWakeup({
            host: String(p.host ?? ''),
            consoleType: p.consoleType === 'PS4' ? 'PS4' : 'PS5',
            registKey: String(p.registKey ?? ''),
          });
          this.sendJson(ws, { id, ok: true, data: { woken: true } });
          break;
        }

        default: {
          this.sendJson(ws, { id, ok: false, error: `Unknown command: ${req.command}` });
          break;
        }
      }
    } catch (err) {
      this.sendJson(ws, {
        id,
        ok: false,
        error: err instanceof Error ? err.message : String(err),
      });
    }
  }

  private sendJson(ws: WebSocket, payload: unknown): void {
    if (ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify(payload));
    }
  }
}
