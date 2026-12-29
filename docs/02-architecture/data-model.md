---
status: accepted
owner: founder
updated: 2026-12-29
---

# Модель данных

База — PostgreSQL, доступ через Drizzle ([ADR 0001](adr/0001-stack.md)). Основа: [requirements.md](../01-product/requirements.md), [mvp-scope.md](../01-product/mvp-scope.md) (D14 — заказы не храним), экраны [admin.md](../04-design/admin.md) и [storefront.md](../04-design/storefront.md).

Источник правды по столбцам — схема Drizzle `apps/api/src/core/db/schema`, миграции — `apps/api/drizzle`; таблицы ниже повторяют её и объясняют «зачем» (сверено 2026-12-29). Меняется схема — меняется и этот документ.

Развилки решены основателем 2026-10-31 (DM1–DM4, см. в конце).

## Общие правила
- **Мультиарендность:** одна база, у всех данных магазина есть `shop_id`. Каждый запрос в API фильтруется по магазину текущей сессии или поддомену витрины. Row Level Security в PostgreSQL как вторую линию защиты (NFR-4) можно включить позже, схема это позволяет.
- **Идентификаторы:** UUID v7 — упорядочены по времени, не угадываются, не выдают число записей (DM1). По умолчанию их даёт функция `uuidv7()` PostgreSQL 18 — база в продакшене тоже 18+.
- **`shop_id` в дочерних таблицах** (`variants`, `attribute_values`, `product_photos`) продублирован: каждый запрос фильтруется по магазину без соединений ([backend-structure.md](backend-structure.md), раздел 6).
- **Деньги:** целые тенге, `integer` (тиынов в рознице нет). Остаток — `integer ≥ 0`.
- **Время:** `timestamptz` в UTC; у магазина свой часовой пояс для графика и статистики (NFR-6), по умолчанию `Asia/Almaty`.
- **Тексты для покупателя** (название, описание) хранятся как ввёл магазин, без перевода. Переводятся только надписи интерфейса (Lingui).
- **Удаление:** товары, категории, фото удаляются физически; отсутствие артикула в импорте не удаляет, а обнуляет остаток (FR-A3). Аккаунт магазина — мягкая блокировка статусом.
- **Покупателей и заказов нет** (D11, D14). Корзина живёт в браузере (S10).

## Схема

```mermaid
erDiagram
  shops ||--|| accounts : "один логин (D10)"
  accounts ||--o{ sessions : ""
  accounts ||--o{ auth_tokens : "почта, сброс пароля, вход «от имени»"
  shops ||--o{ categories : ""
  categories ||--o{ categories : "родитель (до 2 уровней)"
  shops ||--o{ attributes : "Рост, Размер обуви, Цвет"
  attributes ||--o{ attribute_values : "98, 104, 110…"
  shops ||--o{ products : ""
  categories ||--o{ products : ""
  products ||--o{ variants : ""
  variants ||--o{ variant_values : ""
  attribute_values ||--o{ variant_values : ""
  products ||--o{ product_photos : ""
  shops ||--o{ imports : ""
  shops ||--o{ import_mappings : ""
  imports ||--o{ import_errors : ""
  imports ||--o{ import_rows : "временно"
  shops ||--o{ daily_stats : ""
  shops ||--o{ uploads : "ссылки на загрузку"
  staff_users ||--o{ staff_sessions : ""
  staff_users ||--o{ audit_log : "суперадминка"
```

## Таблицы

### Магазин и доступ

**shops** — магазин (FR-A2, FR-A9, FR-A8, FR-S2)
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| subdomain | text, null, unique | латиница, цифры, дефис, 3–30; список зарезервированных слов проверяется в коде |
| name | text, null | |
| logo | jsonb, null | `{ width, height, sizes: { "320", "640", "1280" }, originalKey }`: ключи готовых размеров в публичном хранилище и исходника в закрытом. Статуса обработки нет — логотип сжимается сразу при загрузке (T-406) |
| description | text, null | |
| whatsapp | text, null | номер в формате E.164, `+7…` |
| instagram | text, null | |
| address, how_to_find | text, null | «как найти» — необязательно |
| schedule | jsonb | 7 дней: `{ mon: { open: "10:00", close: "20:00" } \| null, … }`, `null` — выходной |
| timezone | text | по умолчанию `Asia/Almaty` |
| status | enum | `draft` / `published` / `blocked` |
| stock_display | enum | `levels` (есть / мало / нет) / `exact` |
| low_stock_threshold | smallint | по умолчанию 2, от 1 до 50 |
| show_out_of_stock | boolean | по умолчанию false |
| setup_completed | boolean | мастер пройден (`Me.shop.setupCompleted`) |
| published_at | timestamptz, null | пусто — магазин ни разу не публиковался |
| created_at, updated_at | timestamptz | |

`name`, `subdomain`, `whatsapp` пусты сразу после регистрации — их заполняет мастер.

**accounts** — логин магазина (FR-A1, D10). Отдельно от `shops`, чтобы позже добавить сотрудников без переделки.
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid → shops, unique | один логин на магазин в MVP |
| email | text | в нижнем регистре; уникальный индекс по `lower(email)` (без расширения `citext`) |
| password_hash | text | argon2 |
| email_verified_at | timestamptz, null | |
| created_at | timestamptz | |

**sessions** — сессии входа (cookie `sid`): `id` (хеш токена из cookie, сам токен не хранится), `account_id`, `impersonated_by → staff_users` (вход сотрудника «от имени», FR-S3), `expires_at`, `user_agent`, `ip`, `created_at`.

**auth_tokens** — одноразовые ссылки: `id`, `account_id`, `purpose` (`verify_email` / `reset_password` / `impersonate`), `staff_user_id` (кто выдал ссылку входа «от имени», ADR 0005), `token_hash`, `expires_at`, `used_at`, `created_at`. Просроченные сессии и токены раз в сутки убирает задача `auth.cleanup`.

**uploads** — выданные ссылки на загрузку (API2): `id`, `shop_id`, `purpose` (`product_photo` / `logo` / `import`), `key`, `file_name`, `content_type`, `size`, `expires_at`, `used_at`, `created_at`. По ним API проверяет `uploadId`; брошенные убирает задача `uploads.cleanup`.

Preview-токен витрины — без таблицы: подписанный токен ([api.md](api.md), «Превью неопубликованной витрины»).

### Каталог

**categories** (FR-A6)
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid | |
| parent_id | uuid, null | до 2 уровней — проверка в коде; внешний ключ без каскада: категорию с подкатегориями база удалить не даст (A28) |
| name | text | unique в пределах (shop_id, parent_id) без учёта регистра |
| path | text | `Девочки / Куртки` — для сопоставления при импорте; пересчитывается при переименовании и переносе, у подкатегорий тоже |
| position | integer | порядок на витрине |

**attributes** — свойства вариантов: Рост, Размер обуви, Цвет (FR-A6, D4)
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid | |
| name | text | unique в магазине без учёта регистра |
| position | integer | |
| in_filters | boolean | показывать в фильтрах витрины; по умолчанию true |

**attribute_values** — `id`, `shop_id`, `attribute_id`, `value` (text, unique в атрибуте без учёта регистра), `position` (порядок 92 < 98 < 104; для новых значений из импорта — числовые сортируются по числу, остальные в конец).

**products** — карточка (FR-A5)
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid | |
| category_id | uuid, null | без категории — если категорию удалили |
| name | text | |
| description | text, null | |
| is_visible | boolean | скрытый и «черновик» — это `false` |
| group_key | text, null | «Код товара» из импорта, без него — название в нижнем регистре (FR-A3); товару, заведённому руками, ключ ставит первый импорт, который нашёл его по артикулу |
| slug | text | из названия, для адреса на витрине |
| short_id | text | 5 символов base36, unique в магазине — по нему ищем товар по адресу |
| imported_fields | text[] | какие поля перезапишет следующий импорт: `name` / `category` / `variants` (`Product.importedFields`; правила — [api.md](api.md), «Импорт») |
| min_price, max_price, total_stock | integer | денормализация для списка, «от X ₸» и сортировки; пересчитываются кодом в транзакции изменения вариантов (`productsRepository.recalcTotals`), без триггера |
| created_at, updated_at | timestamptz | `created_at` — сортировка «новые» |

Поиск витрины по названию — GIN-индекс `products_name_trgm_idx` (`gin_trgm_ops`, T-611): миграция `0003` включает расширение `pg_trgm` из contrib PostgreSQL.

**variants** — конкретная позиция, ключ импорта (FR-A3)
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid | дублируем для уникальности артикула |
| product_id | uuid | |
| sku | text | unique (shop_id, sku); не задан — `<SHORT_ID>-<n>` |
| barcode | text, null | |
| price | integer | тенге |
| stock | integer ≥ 0 | |
| position | integer | |

**variant_values** — значения атрибутов варианта: `variant_id`, `attribute_value_id`; PK (variant_id, attribute_value_id). Один вариант — не больше одного значения каждого атрибута (проверка в коде). У товара без размеров ровно один вариант без значений. Удаление свойства снимает его значения с вариантов каскадом; запрет удалить используемое значение (409 `attribute_value_in_use`) — в сервисе (почему не внешним ключом — [pitfalls.md](../06-process/pitfalls.md), «API (NestJS)»).

**product_photos** (FR-A4)
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid | |
| product_id | uuid | |
| position | integer | 0 — обложка |
| original_key | text | исходник в закрытом хранилище |
| sizes | jsonb, null | `{ "320": "key", "640": "key", "1280": "key" }` в WebP (AVIF не делаем — T-406); пусто до обработки |
| width, height | integer, null | для правильного соотношения до загрузки |
| status | enum | `processing` / `ready` / `failed` |
| created_at | timestamptz | |

### Импорт

**imports** — история (FR-A3), поля — как у `Import` в контракте
| Поле | Тип | Заметки |
|---|---|---|
| id | uuid | |
| shop_id | uuid | |
| status | enum | `parsing` → `mapping` → `previewing` → `previewed` → `applying` → `done`; концы — `failed`, `cancelled` ([api.md](api.md), «Импорт») |
| file_key, file_name | text | исходный файл храним для истории |
| row_count | integer, null | строк данных в файле — известно после чтения |
| headers, sample_rows | jsonb, null | заголовки и первые строки — для шага «Колонки» |
| mapping | jsonb, null | колонка файла → поле или атрибут |
| mapping_remembered | boolean | сопоставление взято из запомненных |
| zero_missing | boolean | обнулить остаток артикулов, которых нет в файле |
| preview | jsonb, null | `{ rows, create, update, errors, missingInFile }` |
| result | jsonb, null | `{ created, updated, zeroed, skipped }` |
| failure_code | text, null | причина для `failed` |
| created_at, finished_at | timestamptz | |

Незаконченный импорт у магазина один — частичный уникальный индекс.

**import_errors** — `id`, `import_id`, `row`, `column`, `value`, `code` (как `ImportRowError`). Строки с ошибками пропускаются.

**import_mappings** — запомненные сопоставления (FR-A3): `shop_id`, `headers_hash` (по набору заголовков файла), `mapping` jsonb, `updated_at`; PK (shop_id, headers_hash). Следующий файл с теми же заголовками проходит без шага «Колонки».

**import_rows** — временные строки разобранного файла (DM2): `import_id`, `row_number`, `data` jsonb (строка после сопоставления и проверки), `action` (`create` / `update` / `skip`), `variant_id` null. `action` и `variant_id` — то, что показал предпросмотр; применение строит план заново и идёт одной транзакцией. От строки с ошибкой хранится только артикул — запись `skip` с отрицательным `row_number`: он «есть в файле» и под обнуление не попадает. После `done` / `failed` / отмены строки удаляются.

### Статистика

**daily_stats** — счётчики по дням (FR-A10, FR-S1)
| Поле | Тип | Заметки |
|---|---|---|
| shop_id | uuid | |
| date | date | по часовому поясу магазина |
| product_id | uuid, null | `null` — по витрине в целом |
| views | integer | |
| order_clicks | integer | нажатия «Заказать через WhatsApp» |

Уникальность — `unique nulls not distinct (shop_id, date, product_id)`: в первичном ключе не может быть `NULL`. Пишем `insert … on conflict do update`. Сырых событий не храним — нет персональных данных и таблица не растёт (DM4). Как отсекаем повторы и роботов — [api.md](api.md), «Статистика».

### Суперадминка

**staff_users** — наши сотрудники: `id`, `email`, `password_hash`, `created_at`. Отдельно от магазинов.

**staff_sessions** — их сессии (cookie `staff_sid`): `id` (хеш токена), `staff_user_id`, `expires_at`, `user_agent`, `ip`, `created_at`.

**audit_log** — `id`, `staff_user_id`, `shop_id` (без внешнего ключа: запись остаётся, даже если магазин удалят), `action` (`block`, `unblock`, `impersonate`), `payload` jsonb, `created_at` (FR-S3).

### Служебное

Таблицы очереди pg-boss — в схеме `pgboss` той же базы: их создаёт и обновляет сам pg-boss, не наши миграции.

## Адрес товара на витрине
`/<slug>-<short_id>`, например `/kurtka-demisezonnaya-7f3k2` (DM3): читаемо в ссылке и не ломается при переименовании — товар ищем по `short_id`, а если slug устарел, отвечаем редиректом 301 на актуальный адрес.

## Чего здесь нет (и почему)
- Заказов, покупателей, корзины — D11, D14, S10.
- Переводов названий товаров — магазин пишет на своём языке.
- Истории цен и остатков — не нужно для MVP.
- Нескольких логинов и ролей — D10 (таблица `accounts` уже позволяет добавить позже).
- Своих доменов магазинов — позже (D12), добавится таблица `domains`.
- Тарифов — D16.

## Решения (2026-10-31)
| # | Вопрос | Решение |
|---|---|---|
| DM1 | Идентификаторы | UUID v7 |
| DM2 | Строки импорта между предпросмотром и применением | Временная таблица `import_rows`, применение одной транзакцией |
| DM3 | Адрес товара на витрине | `/<slug>-<short_id>`, поиск по `short_id`, 301 на актуальный slug |
| DM4 | Статистика | Счётчики по дням `daily_stats`, без сырых событий |
