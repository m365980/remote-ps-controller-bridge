import type { ProfileService } from '../profiles-friends/ProfileService.js';
import type { HttpRouter } from './router.js';

export function registerProfileRoutes(
  router: HttpRouter,
  deps: { profileService: ProfileService },
): void {
  const { profileService } = deps;

  router.get('/api/v1/profile/me', (ctx) => {
    const claims = ctx.requireAuth();
    const user = profileService.getMyProfile(claims.sub);
    ctx.sendJson(200, { user });
  });

  router.patch('/api/v1/profile/me', async (ctx) => {
    const claims = ctx.requireAuth();
    const body = await ctx.readJson<{
      displayName?: unknown;
      bio?: unknown;
      avatarUrl?: unknown;
    }>();
    const user = profileService.updateMyProfile(claims.sub, body);
    ctx.sendJson(200, { user });
  });
}
