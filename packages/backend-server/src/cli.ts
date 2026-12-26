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
    logLevel: instance.config.logLevel,
  });

  let shuttingDown = false;
  const shutdown = async (signal: string): Promise<void> => {
    if (shuttingDown) return;
    shuttingDown = true;
    instance.config.logger('info', `Received ${signal}; shutting down gracefully.`);

    const forceTimer = setTimeout(() => {
      instance.config.logger('error', 'Graceful shutdown timed out; forcing exit.');
      process.exit(1);
    }, 10_000);
    forceTimer.unref?.();

    try {
      await instance.close();
      clearTimeout(forceTimer);
      process.exit(0);
    } catch (err) {
      clearTimeout(forceTimer);
      instance.config.logger('error', 'Error during graceful shutdown', {
        error: err instanceof Error ? err.message : String(err),
      });
      process.exit(1);
    }
  };

  process.on('SIGINT', () => void shutdown('SIGINT'));
  process.on('SIGTERM', () => void shutdown('SIGTERM'));
}

main().catch((err: unknown) => {
  console.error(err);
  process.exit(1);
});
