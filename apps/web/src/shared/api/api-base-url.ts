import { createIsomorphicFn } from '@tanstack/react-start';

const DEV_API_URL = 'http://localhost:3001';

/**
 * Адрес API. Браузер: VITE_API_URL, если задан при сборке (разработка, e2e), иначе свой адрес — в продакшене Caddy
 * пересылает `/v1` с адреса витрины на API (решение основателя 2026-11-16, `02-architecture/deploy.md`).
 * Сервер (SSR): `API_INTERNAL_URL` из окружения процесса — API во внутренней сети Docker, мимо Caddy (так доходит
 * IP покупателя, `forwarded-for.ts`), иначе VITE_API_URL; в разработке без них — http://localhost:3001.
 */
export const getApiBaseUrl = createIsomorphicFn()
  .server(
    (): string | undefined =>
      process.env.API_INTERNAL_URL || import.meta.env.VITE_API_URL || (import.meta.env.DEV ? DEV_API_URL : undefined),
  )
  .client((): string => import.meta.env.VITE_API_URL || (import.meta.env.DEV ? DEV_API_URL : window.location.origin));
