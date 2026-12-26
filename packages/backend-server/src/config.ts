import { randomBytes } from 'node:crypto';
import { join } from 'node:path';

export interface IceServerConfig {
  urls: string | string[];
  username?: string;
  credential?: string;
}

export type DatabaseDriverKind = 'sqlite' | 'postgres';
export type LogLevel = 'debug' | 'info' | 'warn' | 'error' | 'silent';

export interface BackendServerConfig {
  host: string;
  port: number;
  dbDriver: DatabaseDriverKind;
  sqlitePath: string;
  postgresUrl?: string;
  logLevel: LogLevel;
  jwtSecret: string;
  jwtSecretIsEphemeral: boolean;
  jwtIssuer: string;
  accessTokenTtlSeconds: number;
  refreshTokenTtlSeconds: number;
  sessionTtlSeconds: number;
  inviteTtlSeconds: number;
  corsOrigin: string;
  iceServers: IceServerConfig[];
  relayMaxPacketsPerSec: number;
  relayBurstPackets: number;
  joinMaxAttemptsPerMinute: number;
  authMaxAttemptsPerMinute: number;
  logger: (level: 'info' | 'warn' | 'error', message: string, meta?: Record<string, unknown>) => void;
}

const DEFAULT_STUN_SERVERS: IceServerConfig[] = [
  { urls: ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'] },
];

export function parseIceServersFromEnv(env: NodeJS.ProcessEnv): IceServerConfig[] {
  const customJson = env['ICE_SERVERS_JSON'];
  if (customJson && customJson.trim().length > 0) {
    const parsed = JSON.parse(customJson) as unknown;
    if (Array.isArray(parsed)) {
      return parsed.filter(
        (entry): entry is IceServerConfig =>
          typeof entry === 'object' &&
          entry !== null &&
          ('urls' in entry) &&
          (typeof (entry as { urls: unknown }).urls === 'string' ||
            Array.isArray((entry as { urls: unknown }).urls)),
      );
    }
  }

  const servers: IceServerConfig[] = [];
  const stunUrls = env['STUN_URLS']
    ?.split(',')
    .map((u) => u.trim())
    .filter((u) => u.length > 0);
  if (stunUrls && stunUrls.length > 0) {
    servers.push({ urls: stunUrls });
  } else {
    servers.push(...DEFAULT_STUN_SERVERS);
  }

  const turnUrls = env['TURN_URLS']
    ?.split(',')
    .map((u) => u.trim())
    .filter((u) => u.length > 0);
  if (turnUrls && turnUrls.length > 0) {
    const turn: IceServerConfig = { urls: turnUrls };
    if (env['TURN_USERNAME']) turn.username = env['TURN_USERNAME'];
    if (env['TURN_CREDENTIAL']) turn.credential = env['TURN_CREDENTIAL'];
    servers.push(turn);
  }

  return servers;
}

export function resolveConfig(
  overrides: Partial<BackendServerConfig> = {},
  env: NodeJS.ProcessEnv = process.env,
): BackendServerConfig {
  const envSecret = env['JWT_SECRET']?.trim();
  const providedSecret = overrides.jwtSecret?.trim();
  const jwtSecret = providedSecret || envSecret || randomBytes(32).toString('base64url');
  const jwtSecretIsEphemeral = !providedSecret && !envSecret;

  const portEnv = env['PORT'] ? Number.parseInt(env['PORT'], 10) : undefined;
  const dbDriverEnv = env['DB_DRIVER'] === 'postgres' ? 'postgres' : 'sqlite';
  const rawLogLevel = env['LOG_LEVEL']?.toLowerCase();
  const logLevel: LogLevel =
    overrides.logLevel ??
    (rawLogLevel === 'debug' || rawLogLevel === 'info' || rawLogLevel === 'warn' || rawLogLevel === 'error' || rawLogLevel === 'silent'
      ? rawLogLevel
      : 'info');

  const LEVEL_PRIORITY: Record<LogLevel, number> = {
    debug: 10,
    info: 20,
    warn: 30,
    error: 40,
    silent: 99,
  };

  const defaultLogger: BackendServerConfig['logger'] = (level, message, meta) => {
    if (LEVEL_PRIORITY[level] < LEVEL_PRIORITY[logLevel]) return;
    const line = JSON.stringify({
      ts: new Date().toISOString(),
      level,
      service: 'backend-server',
      message,
      ...(meta ? { meta } : {}),
    });
    if (level === 'error') {
      console.error(line);
    } else if (level === 'warn') {
      console.warn(line);
    } else {
      console.log(line);
    }
  };

  return {
    host: overrides.host ?? env['HOST'] ?? '0.0.0.0',
    port: overrides.port ?? (Number.isFinite(portEnv) ? portEnv! : 3000),
    dbDriver: overrides.dbDriver ?? dbDriverEnv,
    sqlitePath: overrides.sqlitePath ?? env['SQLITE_PATH'] ?? join(process.cwd(), 'data', 'ps-bridge.sqlite'),
    postgresUrl: overrides.postgresUrl ?? env['DATABASE_URL'],
    logLevel,
    jwtSecret,
    jwtSecretIsEphemeral,
    jwtIssuer: overrides.jwtIssuer ?? env['JWT_ISSUER'] ?? 'ps-bridge-backend',
    accessTokenTtlSeconds: overrides.accessTokenTtlSeconds ?? 15 * 60,
    refreshTokenTtlSeconds: overrides.refreshTokenTtlSeconds ?? 7 * 24 * 60 * 60,
    sessionTtlSeconds: overrides.sessionTtlSeconds ?? 6 * 60 * 60,
    inviteTtlSeconds: overrides.inviteTtlSeconds ?? 30 * 60,
    corsOrigin: overrides.corsOrigin ?? env['CORS_ORIGIN'] ?? '*',
    iceServers: overrides.iceServers ?? parseIceServersFromEnv(env),
    relayMaxPacketsPerSec: overrides.relayMaxPacketsPerSec ?? 300,
    relayBurstPackets: overrides.relayBurstPackets ?? 32,
    joinMaxAttemptsPerMinute: overrides.joinMaxAttemptsPerMinute ?? 10,
    authMaxAttemptsPerMinute: overrides.authMaxAttemptsPerMinute ?? 30,
    logger: overrides.logger ?? defaultLogger,
  };
}
