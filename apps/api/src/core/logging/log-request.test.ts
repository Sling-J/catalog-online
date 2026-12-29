import { describe, expect, it } from 'vitest';

import { logRequest } from './log-request.js';

describe('запрос в логе', () => {
  it('скрывает токены в адресе и в Referer, остальное оставляет', () => {
    const logged = JSON.stringify(
      logRequest({
        url: '/v1/storefront/shop/products?limit=20&preview=SECRET1&color=red',
        query: { limit: '20', preview: 'SECRET1' },
        headers: { host: 'api', referer: 'https://app.example.kz/reset-password?token=SECRET2' },
      }),
    );
    expect(logged).not.toContain('SECRET');
    expect(JSON.parse(logged)).toEqual({
      url: '/v1/storefront/shop/products?limit=20&preview=***&color=red',
      headers: { host: 'api', referer: 'https://app.example.kz/reset-password?token=***' },
    });
  });
});
