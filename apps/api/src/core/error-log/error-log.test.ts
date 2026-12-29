import { describe, expect, it } from 'vitest';

import { limitEvents } from './error-log.js';
import { maskPersonal, scrubEvent } from './scrub-event.js';

describe('maskPersonal', () => {
  it('значения запроса drizzle не уходят', () => {
    const text = 'Failed query: select * from "accounts" where "email" = $1\nparams: owner@shop.kz,$argon2id$v=19';
    expect(maskPersonal(text)).toBe('Failed query: select * from "accounts" where "email" = $1\nparams: [скрыто]');
  });

  it('почта, IP и телефон маскируются, обычный текст остаётся', () => {
    expect(maskPersonal('Key (email)=(owner@shop.kz) already exists')).toBe('Key (email)=([почта]) already exists');
    expect(maskPersonal('connect 10.0.0.12:5432')).toBe('connect [ip]:5432');
    expect(maskPersonal('whatsapp +7 (701) 123-45-67')).toBe('whatsapp [номер]');
    expect(maskPersonal('Нет обработчика задачи photos.process, строка 128')).toBe(
      'Нет обработчика задачи photos.process, строка 128',
    );
  });
});

describe('scrubEvent', () => {
  it('уходят ошибка, стек и метки; запрос, пользователь, крошки и переменные — нет', () => {
    const scrubbed = scrubEvent({
      type: undefined,
      tags: { route: '/v1/auth/login' },
      user: { ip_address: '1.2.3.4', email: 'owner@shop.kz' },
      request: { url: 'https://app.example.kz/reset?token=secret', cookies: { session: 'secret' } },
      breadcrumbs: [{ message: 'owner@shop.kz' }],
      extra: { body: 'secret' },
      exception: {
        values: [
          {
            type: 'Error',
            value: 'нет письма owner@shop.kz',
            stacktrace: { frames: [{ filename: 'auth.service.js', lineno: 10, vars: { password: 'secret' } }] },
          },
        ],
      },
    });
    expect(scrubbed).toEqual({
      type: undefined,
      tags: { route: '/v1/auth/login' },
      exception: {
        values: [
          {
            type: 'Error',
            value: 'нет письма [почта]',
            stacktrace: { frames: [{ filename: 'auth.service.js', lineno: 10 }] },
          },
        ],
      },
    });
  });
});

describe('limitEvents', () => {
  const HOUR = 3_600_000;

  it('повтор — раз в час и не мешает другим ошибкам; сверх суточного предела — ничего до новых суток', () => {
    let time = 0;
    const same = (event: string) => event;
    const send = limitEvents(3, same, same, () => time);
    expect([send('a'), send('a'), send('b')]).toEqual(['a', null, 'b']);
    time = HOUR;
    expect([send('a'), send('c')]).toEqual(['a', null]);
    time = 24 * HOUR;
    expect(send('c')).toBe('c');
  });
});
