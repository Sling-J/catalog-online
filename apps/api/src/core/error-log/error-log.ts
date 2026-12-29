import { Injectable, type OnApplicationShutdown } from '@nestjs/common';
import * as Sentry from '@sentry/node';

import { AppConfig } from '../config/index.js';
import { scrubEvent } from './scrub-event.js';

const HOUR_MS = 3_600_000;

/** Больше событий за сутки процесс не шлёт: упала база — ошибок тысячи, а бесплатный лимит журнала один на месяц. */
const MAX_EVENTS_PER_DAY = 80;

/** Метки события — только служебное: метод, шаблон маршрута, id запроса, имя задачи. Без адресов с id и токенами. */
export type ErrorTags = Record<string, string | undefined>;

/**
 * Журнал ошибок (T-605, NFR-10): неожиданные ошибки API и фоновых задач — в Sentry, если задан `SENTRY_DSN`; без него
 * (разработка, тесты) — только лог. Персональные данные не уходят: `scrubEvent`, ADR 0006.
 */
@Injectable()
export class ErrorLog implements OnApplicationShutdown {
  private readonly enabled: boolean;

  constructor(config: AppConfig) {
    const dsn = config.get('sentryDsn');
    this.enabled = dsn !== undefined;
    if (!dsn) return;
    // Без интеграций по умолчанию: они собирают запросы, консоль и переменные, а SDK 11 ещё и шлёт их по умолчанию
    Sentry.initWithoutDefaultIntegrations({
      dsn,
      environment: config.get('env'),
      release: config.get('version'),
      enableRuntimeChannelInjection: false,
      dataCollection: { userInfo: false, cookies: false, httpHeaders: false, httpBodies: [], urlQueryParams: false },
      integrations: [
        Sentry.linkedErrorsIntegration(),
        Sentry.nodeContextIntegration(),
        Sentry.onUncaughtExceptionIntegration(),
        // strict — процесс после записи завершается, как в Node без Sentry: Docker поднимет его чистым
        Sentry.onUnhandledRejectionIntegration({ mode: 'strict' }),
      ],
      initialScope: { tags: { process: config.get('jobsRole') === 'work' ? 'worker' : 'api' } },
      beforeSend: limitEvents(MAX_EVENTS_PER_DAY, scrubEvent, eventKey),
    });
  }

  report(error: unknown, tags: ErrorTags = {}): void {
    if (this.enabled) Sentry.captureException(error, { tags });
  }

  async onApplicationShutdown(): Promise<void> {
    if (this.enabled) await Sentry.close(2000);
  }
}

/** Одинаковые ошибки: тип и текст (уже без значений и персональных данных). */
function eventKey(event: Sentry.ErrorEvent): string {
  return (event.exception?.values ?? []).map(({ type, value }) => `${type}: ${value}`).join('\n');
}

/**
 * Одна и та же ошибка — не чаще раза в час, всего — не больше `max` за сутки; лишнее — `null` (Sentry такое событие
 * отбрасывает). Повторы не съедают суточный предел, и за частой ошибкой видно новую. Все ошибки до одной — в логе.
 */
export function limitEvents<T>(max: number, next: (event: T) => T, key: (event: T) => string, now = Date.now) {
  let day = 0;
  let sent = new Map<string, number>();
  let count = 0;
  return (event: T): T | null => {
    const time = now();
    const today = Math.floor(time / (24 * HOUR_MS));
    if (today !== day) {
      day = today;
      sent = new Map();
      count = 0;
    }
    const ready = next(event);
    const id = key(ready);
    const last = sent.get(id);
    if (count >= max || (last !== undefined && time - last < HOUR_MS)) return null;
    sent.set(id, time);
    count += 1;
    return ready;
  };
}
