import type { WindowRateLimiter } from '../auth/RateLimiter.js';
import { RateLimitError, ValidationError } from '../errors.js';
import type { SessionService } from '../sessions/SessionService.js';
import type { HttpRouter } from './router.js';

export function registerSessionRoutes(
  router: HttpRouter,
  deps: { sessionService: SessionService; joinRateLimiter: WindowRateLimiter },
): void {
  const { sessionService, joinRateLimiter } = deps;

  router.post('/api/v1/sessions', async (ctx) => {
    const claims = ctx.requireAuth();
    const body = await ctx.readJson<{
      driverMode?: unknown;
      consoleType?: unknown;
      consoleName?: unknown;
    }>();
    const result = sessionService.createSession(claims.sub, body);
    ctx.sendJson(201, result);
  });

  router.post('/api/v1/sessions/join', async (ctx) => {
    const claims = ctx.requireAuth();
    const ipLimit = joinRateLimiter.consume(`join:ip:${ctx.clientIp}`);
    const userLimit = joinRateLimiter.consume(`join:user:${claims.sub}`);
    if (!ipLimit.allowed || !userLimit.allowed) {
      const retryAfter = Math.max(ipLimit.retryAfterSeconds, userLimit.retryAfterSeconds);
      throw new RateLimitError(
        'Too many session join attempts. Please wait before trying again.',
        retryAfter,
      );
    }

    const body = await ctx.readJson<{ code?: unknown; joinCode?: unknown }>();
    const rawCode =
      typeof body.code === 'string'
        ? body.code
        : typeof body.joinCode === 'string'
          ? body.joinCode
          : '';
    if (rawCode.trim().length === 0) {
      throw new ValidationError('code (6-character session code) is required.');
    }

    const result = sessionService.joinByCode(claims.sub, rawCode);
    ctx.sendJson(200, result);
  });

  router.get('/api/v1/sessions/invites', (ctx) => {
    const claims = ctx.requireAuth();
    const invites = sessionService.listPendingInvites(claims.sub);
    ctx.sendJson(200, { invites });
  });

  router.get('/api/v1/sessions/:sessionId', (ctx) => {
    const claims = ctx.requireAuth();
    const sessionId = ctx.params['sessionId'] ?? '';
    const session = sessionService.getSession(claims.sub, sessionId);
    ctx.sendJson(200, { session });
  });

  router.post('/api/v1/sessions/:sessionId/invite', async (ctx) => {
    const claims = ctx.requireAuth();
    const sessionId = ctx.params['sessionId'] ?? '';
    const body = await ctx.readJson<{ friendUserId?: unknown; userId?: unknown }>();
    const friendUserId =
      typeof body.friendUserId === 'string'
        ? body.friendUserId.trim()
        : typeof body.userId === 'string'
          ? body.userId.trim()
          : '';
    if (!friendUserId) {
      throw new ValidationError('friendUserId is required.');
    }
    const invite = sessionService.inviteFriend(claims.sub, sessionId, friendUserId);
    ctx.sendJson(201, { invite });
  });

  router.post('/api/v1/sessions/:sessionId/leave', (ctx) => {
    const claims = ctx.requireAuth();
    const sessionId = ctx.params['sessionId'] ?? '';
    const session = sessionService.leaveSession(claims.sub, sessionId);
    ctx.sendJson(200, { ok: true, session });
  });

  router.delete('/api/v1/sessions/:sessionId', (ctx) => {
    const claims = ctx.requireAuth();
    const sessionId = ctx.params['sessionId'] ?? '';
    sessionService.closeSession(claims.sub, sessionId);
    ctx.sendJson(200, { ok: true, sessionId });
  });
}
