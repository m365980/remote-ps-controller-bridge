import { createHmac, timingSafeEqual } from 'node:crypto';
import { UnauthorizedError } from '../errors.js';

export interface AccessTokenClaims {
  sub: string;
  username: string;
  iss: string;
  iat: number;
  exp: number;
  typ: 'access';
}

function base64UrlEncode(input: Buffer | string): string {
  return Buffer.from(input).toString('base64url');
}

function base64UrlDecode(input: string): Buffer {
  return Buffer.from(input, 'base64url');
}

export class JwtService {
  private readonly secret: Buffer;
  public readonly issuer: string;
  public readonly accessTokenTtlSeconds: number;

  constructor(secret: string, issuer: string, accessTokenTtlSeconds = 900) {
    if (secret.length < 16) {
      throw new Error('JWT secret must be at least 16 characters long');
    }
    this.secret = Buffer.from(secret, 'utf8');
    this.issuer = issuer;
    this.accessTokenTtlSeconds = accessTokenTtlSeconds;
  }

  public signAccessToken(userId: string, username: string, nowSeconds = Math.floor(Date.now() / 1000)): string {
    const header = { alg: 'HS256', typ: 'JWT' };
    const payload: AccessTokenClaims = {
      sub: userId,
      username,
      iss: this.issuer,
      iat: nowSeconds,
      exp: nowSeconds + this.accessTokenTtlSeconds,
      typ: 'access',
    };

    const signingInput = `${base64UrlEncode(JSON.stringify(header))}.${base64UrlEncode(JSON.stringify(payload))}`;
    const signature = createHmac('sha256', this.secret).update(signingInput).digest('base64url');
    return `${signingInput}.${signature}`;
  }

  public verifyAccessToken(token: string, nowSeconds = Math.floor(Date.now() / 1000)): AccessTokenClaims {
    if (!token || typeof token !== 'string') {
      throw new UnauthorizedError('Missing access token', 'INVALID_TOKEN');
    }
    const parts = token.split('.');
    if (parts.length !== 3) {
      throw new UnauthorizedError('Malformed access token', 'INVALID_TOKEN');
    }
    const [headerB64, payloadB64, signatureB64] = parts as [string, string, string];
    if (!headerB64 || !payloadB64 || !signatureB64) {
      throw new UnauthorizedError('Malformed access token', 'INVALID_TOKEN');
    }

    const signingInput = `${headerB64}.${payloadB64}`;
    const expectedSig = createHmac('sha256', this.secret).update(signingInput).digest();
    const providedSig = base64UrlDecode(signatureB64);

    if (expectedSig.length !== providedSig.length || !timingSafeEqual(expectedSig, providedSig)) {
      throw new UnauthorizedError('Invalid token signature', 'INVALID_TOKEN');
    }

    let header: unknown;
    let payload: unknown;
    try {
      header = JSON.parse(base64UrlDecode(headerB64).toString('utf8'));
      payload = JSON.parse(base64UrlDecode(payloadB64).toString('utf8'));
    } catch {
      throw new UnauthorizedError('Invalid token encoding', 'INVALID_TOKEN');
    }

    if (
      typeof header !== 'object' ||
      header === null ||
      (header as { alg?: unknown }).alg !== 'HS256' ||
      (header as { typ?: unknown }).typ !== 'JWT'
    ) {
      throw new UnauthorizedError('Unsupported token header', 'INVALID_TOKEN');
    }

    if (typeof payload !== 'object' || payload === null) {
      throw new UnauthorizedError('Invalid token payload', 'INVALID_TOKEN');
    }

    const claims = payload as Partial<AccessTokenClaims>;
    if (
      claims.typ !== 'access' ||
      claims.iss !== this.issuer ||
      typeof claims.sub !== 'string' ||
      claims.sub.length === 0 ||
      typeof claims.username !== 'string' ||
      typeof claims.exp !== 'number' ||
      typeof claims.iat !== 'number'
    ) {
      throw new UnauthorizedError('Invalid token claims', 'INVALID_TOKEN');
    }

    if (claims.exp <= nowSeconds) {
      throw new UnauthorizedError('Access token expired', 'TOKEN_EXPIRED');
    }
    if (claims.iat > nowSeconds + 60) {
      throw new UnauthorizedError('Token issued in the future', 'INVALID_TOKEN');
    }

    return claims as AccessTokenClaims;
  }
}
