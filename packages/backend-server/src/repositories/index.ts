export * from './interfaces.js';
export { SqliteDatabase } from './SqliteDatabase.js';
export { SqliteUserRepository } from './SqliteUserRepository.js';
export { SqliteFriendRepository } from './SqliteFriendRepository.js';
export { SqliteSessionRepository } from './SqliteSessionRepository.js';
export { SqliteRefreshTokenRepository } from './SqliteRefreshTokenRepository.js';
export * from './PostgresRepositories.js';

import type { RepositoryBundle } from './interfaces.js';
import { SqliteDatabase } from './SqliteDatabase.js';
import { SqliteFriendRepository } from './SqliteFriendRepository.js';
import { SqliteRefreshTokenRepository } from './SqliteRefreshTokenRepository.js';
import { SqliteSessionRepository } from './SqliteSessionRepository.js';
import { SqliteUserRepository } from './SqliteUserRepository.js';

export interface SqliteRepositoryBundle extends RepositoryBundle {
  readonly driver: 'sqlite';
  readonly database: SqliteDatabase;
}

export function createSqliteRepositories(sqlitePath: string): SqliteRepositoryBundle {
  const database = new SqliteDatabase(sqlitePath);
  return {
    driver: 'sqlite',
    database,
    users: new SqliteUserRepository(database),
    friends: new SqliteFriendRepository(database),
    sessions: new SqliteSessionRepository(database),
    refreshTokens: new SqliteRefreshTokenRepository(database),
    close: () => database.close(),
  };
}
