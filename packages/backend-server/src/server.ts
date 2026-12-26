import { createServer, type Server } from 'node:http';
import type { AddressInfo, Socket } from 'node:net';
import { AuthService } from './auth/AuthService.js';
import { JwtService } from './auth/JwtService.js';
import { PasswordHasher } from './auth/PasswordHasher.js';
import { WindowRateLimiter } from './auth/RateLimiter.js';
import { resolveConfig, type BackendServerConfig } from './config.js';
import { AppError, NotFoundError, NotImplementedError } from './errors.js';
import {
  HttpRouter,
  applySecurityAndCorsHeaders,
  createRequireAuth,
  extractBearerToken,
  getClientIp,
  readJsonBody,
  registerAuthRoutes,
  registerFriendRoutes,
  registerProfileRoutes,
  registerSessionRoutes,
  registerSystemRoutes,
  sendJson,
} from './http/index.js';
import { MetricsRegistry } from './metrics.js';
import { FriendService } from './profiles-friends/FriendService.js';
import { ProfileService } from './profiles-friends/ProfileService.js';
import {
  createSqliteRepositories,
  type RepositoryBundle,
} from './repositories/index.js';
import { SessionService } from './sessions/SessionService.js';
import { SignalingRelayHub } from './signaling-relay/SignalingRelayHub.js';

export interface BackendServerInstance {
  readonly server: Server;
  readonly config: BackendServerConfig;
  readonly repositories: RepositoryBundle;
  readonly authService: AuthService;
  readonly profileService: ProfileService;
  readonly friendService: FriendService;
  readonly sessionService: SessionService;
  readonly relayHub: SignalingRelayHub;
  readonly metrics: MetricsRegistry;
  listen(): Promise<{ host: string; port: number; httpUrl: string; wsUrl: string }>;
  close(): Promise<void>;
}

export function createBackendServer(
  overrides: Partial<BackendServerConfig> = {},
): BackendServerInstance {
  const config = resolveConfig(overrides);
  if (config.jwtSecretIsEphemeral) {
    config.logger(
      'warn',
      'JWT_SECRET not set; using ephemeral CSPRNG dev secret (tokens invalidate on restart).',
    );
  }

  let repositories: RepositoryBundle;
  let isDbHealthy: () => boolean;
  if (config.dbDriver === 'postgres') {
    throw new NotImplementedError(
      'Direct DB_DRIVER=postgres server wiring requires injecting a pg.Pool into createPostgresRepositoryBundle(pool). Use DB_DRIVER=sqlite (default) for standalone execution.',
    );
  } else {
    const sqliteBundle = createSqliteRepositories(config.sqlitePath);
    repositories = sqliteBundle;
    isDbHealthy = () => sqliteBundle.database.isHealthy();
  }

  const hasher = new PasswordHasher();
  const jwt = new JwtService(config.jwtSecret, config.jwtIssuer, config.accessTokenTtlSeconds);
  const authRateLimiter = new WindowRateLimiter(config.authMaxAttemptsPerMinute, 60_000);
  const joinRateLimiter = new WindowRateLimiter(config.joinMaxAttemptsPerMinute, 60_000);

  let relayHubRef: SignalingRelayHub | null = null;
  const isUserOnline = (userId: string): boolean => relayHubRef?.isUserOnline(userId) ?? false;

  const authService = new AuthService({
    users: repositories.users,
    refreshTokens: repositories.refreshTokens,
    hasher,
    jwt,
    refreshTokenTtlSeconds: config.refreshTokenTtlSeconds,
    isUserOnline,
  });

  const profileService = new ProfileService({
    users: repositories.users,
    isUserOnline,
  });

  const friendService = new FriendService({
    users: repositories.users,
    friends: repositories.friends,
    notifier: {
      isOnline: isUserOnline,
      notifyFriendUpdate: (targetUserId, payload) => {
        relayHubRef?.sendToUser(targetUserId, payload);
      },
    },
  });

  const sessionService = new SessionService({
    sessions: repositories.sessions,
    users: repositories.users,
    friends: friendService,
    iceServers: config.iceServers,
    sessionTtlSeconds: config.sessionTtlSeconds,
    inviteTtlSeconds: config.inviteTtlSeconds,
    notifier: {
      isOnline: isUserOnline,
      sendSessionInvite: (inviteeUserId, payload) => {
        relayHubRef?.sendToUser(inviteeUserId, payload);
      },
      notifySessionClosed: (sessionId, reason) => {
        relayHubRef?.notifySessionClosed(sessionId, reason);
      },
      notifyPeerLeft: (sessionId, userId, role, reason) => {
        relayHubRef?.notifyPeerLeft(sessionId, userId, role, reason);
      },
    },
  });

  const relayHub = new SignalingRelayHub({
    jwt,
    authorizeRoomJoin: (userId, sessionId, ticket) => {
      const { role } = sessionService.authorizeRoomJoin(userId, sessionId, ticket);
      return { role };
    },
    getAcceptedFriendIds: (userId) => friendService.listAcceptedFriendIds(userId),
    onInviteAck: (userId, sessionId, accepted) => {
      sessionService.ackInvite(userId, sessionId, accepted);
    },
    onUserSeen: (userId, isoTimestamp) => {
      repositories.users.updateLastSeen(userId, isoTimestamp);
    },
    relayMaxPacketsPerSec: config.relayMaxPacketsPerSec,
    relayBurstPackets: config.relayBurstPackets,
    logger: config.logger,
  });
  relayHubRef = relayHub;

  const startedAtMs = Date.now();
  const metrics = new MetricsRegistry();
  const router = new HttpRouter();

  registerSystemRoutes(router, {
    startedAtMs,
    dbDriver: repositories.driver,
    isDbHealthy,
    iceServers: config.iceServers,
    metrics,
    getRelayStats: () => relayHub.getStats(),
  });
  registerAuthRoutes(router, { authService, authRateLimiter });
  registerProfileRoutes(router, { profileService });
  registerFriendRoutes(router, { friendService });
  registerSessionRoutes(router, { sessionService, joinRateLimiter });

  const server = createServer(async (req, res) => {
    const reqStartMs = performance.now();
    const reqOrigin = typeof req.headers['origin'] === 'string' ? req.headers['origin'] : undefined;
    applySecurityAndCorsHeaders(res, config.corsOrigin, reqOrigin);

    const method = (req.method ?? 'GET').toUpperCase();
    const url = new URL(req.url ?? '/', `http://${req.headers.host ?? 'localhost'}`);

    res.once('finish', () => {
      metrics.recordHttpRequest(method, res.statusCode);
      if (config.logLevel === 'info' || config.logLevel === 'debug') {
        config.logger('info', 'http_request', {
          method,
          path: url.pathname,
          status: res.statusCode,
          durationMs: Number((performance.now() - reqStartMs).toFixed(2)),
        });
      }
    });

    if (method === 'OPTIONS') {
      res.statusCode = 204;
      res.end();
      return;
    }

    try {
      const match = router.match(method, url.pathname);
      if (!match) {
        throw new NotFoundError(`Route not found: ${method} ${url.pathname}`, 'ROUTE_NOT_FOUND');
      }

      const bearer = extractBearerToken(req);
      let authClaims = null;
      if (bearer) {
        try {
          authClaims = authService.verifyAccessToken(bearer);
        } catch (err) {
          // Only reject immediately on protected endpoints via requireAuth();
          // allow /auth/logout to proceed with refreshToken body even if access token expired.
          if (url.pathname !== '/api/v1/auth/logout') {
            throw err;
          }
        }
      }

      await match.handler({
        req,
        res,
        url,
        params: match.params,
        clientIp: getClientIp(req),
        auth: authClaims,
        requireAuth: createRequireAuth(authClaims),
        readJson: <T = Record<string, unknown>>(maxBytes?: number) => readJsonBody<T>(req, maxBytes),
        sendJson: (statusCode, body, extraHeaders) => sendJson(res, statusCode, body, extraHeaders),
      });
    } catch (error) {
      if (error instanceof AppError) {
        const extraHeaders: Record<string, string> = {};
        if ('retryAfterSeconds' in error && typeof error.retryAfterSeconds === 'number') {
          extraHeaders['Retry-After'] = String(error.retryAfterSeconds);
        }
        sendJson(
          res,
          error.statusCode,
          {
            error: {
              code: error.code,
              message: error.message,
              ...(error.details ? { details: error.details } : {}),
            },
          },
          extraHeaders,
        );
        return;
      }

      config.logger('error', 'Unhandled HTTP request error', {
        method,
        path: url.pathname,
        error: error instanceof Error ? error.message : String(error),
      });
      sendJson(res, 500, {
        error: {
          code: 'INTERNAL_SERVER_ERROR',
          message: 'An unexpected server error occurred.',
        },
      });
    }
  });

  server.on('upgrade', (req, socket, head) => {
    relayHub.handleUpgrade(req, socket as Socket, head);
  });

  return {
    server,
    config,
    repositories,
    authService,
    profileService,
    friendService,
    sessionService,
    relayHub,
    metrics,
    listen: () =>
      new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(config.port, config.host, () => {
          server.removeListener('error', reject);
          const addr = server.address() as AddressInfo;
          const displayHost = addr.address === '0.0.0.0' || addr.address === '::' ? '127.0.0.1' : addr.address;
          resolve({
            host: addr.address,
            port: addr.port,
            httpUrl: `http://${displayHost}:${addr.port}`,
            wsUrl: `ws://${displayHost}:${addr.port}/ws`,
          });
        });
      }),
    close: async () => {
      await relayHub.close();
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
      });
      repositories.close();
    },
  };
}
