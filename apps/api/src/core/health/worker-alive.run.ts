// Health check контейнера `worker` (infra/prod/compose.yml): код 0 — процесс задач жив, 1 — завис или очередь стоит.
import { isWorkerAlive } from './worker-alive.js';

process.exit(isWorkerAlive() ? 0 : 1);
