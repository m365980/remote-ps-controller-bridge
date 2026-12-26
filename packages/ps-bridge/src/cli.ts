#!/usr/bin/env node
import {
  BridgeControlServer,
  BridgeInjectionPipeline,
  DirectUdpTransport,
  GimxUdpDriver,
  loadBridgeConfig,
  MockConsoleLoopbackDriver,
  RelayPeerClient,
  RemotePlayLanDriver,
  VirtualGamepadDriver,
  type DriverTargetConfig,
  type IPlayStationOutputDriver,
  type PlayStationDriverId,
} from './index.js';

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
  const cfg = await loadBridgeConfig(process.argv.slice(2), process.env);
  const remotePlayHelper = new RemotePlayLanDriver();

  let activeDriver: IPlayStationOutputDriver = createDriver(cfg.driver);
  let activeSessionCode: string | null = cfg.sessionCode ?? null;
  let relayClient: RelayPeerClient | null = null;
  let directUdp: DirectUdpTransport | null = null;
  let shuttingDown = false;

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
    configFilePath: cfg.configFilePath ?? null,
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
    if (shuttingDown) return;
    shuttingDown = true;
    logJson('info', 'shutting_down', { signal });
    // Immediately emit neutral safe state before tearing down sockets.
    try {
      activeDriver.applyNeutralSafeState('SESSION_CLOSE');
    } catch {
      // Best-effort safety release during shutdown
    }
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
