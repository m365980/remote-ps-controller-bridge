#!/usr/bin/env node
import { createBackendServer } from './server.js';

async function main(): Promise<void> {
  const instance = createBackendServer();
  const info = await instance.listen();
  instance.config.logger('info', 'PS Bridge backend server listening', {
    httpUrl: info.httpUrl,
    wsUrl: info.wsUrl,
    dbDriver: instance.config.dbDriver,
    sqlitePath: instance.config.sqlitePath,
  });

  const shutdown = async (signal: string): Promise<void> => {
    instance.config.logger('info', `Received ${signal}; shutting down gracefully.`);
    await instance.close();
    process.exit(0);
  };

  process.on('SIGINT', () => void shutdown('SIGINT'));
  process.on('SIGTERM', () => void shutdown('SIGTERM'));
}

main().catch((err: unknown) => {
  console.error(err);
  process.exit(1);
});
