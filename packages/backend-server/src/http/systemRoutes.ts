import type { IceServerConfig } from '../config.js';
import type { MetricsRegistry } from '../metrics.js';
import type { RelayStats } from '../signaling-relay/types.js';
import type { HttpRouter } from './router.js';

export function registerSystemRoutes(
  router: HttpRouter,
  deps: {
    startedAtMs: number;
    dbDriver: 'sqlite' | 'postgres';
    isDbHealthy: () => boolean;
    iceServers: IceServerConfig[];
    metrics: MetricsRegistry;
    getRelayStats: () => RelayStats;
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

  router.get('/metrics', (ctx) => {
    const body = deps.metrics.renderPrometheus({
      uptimeMs: Date.now() - deps.startedAtMs,
      dbDriver: deps.dbDriver,
      dbHealthy: deps.isDbHealthy(),
      relay: deps.getRelayStats(),
    });
    ctx.res.statusCode = 200;
    ctx.res.setHeader('Content-Type', 'text/plain; version=0.0.4; charset=utf-8');
    ctx.res.setHeader('Content-Length', Buffer.byteLength(body, 'utf8'));
    ctx.res.end(body);
  });

  router.get('/api/v1/ice-servers', (ctx) => {
    ctx.requireAuth();
    ctx.sendJson(200, {
      iceServers: deps.iceServers,
      ttlSeconds: 3600,
    });
  });
}
