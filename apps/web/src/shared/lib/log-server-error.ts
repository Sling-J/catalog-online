import { createIsomorphicFn } from '@tanstack/react-start';
import { getRequestUrl } from '@tanstack/react-start/server';

type ErrorDetails = { type: string; message: string; stack?: string; cause?: ErrorDetails } | { problem: unknown };

/** SDK бросает тело ответа API (Problem), а не Error; у сбоя сети причина (`ECONNREFUSED`) лежит в `cause`. */
function details(error: unknown): ErrorDetails {
  if (!(error instanceof Error)) return { problem: error };
  return {
    type: error.name,
    message: error.message,
    stack: error.stack,
    ...(error.cause === undefined ? {} : { cause: details(error.cause) }),
  };
}

/** Строка лога в том же виде, что у API (pino): `level` 50 — ошибка. Адрес без параметров — в них токен превью. */
export function serverErrorLine(error: unknown, url: URL, time = Date.now()): string {
  return JSON.stringify({ level: 50, time, host: url.host, path: url.pathname, err: details(error), msg: 'SSR' });
}

/**
 * Ошибка загрузчика при SSR — в лог процесса витрины. Роутер сам её не печатает: покупатель видит страницу ошибки,
 * а в логе пусто (T-605). Ставится в `onError` маршрутов; «не найдено» и переходы туда не попадают.
 * В браузере ничего не делает.
 */
export const logServerError = createIsomorphicFn()
  .server((error: unknown): void => console.error(serverErrorLine(error, getRequestUrl())))
  .client((_error: unknown): void => {});
