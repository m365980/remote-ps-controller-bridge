import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { ConflictError, UnauthorizedError, ValidationError } from '../errors.js';
import type { IRefreshTokenRepository, IUserRepository } from '../repositories/interfaces.js';
import { type PrivateUserProfile, type TokenPair, toPrivateUser } from '../types.js';
import { type AccessTokenClaims, JwtService } from './JwtService.js';
import { PasswordHasher } from './PasswordHasher.js';

const USERNAME_REGEX = /^[a-zA-Z0-9][a-zA-Z0-9_.-]{2,23}$/;
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

export function sha256Hex(value: string): string {
  return createHash('sha256').update(value, 'utf8').digest('hex');
}

export interface RegisterInput {
  username: string;
  email: string;
  password: string;
  displayName?: string;
}

export interface LoginInput {
  identifier: string;
  password: string;
}

export interface AuthResult {
  user: PrivateUserProfile;
  tokens: TokenPair;
}

export class AuthService {
  private readonly users: IUserRepository;
  private readonly refreshTokens: IRefreshTokenRepository;
  private readonly hasher: PasswordHasher;
  private readonly jwt: JwtService;
  private readonly refreshTokenTtlSeconds: number;
  private readonly isUserOnline: (userId: string) => boolean;

  constructor(deps: {
    users: IUserRepository;
    refreshTokens: IRefreshTokenRepository;
    hasher: PasswordHasher;
    jwt: JwtService;
    refreshTokenTtlSeconds: number;
    isUserOnline?: (userId: string) => boolean;
  }) {
    this.users = deps.users;
    this.refreshTokens = deps.refreshTokens;
    this.hasher = deps.hasher;
    this.jwt = deps.jwt;
    this.refreshTokenTtlSeconds = deps.refreshTokenTtlSeconds;
    this.isUserOnline = deps.isUserOnline ?? (() => false);
  }

  public async register(input: RegisterInput): Promise<AuthResult> {
    const username = typeof input.username === 'string' ? input.username.trim() : '';
    const email = typeof input.email === 'string' ? input.email.trim().toLowerCase() : '';
    const password = typeof input.password === 'string' ? input.password : '';
    const displayNameRaw = typeof input.displayName === 'string' ? input.displayName.trim() : '';
    const displayName = displayNameRaw.length > 0 ? displayNameRaw : username;

    if (!USERNAME_REGEX.test(username)) {
      throw new ValidationError(
        'Username must be 3-24 characters using letters, numbers, "_", ".", or "-".',
      );
    }
    if (!EMAIL_REGEX.test(email) || email.length > 254) {
      throw new ValidationError('A valid email address is required.');
    }
    if (password.length < 8 || password.length > 128) {
      throw new ValidationError('Password must be between 8 and 128 characters.');
    }
    if (displayName.length > 48) {
      throw new ValidationError('Display name must be at most 48 characters.');
    }

    if (this.users.findByUsername(username)) {
      throw new ConflictError('Username is already taken.', 'USERNAME_TAKEN');
    }
    if (this.users.findByEmail(email)) {
      throw new ConflictError('Email address is already registered.', 'EMAIL_TAKEN');
    }

    const passwordHash = await this.hasher.hash(password);
    const nowIso = new Date().toISOString();
    const user = this.users.create({
      id: randomUUID(),
      username,
      email,
      passwordHash,
      displayName,
      createdAt: nowIso,
    });

    const tokens = this.issueTokenPair(user.id, user.username, randomUUID());
    return { user: toPrivateUser(user, this.isUserOnline(user.id)), tokens };
  }

  public async login(input: LoginInput): Promise<AuthResult> {
    const identifier = typeof input.identifier === 'string' ? input.identifier.trim() : '';
    const password = typeof input.password === 'string' ? input.password : '';

    if (identifier.length === 0 || password.length === 0) {
      throw new ValidationError('Username/email and password are required.');
    }

    const user = identifier.includes('@')
      ? this.users.findByEmail(identifier.toLowerCase())
      : this.users.findByUsername(identifier);

    if (!user) {
      // Mitigate simple timing differences with a dummy verify cost would be overkill on scrypt
      // during tests; still return the exact same error message.
      throw new UnauthorizedError('Invalid credentials.', 'INVALID_CREDENTIALS');
    }

    const valid = await this.hasher.verify(password, user.passwordHash);
    if (!valid) {
      throw new UnauthorizedError('Invalid credentials.', 'INVALID_CREDENTIALS');
    }

    const nowIso = new Date().toISOString();
    this.users.updateLastSeen(user.id, nowIso);
    const tokens = this.issueTokenPair(user.id, user.username, randomUUID());
    return { user: toPrivateUser({ ...user, lastSeenAt: nowIso }, this.isUserOnline(user.id)), tokens };
  }

  public refresh(rawRefreshToken: string): AuthResult {
    if (typeof rawRefreshToken !== 'string' || rawRefreshToken.trim().length < 20) {
      throw new UnauthorizedError('Invalid refresh token.', 'INVALID_REFRESH_TOKEN');
    }

    const tokenHash = sha256Hex(rawRefreshToken.trim());
    const stored = this.refreshTokens.findByTokenHash(tokenHash);
    if (!stored) {
      throw new UnauthorizedError('Refresh token not recognized.', 'INVALID_REFRESH_TOKEN');
    }

    const nowMs = Date.now();
    const nowIso = new Date(nowMs).toISOString();

    if (stored.revokedAt !== null) {
      // Reuse of a rotated/revoked refresh token signals potential theft -> revoke family.
      this.refreshTokens.revokeByFamilyId(stored.familyId, nowIso);
      throw new UnauthorizedError('Refresh token has been revoked.', 'REFRESH_TOKEN_REUSED');
    }

    if (Date.parse(stored.expiresAt) <= nowMs) {
      this.refreshTokens.revokeById(stored.id, nowIso);
      throw new UnauthorizedError('Refresh token expired.', 'REFRESH_TOKEN_EXPIRED');
    }

    const user = this.users.findById(stored.userId);
    if (!user) {
      this.refreshTokens.revokeById(stored.id, nowIso);
      throw new UnauthorizedError('User no longer exists.', 'INVALID_REFRESH_TOKEN');
    }

    const newRefreshId = randomUUID();
    const tokens = this.issueTokenPair(user.id, user.username, stored.familyId, newRefreshId);
    this.refreshTokens.revokeById(stored.id, nowIso, newRefreshId);
    this.users.updateLastSeen(user.id, nowIso);

    return { user: toPrivateUser({ ...user, lastSeenAt: nowIso }, this.isUserOnline(user.id)), tokens };
  }

  public logout(params: { refreshToken?: string; userId?: string }): void {
    const nowIso = new Date().toISOString();
    if (params.refreshToken && params.refreshToken.trim().length > 0) {
      const stored = this.refreshTokens.findByTokenHash(sha256Hex(params.refreshToken.trim()));
      if (stored) {
        this.refreshTokens.revokeByFamilyId(stored.familyId, nowIso);
      }
    }
    if (params.userId) {
      this.refreshTokens.revokeAllForUser(params.userId, nowIso);
    }
  }

  public verifyAccessToken(token: string): AccessTokenClaims {
    return this.jwt.verifyAccessToken(token);
  }

  private issueTokenPair(
    userId: string,
    username: string,
    familyId: string,
    tokenId: string = randomUUID(),
  ): TokenPair {
    const accessToken = this.jwt.signAccessToken(userId, username);
    const refreshToken = randomBytes(48).toString('base64url');
    const nowMs = Date.now();
    const createdAt = new Date(nowMs).toISOString();
    const expiresAt = new Date(nowMs + this.refreshTokenTtlSeconds * 1000).toISOString();

    this.refreshTokens.create({
      id: tokenId,
      userId,
      tokenHash: sha256Hex(refreshToken),
      familyId,
      createdAt,
      expiresAt,
    });

    return {
      accessToken,
      refreshToken,
      tokenType: 'Bearer',
      expiresIn: this.jwt.accessTokenTtlSeconds,
      refreshExpiresIn: this.refreshTokenTtlSeconds,
    };
  }
}
