// Продакшен-запуск витрины (T-605): SSR из `vite build` и статика через srvx. Не командой `srvx serve`: она пишет в лог
// полный адрес, а в нём бывает токен превью (`?preview=`). Здесь — строка JSON на запрос, как у API, без параметров.
import { fileURLToPath } from 'node:url';

import { serve } from 'srvx';
import { staticMiddleware } from 'srvx/static';

import app from './dist/server/server.js';

const log = (level, fields) => console.log(JSON.stringify({ level, time: Date.now(), ...fields }));

/** @type {import('srvx').ServerMiddleware} */
const logRequests = async (request, next) => {
  const start = performance.now();
  const response = await next();
  const { host, hostname, pathname: path } = new URL(request.url);
  // проверка здоровья контейнера — каждые 15 с, в логе только мешает
  if (hostname !== '127.0.0.1' || response.status >= 400) {
    const ms = Math.round(performance.now() - start);
    log(30, { method: request.method, host, path, status: response.status, ms });
  }
  return response;
};

const server = serve({
  fetch: app.fetch,
  gracefulShutdown: true,
  silent: true,
  middleware: [logRequests, staticMiddleware({ dir: fileURLToPath(new URL('./dist/client', import.meta.url)) })],
  error: (error) => {
    console.error(error);
    return new Response('Server Error', { status: 500 });
  },
});
await server.ready();
log(30, { msg: `Витрина слушает ${server.url}` });
