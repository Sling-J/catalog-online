// `pnpm --filter @catalog/api db:migrate:deploy` — применить миграции из `drizzle/` без drizzle-kit: в продакшен-образе
// только зависимости для работы (T-602, `docs/02-architecture/deploy.md`). Повторять можно: применённые пропускаются.
// В разработке и e2e — по-прежнему `db:migrate` (drizzle-kit, та же папка и та же таблица истории).
import { resolve } from 'node:path';

import { drizzle } from 'drizzle-orm/postgres-js';
import { migrate } from 'drizzle-orm/postgres-js/migrator';
import postgres from 'postgres';

import { loadConfig } from '../config/index.js';

// из dist/core/db — в корень пакета API
const MIGRATIONS = resolve(import.meta.dirname, '../../../drizzle');

const config = loadConfig();
// DDL — одним подключением (рекомендация drizzle)
const sql = postgres(config.databaseUrl, { max: 1, onnotice: () => {} });
try {
  await migrate(drizzle({ client: sql }), { migrationsFolder: MIGRATIONS });
  console.log('Миграции применены.');
} finally {
  await sql.end();
}
