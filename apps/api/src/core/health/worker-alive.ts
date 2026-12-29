import { statSync, utimesSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

/** Отметка «процесс задач жив»: время изменения файла. У процесса нет HTTP, поэтому health check смотрит на файл. */
const FILE = join(tmpdir(), 'catalog-worker-alive');

/** Отметка ставится раз в минуту; пять пропущенных подряд — процесс завис или очередь стоит. */
const STALE_MS = 5 * 60_000;

export function markWorkerAlive(file = FILE): void {
  writeFileSync(file, '');
  const now = new Date();
  utimesSync(file, now, now);
}

export function isWorkerAlive(now = Date.now(), file = FILE): boolean {
  try {
    return now - statSync(file).mtimeMs < STALE_MS;
  } catch {
    return false;
  }
}
