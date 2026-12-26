import fs from 'node:fs/promises';
import { WATCHDOG_TIMEOUT_MS } from '@ps-bridge/shared-protocol';
import type { PlayStationDriverId } from './drivers/IPlayStationOutputDriver.js';

export interface BridgeCliConfig {
  readonly driver: PlayStationDriverId;
  readonly backendWsUrl?: string;
  readonly sessionCode?: string;
  readonly sessionId?: string;
  readonly authToken?: string;
  readonly ticket?: string;
  readonly controlHost: string;
  readonly controlPort: number;
  readonly controlToken?: string;
  readonly targetHost?: string;
  readonly targetPort?: number;
  readonly consoleType: 'PS4' | 'PS5';
  readonly directUdpPort?: number;
  readonly watchdogTimeoutMs: number;
  readonly configFilePath?: string;
}

export interface BridgeConfigFile {
  driver?: PlayStationDriverId;
  backendWsUrl?: string;
  backend?: string;
  sessionCode?: string;
  sessionId?: string;
  authToken?: string;
  token?: string;
  ticket?: string;
  controlHost?: string;
  controlPort?: number;
  controlToken?: string;
  targetHost?: string;
  targetPort?: number;
  consoleType?: 'PS4' | 'PS5';
  directUdpPort?: number;
  watchdogTimeoutMs?: number;
}

const VALID_DRIVERS: ReadonlySet<string> = new Set([
  'remote-play-lan',
  'virtual-gamepad',
  'gimx-udp',
  'mock-loopback',
]);

function extractFlag(argv: readonly string[], name: string): string | undefined {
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
}

function parseOptionalInt(raw: string | number | undefined, label: string): number | undefined {
  if (raw === undefined || raw === '') return undefined;
  const value = typeof raw === 'number' ? raw : Number.parseInt(raw, 10);
  if (!Number.isFinite(value) || value < 0) {
    throw new Error(`Invalid numeric value for ${label}: ${String(raw)}`);
  }
  return Math.trunc(value);
}

/**
 * Loads bridge configuration with clear precedence:
 *   CLI flags  >  Environment variables  >  JSON config file (`--config`)  >  Defaults
 */
export async function loadBridgeConfig(
  argv: readonly string[],
  env: NodeJS.ProcessEnv = process.env,
): Promise<BridgeCliConfig> {
  const configFilePath = extractFlag(argv, 'config') ?? env.PS_BRIDGE_CONFIG;
  let fileCfg: BridgeConfigFile = {};

  if (configFilePath) {
    const raw = await fs.readFile(configFilePath, 'utf8');
    const parsed = JSON.parse(raw) as unknown;
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) {
      throw new Error(`Bridge config file must be a JSON object: ${configFilePath}`);
    }
    fileCfg = parsed as BridgeConfigFile;
  }

  return resolveBridgeConfig(argv, env, fileCfg, configFilePath);
}

/** Synchronous config resolution helper (exported for deterministic unit testing). */
export function resolveBridgeConfig(
  argv: readonly string[],
  env: NodeJS.ProcessEnv = {},
  fileCfg: BridgeConfigFile = {},
  configFilePath?: string,
): BridgeCliConfig {
  const driverRaw =
    extractFlag(argv, 'driver') ??
    env.PS_BRIDGE_DRIVER ??
    fileCfg.driver ??
    'mock-loopback';
  if (!VALID_DRIVERS.has(driverRaw)) {
    throw new Error(
      `Invalid driver "${driverRaw}". Expected one of: ${[...VALID_DRIVERS].join(', ')}`,
    );
  }

  const consoleRaw =
    extractFlag(argv, 'console-type') ??
    env.PS_BRIDGE_CONSOLE_TYPE ??
    fileCfg.consoleType ??
    'PS5';
  const consoleType: 'PS4' | 'PS5' = consoleRaw === 'PS4' ? 'PS4' : 'PS5';

  const controlPort =
    parseOptionalInt(
      extractFlag(argv, 'control-port') ??
        env.PS_BRIDGE_CONTROL_PORT ??
        fileCfg.controlPort,
      'controlPort',
    ) ?? 9455;

  const targetPort = parseOptionalInt(
    extractFlag(argv, 'target-port') ??
      env.PS_BRIDGE_TARGET_PORT ??
      fileCfg.targetPort,
    'targetPort',
  );

  const directUdpPort = parseOptionalInt(
    extractFlag(argv, 'udp-port') ??
      env.PS_BRIDGE_UDP_PORT ??
      fileCfg.directUdpPort,
    'directUdpPort',
  );

  const watchdogTimeoutMs =
    parseOptionalInt(
      extractFlag(argv, 'watchdog-ms') ??
        env.PS_BRIDGE_WATCHDOG_MS ??
        fileCfg.watchdogTimeoutMs,
      'watchdogTimeoutMs',
    ) ?? WATCHDOG_TIMEOUT_MS;

  return {
    driver: driverRaw as PlayStationDriverId,
    backendWsUrl:
      extractFlag(argv, 'backend') ??
      env.PS_BRIDGE_BACKEND ??
      env.PS_BRIDGE_BACKEND_WS ??
      fileCfg.backendWsUrl ??
      fileCfg.backend,
    sessionCode:
      extractFlag(argv, 'session-code') ??
      env.PS_BRIDGE_SESSION_CODE ??
      fileCfg.sessionCode,
    sessionId:
      extractFlag(argv, 'session-id') ??
      env.PS_BRIDGE_SESSION_ID ??
      fileCfg.sessionId,
    authToken:
      extractFlag(argv, 'token') ??
      env.PS_BRIDGE_TOKEN ??
      env.PS_BRIDGE_AUTH_TOKEN ??
      fileCfg.authToken ??
      fileCfg.token,
    ticket:
      extractFlag(argv, 'ticket') ??
      env.PS_BRIDGE_TICKET ??
      fileCfg.ticket,
    controlHost:
      extractFlag(argv, 'control-host') ??
      env.PS_BRIDGE_CONTROL_HOST ??
      fileCfg.controlHost ??
      '127.0.0.1',
    controlPort,
    controlToken:
      extractFlag(argv, 'control-token') ??
      env.PS_BRIDGE_CONTROL_TOKEN ??
      fileCfg.controlToken,
    targetHost:
      extractFlag(argv, 'target-host') ??
      env.PS_BRIDGE_TARGET_HOST ??
      fileCfg.targetHost,
    targetPort,
    consoleType,
    directUdpPort,
    watchdogTimeoutMs,
    configFilePath,
  };
}
