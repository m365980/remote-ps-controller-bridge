import type { AuthService } from '../auth/AuthService.js';
import type { WindowRateLimiter } from '../auth/RateLimiter.js';
import { RateLimitError, ValidationError } from '../errors.js';
import type { HttpRouter } from './router.js';

export function registerAuthRoutes(
  router: HttpRouter,
  deps: { authService: AuthService; authRateLimiter: WindowRateLimiter },
): void {
  const { authService, authRateLimiter } = deps;

  router.post('/api/v1/auth/register', async (ctx) => {
    const limit = authRateLimiter.consume(`register:${ctx.clientIp}`);
    if (!limit.allowed) {
      throw new RateLimitError('Too many registration attempts. Please try again later.', limit.retryAfterSeconds);
    }
    const body = await ctx.readJson<{
      username?: unknown;
      email?: unknown;
      password?: unknown;
      displayName?: unknown;
    }>();

    const result = await authService.register({
      username: typeof body.username === 'string' ? body.username : '',
      email: typeof body.email === 'string' ? body.email : '',
      password: typeof body.password === 'string' ? body.password : '',
      displayName: typeof body.displayName === 'string' ? body.displayName : undefined,
    });
    ctx.sendJson(201, result);
  });

  router.post('/api/v1/auth/login', async (ctx) => {
    const limit = authRateLimiter.consume(`login:${ctx.clientIp}`);
    if (!limit.allowed) {
      throw new RateLimitError('Too many login attempts. Please try again later.', limit.retryAfterSeconds);
    }
    const body = await ctx.readJson<{
      identifier?: unknown;
      username?: unknown;
      email?: unknown;
      password?: unknown;
    }>();

    const identifier =
      typeof body.identifier === 'string'
        ? body.identifier
        : typeof body.email === 'string'
          ? body.email
          : typeof body.username === 'string'
            ? body.username
            : '';

    const result = await authService.login({
      identifier,
      password: typeof body.password === 'string' ? body.password : '',
    });
    ctx.sendJson(200, result);
  });

  router.post('/api/v1/auth/refresh', async (ctx) => {
    const body = await ctx.readJson<{ refreshToken?: unknown }>();
    if (typeof body.refreshToken !== 'string' || body.refreshToken.trim().length === 0) {
      throw new ValidationError('refreshToken is required.');
    }
    const result = authService.refresh(body.refreshToken);
    ctx.sendJson(200, result);
  });

  router.post('/api/v1/auth/logout', async (ctx) => {
    const body = await ctx.readJson<{ refreshToken?: unknown }>();
    authService.logout({
      refreshToken: typeof body.refreshToken === 'string' ? body.refreshToken : undefined,
      userId: ctx.auth?.sub,
    });
    ctx.sendJson(200, { ok: true });
  });
}
