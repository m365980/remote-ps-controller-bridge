#!/usr/bin/env node
import {
  BridgeControlServer,
  BridgeInjectionPipeline,
  DirectUdpTransport,
  GimxUdpDriver,
  MockConsoleLoopbackDriver,
  RelayPeerClient,
  RemotePlayLanDriver,
  VirtualGamepadDriver,
  type DriverTargetConfig,
  type IPlayStationOutputDriver,
  type PlayStationDriverId,
} from './index.js';

interface CliConfig {
  driver: PlayStationDriverId;
  backendWsUrl?: string;
  sessionCode?: string;
  sessionId?: string;
  authToken?: string;
  ticket?: string;
  controlHost: string;
  controlPort: number;
  controlToken?: string;
  targetHost?: string;
  targetPort?: number;
  consoleType: 'PS4' | 'PS5';
  directUdpPort?: number;
  watchdogTimeoutMs: number;
}

function parseArgs(argv: string[]): CliConfig {
  const getFlag = (name: string): string | undefined => {
    const prefix = `--${name}=`;
    for (let i = 0; i < argv.length; i += 1) {
      const arg = argv[i]!;
      if (arg === `--${name}` && argv[i + 1] !== undefined) {
        return argv[i + 1];
      }
      if (arg.startsWith(prefix)) {
        return arg.slice(prefix.length);
      }
    }
    return undefined;
  };

  const driver = (getFlag('driver') ?? process.env.PS_BRIDGE_DRIVER ?? 'mock-loopback') as PlayStationDriverId;
  const controlPortRaw = getFlag('control-port') ?? process.env.PS_BRIDGE_CONTROL_PORT ?? '9455';
  const targetPortRaw = getFlag('target-port') ?? process.env.PS_BRIDGE_TARGET_PORT;
  const directUdpRaw = getFlag('udp-port') ?? process.env.PS_BRIDGE_UDP_PORT;
  const watchdogRaw = getFlag('watchdog-ms') ?? process.env.PS_BRIDGE_WATCHDOG_MS ?? '120';

  return {
    driver,
    backendWsUrl: getFlag('backend') ?? process.env.PS_BRIDGE_BACKEND_WS,
    sessionCode: getFlag('session-code') ?? process.env.PS_BRIDGE_SESSION_CODE,
    sessionId: getFlag('session-id') ?? process.env.PS_BRIDGE_SESSION_ID,
    authToken: getFlag('token') ?? process.env.PS_BRIDGE_AUTH_TOKEN,
    ticket: getFlag('ticket') ?? process.env.PS_BRIDGE_TICKET,
    controlHost: getFlag('control-host') ?? process.env.PS_BRIDGE_CONTROL_HOST ?? '127.0.0.1',
    controlPort: Number.parseInt(controlPortRaw, 10),
    controlToken: getFlag('control-token') ?? process.env.PS_BRIDGE_CONTROL_TOKEN,
    targetHost: getFlag('target-host') ?? process.env.PS_BRIDGE_TARGET_HOST,
    targetPort: targetPortRaw ? Number.parseInt(targetPortRaw, 10) : undefined,
    consoleType: (getFlag('console-type') ?? process.env.PS_BRIDGE_CONSOLE_TYPE) === 'PS4' ? 'PS4' : 'PS5',
    directUdpPort: directUdpRaw ? Number.parseInt(directUdpRaw, 10) : undefined,
    watchdogTimeoutMs: Number.parseInt(watchdogRaw, 10),
  };
}

function createDriver(driverId: PlayStationDriverId): IPlayStationOutputDriver {
  switch (driverId) {
    case 'remote-play-lan':
      return new RemotePlayLanDriver();
    case 'gimx-udp':
      return new GimxUdpDriver();
    case 'virtual-gamepad':
      return new VirtualGamepadDriver();
    case 'mock-loopback':
      return new MockConsoleLoopbackDriver();
    default:
      throw new Error(`Unsupported driver: ${String(driverId)}`);
  }
}

function logJson(level: 'info' | 'warn' | 'error', event: string, data?: Record<string, unknown>): void {
  process.stdout.write(
    `${JSON.stringify({ ts: new Date().toISOString(), level, event, ...data })}\n`,
  );
}

async function main(): Promise<void> {
  const cfg = parseArgs(process.argv.slice(2));
  const remotePlayHelper = new RemotePlayLanDriver();

  let activeDriver: IPlayStationOutputDriver = createDriver(cfg.driver);
  let activeSessionCode: string | null = cfg.sessionCode ?? null;
  let relayClient: RelayPeerClient | null = null;
  let directUdp: DirectUdpTransport | null = null;

  await activeDriver.connect({
    host: cfg.targetHost,
    port: cfg.targetPort,
    consoleType: cfg.consoleType,
  });

  const pipeline = new BridgeInjectionPipeline({
    driver: activeDriver,
    sessionId: cfg.sessionId ?? cfg.sessionCode,
    watchdogTimeoutMs: cfg.watchdogTimeoutMs,
    onSasCode: (sasCode, handshake) => {
      logJson('info', 'e2ee_handshake_complete', {
        sasCode,
        cipherSuite: handshake.cipherSuite,
        keyEpoch: handshake.keyEpoch,
      });
      controlServer.broadcastEvent('sas_code', {
        sasCode,
        cipherSuite: handshake.cipherSuite,
        keyEpoch: handshake.keyEpoch,
      });
    },
    onWatchdogTrip: (reason, tripCount) => {
      logJson('warn', 'watchdog_neutral_tripped', { reason, tripCount });
      controlServer.broadcastEvent('watchdog_trip', { reason, tripCount });
    },
    onSessionClose: (reasonCode) => {
      logJson('info', 'session_closed', { reasonCode });
      controlServer.broadcastEvent('session_closed', { reasonCode });
    },
    onRejection: (code, detail) => {
      logJson('warn', 'packet_rejected', { code, detail });
    },
  });

  const controlServer = new BridgeControlServer({
    host: cfg.controlHost,
    port: cfg.controlPort,
    token: cfg.controlToken,
    handlers: {
      getStatus: () => ({
        driver: activeDriver.getStatus(),
        pipeline: pipeline.getDiagnostics(),
        activeSessionCode,
        relayState: relayClient?.getState() ?? null,
      }),
      discoverConsoles: (opts) => remotePlayHelper.discoverConsoles(opts),
      registerConsole: (params) => remotePlayHelper.registerConsole(params),
      sendWakeup: (params) => remotePlayHelper.sendWakeup(params),
      selectDriver: async (driverId: PlayStationDriverId, targetConfig?: DriverTargetConfig) => {
        const previous = activeDriver;
        const next = createDriver(driverId);
        await next.connect(targetConfig ?? { consoleType: cfg.consoleType });
        activeDriver = next;
        pipeline.setDriver(next);
        await previous.disconnect();
        logJson('info', 'driver_switched', { driverId });
        return next.getStatus();
      },
      setPaused: (paused) => {
        pipeline.setPaused(paused);
        logJson('info', paused ? 'input_paused' : 'input_resumed');
      },
      emergencyRelease: () => {
        pipeline.emergencyNeutralRelease();
        logJson('warn', 'emergency_neutral_release');
      },
      setSession: ({ sessionId, sessionCode }) => {
        activeSessionCode = sessionCode ?? activeSessionCode;
        pipeline.setSessionId(sessionId);
        logJson('info', 'session_bound', { sessionId, sessionCode: activeSessionCode });
      },
    },
  });

  pipeline.start();
  const controlAddr = await controlServer.start();
  logJson('info', 'control_server_listening', {
    url: `ws://${controlAddr.host}:${controlAddr.port}`,
    driver: cfg.driver,
  });

  if (cfg.directUdpPort !== undefined) {
    directUdp = new DirectUdpTransport({
      port: cfg.directUdpPort,
      pipeline,
    });
    const udpAddr = await directUdp.start();
    logJson('info', 'direct_udp_listening', { host: udpAddr.host, port: udpAddr.port });
  }

  if (cfg.backendWsUrl && cfg.sessionCode) {
    relayClient = new RelayPeerClient({
      wsUrl: cfg.backendWsUrl,
      sessionCode: cfg.sessionCode,
      sessionId: cfg.sessionId,
      token: cfg.authToken,
      ticket: cfg.ticket,
      pipeline,
      onStateChange: (state) => {
        logJson('info', 'relay_state_changed', { state });
        controlServer.broadcastEvent('relay_state', { state });
      },
      onError: (err) => {
        logJson('error', 'relay_error', { message: err.message });
      },
    });
    relayClient.start();
  }

  const shutdown = async (signal: string): Promise<void> => {
    logJson('info', 'shutting_down', { signal });
    relayClient?.stop();
    await directUdp?.stop();
    pipeline.stop();
    await controlServer.stop();
    await activeDriver.disconnect();
    process.exit(0);
  };

  process.on('SIGINT', () => void shutdown('SIGINT'));
  process.on('SIGTERM', () => void shutdown('SIGTERM'));
}

main().catch((err) => {
  logJson('error', 'fatal_startup_error', {
    message: err instanceof Error ? err.message : String(err),
  });
  process.exit(1);
});
