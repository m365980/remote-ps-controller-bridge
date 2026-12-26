import { NotImplementedError } from '../errors.js';
import type {
  CreateRefreshTokenInput,
  CreateSessionInput,
  CreateSessionInviteInput,
  CreateUserInput,
  IFriendRepository,
  IRefreshTokenRepository,
  ISessionRepository,
  IUserRepository,
  RepositoryBundle,
  UpdateUserProfileInput,
} from './interfaces.js';
import type {
  FriendshipRecord,
  FriendshipStatus,
  RefreshTokenRecord,
  SessionInviteRecord,
  SessionInviteStatus,
  SessionRecord,
  SessionStatus,
  UserRecord,
} from '../types.js';

/**
 * PostgreSQL Repository Adapter Contract.
 *
 * The backend composition root depends strictly on `RepositoryBundle`
 * (`IUserRepository`, `IFriendRepository`, `ISessionRepository`, `IRefreshTokenRepository`).
 * SQLite (`node:sqlite`, WAL mode) is the fully working default driver.
 *
 * To run horizontally scaled multi-instance deployments backed by PostgreSQL:
 * 1. Install `pg` (`npm install pg @types/pg`).
 * 2. Supply a `PostgresQueryClient` backed by `pg.Pool`.
 * 3. Implement the parameterized SQL queries matching `SqliteDatabase.ts` schema v1
 *    (replacing `?` placeholders with `$1, $2, ...` and mapping snake_case rows).
 */
export interface PostgresQueryClient {
  query<Row extends Record<string, unknown>>(
    sql: string,
    params?: readonly unknown[],
  ): Promise<{ rows: Row[]; rowCount: number | null }>;
  end(): Promise<void>;
}

export interface PostgresConnectionConfig {
  connectionString: string;
  poolMax?: number;
  ssl?: boolean;
}

function unimplemented(method: string): never {
  throw new NotImplementedError(
    `PostgreSQL adapter (${method}) requires the optional "pg" driver and schema adapter implementation. Set DB_DRIVER=sqlite (default) to use the built-in node:sqlite WAL database.`,
  );
}

export class PostgresUserRepository implements IUserRepository {
  create(_input: CreateUserInput): UserRecord { return unimplemented('PostgresUserRepository.create'); }
  findById(_id: string): UserRecord | null { return unimplemented('PostgresUserRepository.findById'); }
  findByUsername(_username: string): UserRecord | null { return unimplemented('PostgresUserRepository.findByUsername'); }
  findByEmail(_email: string): UserRecord | null { return unimplemented('PostgresUserRepository.findByEmail'); }
  search(_query: string, _excludeUserId: string, _limit?: number): UserRecord[] { return unimplemented('PostgresUserRepository.search'); }
  updateProfile(_id: string, _patch: UpdateUserProfileInput): UserRecord | null { return unimplemented('PostgresUserRepository.updateProfile'); }
  updateLastSeen(_id: string, _isoTimestamp: string): void { return unimplemented('PostgresUserRepository.updateLastSeen'); }
}

export class PostgresFriendRepository implements IFriendRepository {
  createRequest(_input: { id: string; requesterId: string; addresseeId: string; createdAt: string }): FriendshipRecord { return unimplemented('PostgresFriendRepository.createRequest'); }
  findById(_id: string): FriendshipRecord | null { return unimplemented('PostgresFriendRepository.findById'); }
  findBetweenUsers(_userA: string, _userB: string): FriendshipRecord | null { return unimplemented('PostgresFriendRepository.findBetweenUsers'); }
  listForUser(_userId: string): Array<{ friendship: FriendshipRecord; peer: UserRecord }> { return unimplemented('PostgresFriendRepository.listForUser'); }
  listAcceptedFriendIds(_userId: string): string[] { return unimplemented('PostgresFriendRepository.listAcceptedFriendIds'); }
  updateStatus(_id: string, _status: FriendshipStatus, _updatedAt: string): FriendshipRecord | null { return unimplemented('PostgresFriendRepository.updateStatus'); }
  delete(_id: string): boolean { return unimplemented('PostgresFriendRepository.delete'); }
}

export class PostgresSessionRepository implements ISessionRepository {
  create(_input: CreateSessionInput): SessionRecord { return unimplemented('PostgresSessionRepository.create'); }
  findById(_id: string): SessionRecord | null { return unimplemented('PostgresSessionRepository.findById'); }
  findActiveByCode(_joinCode: string, _nowIso: string): SessionRecord | null { return unimplemented('PostgresSessionRepository.findActiveByCode'); }
  listByHost(_hostUserId: string): SessionRecord[] { return unimplemented('PostgresSessionRepository.listByHost'); }
  setPeer(_sessionId: string, _peerUserId: string, _peerTicketHash: string, _peerJoinedAt: string): SessionRecord | null { return unimplemented('PostgresSessionRepository.setPeer'); }
  clearPeer(_sessionId: string, _updatedAt: string): SessionRecord | null { return unimplemented('PostgresSessionRepository.clearPeer'); }
  updateStatus(_sessionId: string, _status: SessionStatus, _updatedAt: string): SessionRecord | null { return unimplemented('PostgresSessionRepository.updateStatus'); }
  close(_sessionId: string, _closedAt: string): SessionRecord | null { return unimplemented('PostgresSessionRepository.close'); }
  createInvite(_input: CreateSessionInviteInput): SessionInviteRecord { return unimplemented('PostgresSessionRepository.createInvite'); }
  findInviteById(_id: string): SessionInviteRecord | null { return unimplemented('PostgresSessionRepository.findInviteById'); }
  findInviteForUser(_sessionId: string, _inviteeUserId: string): SessionInviteRecord | null { return unimplemented('PostgresSessionRepository.findInviteForUser'); }
  updateInviteStatus(_inviteId: string, _status: SessionInviteStatus, _updatedAt: string): SessionInviteRecord | null { return unimplemented('PostgresSessionRepository.updateInviteStatus'); }
  listPendingInvitesForUser(_userId: string, _nowIso: string): Array<{ invite: SessionInviteRecord; session: SessionRecord; inviter: UserRecord }> { return unimplemented('PostgresSessionRepository.listPendingInvitesForUser'); }
}

export class PostgresRefreshTokenRepository implements IRefreshTokenRepository {
  create(_input: CreateRefreshTokenInput): RefreshTokenRecord { return unimplemented('PostgresRefreshTokenRepository.create'); }
  findByTokenHash(_tokenHash: string): RefreshTokenRecord | null { return unimplemented('PostgresRefreshTokenRepository.findByTokenHash'); }
  revokeById(_id: string, _revokedAt: string, _replacedById?: string | null): void { return unimplemented('PostgresRefreshTokenRepository.revokeById'); }
  revokeByFamilyId(_familyId: string, _revokedAt: string): void { return unimplemented('PostgresRefreshTokenRepository.revokeByFamilyId'); }
  revokeAllForUser(_userId: string, _revokedAt: string): void { return unimplemented('PostgresRefreshTokenRepository.revokeAllForUser'); }
  deleteExpired(_nowIso: string): number { return unimplemented('PostgresRefreshTokenRepository.deleteExpired'); }
}

export function createPostgresRepositories(_config: PostgresConnectionConfig): RepositoryBundle {
  return unimplemented('createPostgresRepositories');
}
