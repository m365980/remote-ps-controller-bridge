import { ValidationError } from '../errors.js';
import type { FriendService } from '../profiles-friends/FriendService.js';
import type { HttpRouter } from './router.js';

export function registerFriendRoutes(
  router: HttpRouter,
  deps: { friendService: FriendService },
): void {
  const { friendService } = deps;

  router.get('/api/v1/friends', (ctx) => {
    const claims = ctx.requireAuth();
    const result = friendService.list(claims.sub);
    ctx.sendJson(200, result);
  });

  router.get('/api/v1/friends/search', (ctx) => {
    const claims = ctx.requireAuth();
    const query = ctx.url.searchParams.get('q') ?? '';
    const users = friendService.search(claims.sub, query);
    ctx.sendJson(200, { users });
  });

  router.post('/api/v1/friends/request', async (ctx) => {
    const claims = ctx.requireAuth();
    const body = await ctx.readJson<{
      targetUserId?: unknown;
      username?: unknown;
    }>();
    const targetUserId = typeof body.targetUserId === 'string' ? body.targetUserId.trim() : undefined;
    const username = typeof body.username === 'string' ? body.username.trim() : undefined;
    if (!targetUserId && !username) {
      throw new ValidationError('Either targetUserId or username is required.');
    }
    const friendship = friendService.sendRequest(claims.sub, { targetUserId, username });
    ctx.sendJson(201, { friendship });
  });

  router.post('/api/v1/friends/:id/accept', (ctx) => {
    const claims = ctx.requireAuth();
    const id = ctx.params['id'] ?? '';
    const friendship = friendService.accept(claims.sub, id);
    ctx.sendJson(200, { friendship });
  });

  router.post('/api/v1/friends/:id/decline', (ctx) => {
    const claims = ctx.requireAuth();
    const id = ctx.params['id'] ?? '';
    const friendship = friendService.decline(claims.sub, id);
    ctx.sendJson(200, { friendship });
  });

  router.delete('/api/v1/friends/:id', (ctx) => {
    const claims = ctx.requireAuth();
    const id = ctx.params['id'] ?? '';
    friendService.remove(claims.sub, id);
    ctx.sendJson(200, { ok: true, id });
  });
}
