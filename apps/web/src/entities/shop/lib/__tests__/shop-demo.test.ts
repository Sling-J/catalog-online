import { describe, expect, it, vi } from 'vitest';

vi.mock('@/shared/lib', () => ({ isDemoShop: (subdomain: string) => subdomain === 'aigerim-kids' }));

import { isDemoStorefront } from '../shop-demo';

describe('isDemoStorefront', () => {
  it('демо-магазин, открытый гостем, — без WhatsApp (S15)', () => {
    expect(isDemoStorefront({ subdomain: 'aigerim-kids', isPreview: false })).toBe(true);
  });

  it('превью демо-магазина из админки и обычный магазин — как обычно', () => {
    expect(isDemoStorefront({ subdomain: 'aigerim-kids', isPreview: true })).toBe(false);
    expect(isDemoStorefront({ subdomain: 'drugoj', isPreview: false })).toBe(false);
  });
});
