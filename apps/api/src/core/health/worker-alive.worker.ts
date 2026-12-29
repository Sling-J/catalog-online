import { Injectable, type OnApplicationBootstrap, type OnModuleInit } from '@nestjs/common';

import { AppConfig } from '../config/index.js';
import { defineJob, Jobs } from '../jobs/index.js';
import { markWorkerAlive } from './worker-alive.js';

/** Раз в минуту через саму очередь: отметка есть — значит, работают и процесс, и расписания, и выборка задач. */
export const WORKER_ALIVE = defineJob<Record<string, never>>('health.worker-alive', {
  retryLimit: 0,
  expireInSeconds: 60,
  deleteAfterSeconds: 3600,
});

@Injectable()
export class WorkerAliveWorker implements OnModuleInit, OnApplicationBootstrap {
  constructor(
    private readonly config: AppConfig,
    private readonly jobs: Jobs,
  ) {}

  onModuleInit(): void {
    this.jobs.work(WORKER_ALIVE, async () => markWorkerAlive());
    this.jobs.schedule(WORKER_ALIVE, '* * * * *');
  }

  /** Старт — тоже отметка: первая минута расписания ещё не наступила. */
  onApplicationBootstrap(): void {
    if (this.config.get('jobsRole') === 'work') markWorkerAlive();
  }
}
