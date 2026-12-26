import type { IceServerConfig } from '../config.js';
import type { HttpRouter } from './router.js';

export function registerSystemRoutes(
  router: HttpRouter,
  deps: {
    startedAtMs: number;
    dbDriver: 'sqlite' | 'postgres';
    isDbHealthy: () => boolean;
    iceServers: IceServerConfig[];
    getRelayStats: () => {
      activeRooms: number;
      connectedSockets: number;
      onlineUsers: number;
      binaryRelayed: number;
      binaryDroppedInvalid: number;
      binaryDroppedRateLimit: number;
      bytesRelayed: number;
    };
  },
): void {
  router.get('/health', (ctx) => {
    const dbHealthy = deps.isDbHealthy();
    const relay = deps.getRelayStats();
    ctx.sendJson(dbHealthy ? 200 : 503, {
      status: dbHealthy ? 'ok' : 'degraded',
      service: '@ps-bridge/backend-server',
      version: '0.1.0',
      db: deps.dbDriver,
      dbHealthy,
      uptimeMs: Date.now() - deps.startedAtMs,
      ...relay,
    });
  });

  router.get('/api/v1/ice-servers', (ctx) => {
    ctx.requireAuth();
    ctx.sendJson(200, {
      iceServers: deps.iceServers,
      ttlSeconds: 3600,
    });
  });
}
