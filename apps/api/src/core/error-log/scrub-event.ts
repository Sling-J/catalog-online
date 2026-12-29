import type { ErrorEvent } from '@sentry/node';

/**
 * Текст ошибки без персональных данных (ADR 0006): drizzle дописывает в сообщение значения запроса
 * (`params: почта, хеш…`), остальное — почты, IP и длинные номера (телефоны) — маскируем.
 */
export function maskPersonal(text: string): string {
  return text
    .replace(/\nparams:[\s\S]*$/, '\nparams: [скрыто]')
    .replace(/[^\s@"'<>(),;:=]+@[^\s@"'<>(),;:=]+\.[^\s@"'<>(),;:=]+/g, '[почта]')
    .replace(/\b\d{1,3}(\.\d{1,3}){3}\b/g, '[ip]')
    .replace(/\+?\d(?:[\s()-]{0,2}\d){9,}/g, '[номер]');
}

/**
 * Что уходит в журнал ошибок: тип и текст ошибки, стек и наши метки. Запрос, пользователь, хлебные крошки и значения
 * переменных не уходят никогда, даже если их однажды начнёт собирать новая версия SDK.
 */
export function scrubEvent(event: ErrorEvent): ErrorEvent {
  const { user: _user, request: _request, breadcrumbs: _breadcrumbs, extra: _extra, ...rest } = event;
  return {
    ...rest,
    ...(rest.message ? { message: maskPersonal(rest.message) } : {}),
    ...(rest.exception
      ? {
          exception: {
            values: rest.exception.values?.map((item) => ({
              ...item,
              ...(item.value ? { value: maskPersonal(item.value) } : {}),
              ...(item.stacktrace
                ? {
                    stacktrace: {
                      ...item.stacktrace,
                      frames: item.stacktrace.frames?.map(({ vars: _vars, ...frame }) => frame),
                    },
                  }
                : {}),
            })),
          },
        }
      : {}),
  };
}
