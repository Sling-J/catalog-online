import type { StorefrontShop } from '@catalog/contract';

import { isDemoShop } from '@/shared/lib';

/**
 * Демо-магазин для лендинга, открытый гостем (S14), а не превью из админки. В нём нет плашки-исключения для заказа:
 * связаться с «магазином» нельзя — номер в демо-данных может оказаться чьим-то настоящим, поэтому кнопки и ссылки
 * WhatsApp не показываются (open-questions, 2026-11-16).
 */
export function isDemoStorefront(shop: Pick<StorefrontShop, 'subdomain' | 'isPreview'>): boolean {
  return !shop.isPreview && isDemoShop(shop.subdomain);
}
