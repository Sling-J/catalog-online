import { describe, expect, it, vi } from 'vitest';

vi.mock('@tanstack/react-start/server', () => ({ getRequestUrl: vi.fn() }));

import { serverErrorLine } from '../log-server-error';

const url = new URL('https://shop.example.kz/plate-abc?preview=secret-token');

describe('строка лога об ошибке SSR', () => {
  it('сбой сети — одной строкой, с причиной и без параметров адреса', () => {
    const cause = Object.assign(new Error('connect ECONNREFUSED 127.0.0.1:3001'), { name: 'SystemError' });
    const line = serverErrorLine(new TypeError('fetch failed', { cause }), url, 1);
    expect(line).not.toContain('\n');
    expect(line).not.toContain('secret-token');
    expect(JSON.parse(line)).toMatchObject({
      level: 50,
      time: 1,
      host: 'shop.example.kz',
      path: '/plate-abc',
      err: { type: 'TypeError', message: 'fetch failed', cause: { message: 'connect ECONNREFUSED 127.0.0.1:3001' } },
    });
  });

  it('ответ API с ошибкой — тело ответа целиком', () => {
    const problem = { status: 500, code: 'internal_error' };
    expect(JSON.parse(serverErrorLine(problem, url))).toMatchObject({ err: { problem } });
  });
});
