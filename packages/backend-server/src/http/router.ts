import type { IncomingMessage, ServerResponse } from 'node:http';
import type { AccessTokenClaims } from '../auth/JwtService.js';
import { UnauthorizedError } from '../errors.js';

export interface RouteContext {
  req: IncomingMessage;
  res: ServerResponse;
  url: URL;
  params: Record<string, string>;
  clientIp: string;
  auth: AccessTokenClaims | null;
  requireAuth(): AccessTokenClaims;
  readJson<T = Record<string, unknown>>(maxBytes?: number): Promise<T>;
  sendJson(statusCode: number, body: unknown, extraHeaders?: Record<string, string>): void;
}

export type RouteHandler = (ctx: RouteContext) => Promise<void> | void;

interface CompiledRoute {
  method: string;
  pattern: string;
  regex: RegExp;
  paramNames: string[];
  handler: RouteHandler;
}

function compilePattern(pattern: string): { regex: RegExp; paramNames: string[] } {
  const paramNames: string[] = [];
  const escaped = pattern
    .split('/')
    .map((segment) => {
      if (segment.startsWith(':')) {
        const name = segment.slice(1);
        paramNames.push(name);
        return '([^/]+)';
      }
      return segment.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    })
    .join('/');
  return { regex: new RegExp(`^${escaped}$`), paramNames };
}

export class HttpRouter {
  private readonly routes: CompiledRoute[] = [];

  public add(method: string, pattern: string, handler: RouteHandler): void {
    const { regex, paramNames } = compilePattern(pattern);
    this.routes.push({
      method: method.toUpperCase(),
      pattern,
      regex,
      paramNames,
      handler,
    });
  }

  public get(pattern: string, handler: RouteHandler): void {
    this.add('GET', pattern, handler);
  }

  public post(pattern: string, handler: RouteHandler): void {
    this.add('POST', pattern, handler);
  }

  public patch(pattern: string, handler: RouteHandler): void {
    this.add('PATCH', pattern, handler);
  }

  public delete(pattern: string, handler: RouteHandler): void {
    this.add('DELETE', pattern, handler);
  }

  public match(
    method: string,
    pathname: string,
  ): { handler: RouteHandler; params: Record<string, string> } | null {
    const upper = method.toUpperCase();
    for (const route of this.routes) {
      if (route.method !== upper) continue;
      const match = route.regex.exec(pathname);
      if (!match) continue;
      const params: Record<string, string> = {};
      for (let i = 0; i < route.paramNames.length; i++) {
        const key = route.paramNames[i]!;
        const rawValue = match[i + 1] ?? '';
        params[key] = decodeURIComponent(rawValue);
      }
      return { handler: route.handler, params };
    }
    return null;
  }
}

export function extractBearerToken(req: IncomingMessage): string | null {
  const header = req.headers['authorization'];
  if (!header || typeof header !== 'string') return null;
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  return match?.[1]?.trim() || null;
}

export function getClientIp(req: IncomingMessage): string {
  const remote = req.socket.remoteAddress ?? 'unknown';
  return remote;
}

export function createRequireAuth(claims: AccessTokenClaims | null): () => AccessTokenClaims {
  return () => {
    if (!claims) {
      throw new UnauthorizedError('Valid Bearer access token required.');
    }
    return claims;
  };
}
