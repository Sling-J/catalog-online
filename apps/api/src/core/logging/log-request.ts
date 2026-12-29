type LoggedRequest = { url: string; query?: unknown; headers: Record<string, unknown> };

/** Токены в адресе: превью витрины (`?preview=`), ссылки из писем (`?token=`) — последние приходят в `Referer`. */
const hideTokens = (value: string): string => value.replace(/([?&](?:preview|token)=)[^&#]+/g, '$1***');

/** Запрос для лога: токены скрыты, разобранные параметры убраны — они повторяют адрес. */
export function logRequest<T extends LoggedRequest>(request: T): T {
  const { referer } = request.headers;
  return {
    ...request,
    url: hideTokens(request.url),
    query: undefined,
    headers: { ...request.headers, ...(typeof referer === 'string' ? { referer: hideTokens(referer) } : {}) },
  };
}
