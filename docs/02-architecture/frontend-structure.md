---
status: accepted
owner: founder
updated: 2026-12-29
---

# Структура кода фронтенда (FSD)

Правила для `apps/web`, `apps/admin` и `apps/staff` (суперадминка, [ADR 0005](adr/0005-staff-app.md)). Основа — Feature-Sliced Design с поправками основателя; решение — [ADR 0002](adr/0002-frontend-fsd.md). Правила перенесены из другого проекта основателя и адаптированы: React DOM вместо React Native, TanStack Start / Router, TanStack Query, сгенерированный SDK. Что считать нарушением, ловит линтер (см. раздел 9).

## 1. Слои

Импортировать можно **только из слоёв строго ниже**:

```
app → pages → widgets → features → entities → shared
```

| Слой | Назначение |
|---|---|
| `app` | Сборка приложения: провайдеры (Query, Lingui, Effector), роутер и файлы маршрутов, серверные точки входа Start, глобальные стили, глобальные модели (`app/model`, `app/ui`) |
| `pages` | Экран приложения (каталог, карточка товара, лендинг, экраны админки). Большой экран собирается из виджетов |
| `widgets` | Композиция фич и сущностей в блок, который встраивается в экраны (шапка магазина, сетка каталога, шторка корзины) |
| `features` | Пользовательские сценарии и функциональность (фильтры, добавление в корзину, заказ через WhatsApp, поиск) |
| `entities` | Модели, нужные двум и более фичам (магазин, товар, корзина) |
| `shared` | Универсальный код без бизнес-контекста: ui-kit, хелперы, типы, настройка api-клиента, константы, i18n |

### Запрещено
- Импорт «вверх» по слоям (`shared` → `features`).
- Импорт между срезами **одного слоя**: widget → widget, feature → feature, entity → entity, page → page.
- Если фиче нужна модель другой фичи — **вынести модель в `entities`**. Если двум сущностям нужна общая модель — **вынести её в `shared`**.

### Что лежит вне `src`
- `@catalog/ui` (`packages/ui`) — токены и базовые компоненты дизайн-системы. Для FSD это часть `shared`: импортировать можно из любого слоя. Доменных компонентов там нет. В `shared/ui` приложения — только то, что нужно одному приложению.
- `@catalog/contract` — сгенерированные типы, SDK, хуки Query, схемы Zod, моки. Тоже часть `shared`; импортируется напрямую, запросы вручную не пишем (см. `api/` ниже).

### Файлы маршрутов (TanStack Start / Router)
Файловый роутер требует каталог маршрутов, поэтому `src/app/routes/` принадлежит слою `app`. Файл маршрута тонкий: путь, `validateSearch`, `loader` (предзагрузка Query), `head`/SEO и подключение компонента из `pages`. Разметки и бизнес-логики в нём нет. Серверная логика Start (request middleware, определение магазина по поддомену) — тоже в `app`.

Точки входа Start лежат в `app` и подключены в `vite.config.ts`: `app/router.tsx` (роутер и QueryClient на каждый запрос), `app/client.tsx`, `app/server.ts`; маршруты — `app/routes`, дерево маршрутов `app/routeTree.gen.ts` генерирует Start и хранится в git. Моки API (MSW, только в разработке в режиме `--mode mocks`, T-501) — `app/mocks`. Определение магазина по `Host` (лендинг / витрина / чужой адрес) — `app/lib` (`getTenant`), результат лежит в контексте роутера как `tenant`.

Локализация (Lingui, T-103): `app/i18n` создаёт свой экземпляр `i18n` на каждый запрос, роутер оборачивает приложение в `I18nProvider` (`Wrap` в `app/router.tsx`). Каталог витрины — `app/i18n/locales/{locale}.po`, строки `@catalog/ui` подгружаются из его каталога. Строки пишем макросами `Trans` / `useLingui` в `ui/` и `hooks/`.

### Устройство админки и суперадминки
- **Админка** (`apps/admin`) — SPA на Vite + TanStack Router без Start. Точка входа — `app/main.tsx` (сначала моки, потом `RouterProvider`), роутер, QueryClient и Lingui — `app/router.tsx`; дерево `app/routeTree.gen.ts` генерирует плагин `@tanstack/router-plugin` и хранится в git. Рабочие разделы — под макетом `app/routes/_shell.tsx`: проверка сессии в `beforeLoad` (401 → `/login`), мастер, пока `setupCompleted` ложно, загрузчик магазина и счётчиков, оболочка `widgets/app-shell`. Вход, мастер (`setup.tsx`, шаг в адресе `?step=`) и `/impersonate` — вне его. Запросы идут с cookie (`credentials: 'include'`, `shared/api`).
- **Суперадминка** (`apps/staff`) — так же, но без Lingui, моков и TanStack Form (ADR 0005).
- **Effector — только в `apps/web`.** В админке и суперадминке серверное состояние — Query, формы — TanStack Form, остальное — состояние React; папок `model/` там нет.

### Как срезы связаны, не импортируя друг друга
- **Состояние «открыто / выбрано» держит страница** и передаёт виджетам и фичам пропсами: шторка «О магазине» — `pages/catalog`; выбор строк товаров — `pages/products` (на телефоне он меняет её шапку и закрывает меню панелью `PhoneBulkBar`); поиск и фильтры витрины тоже связывает страница, а сам выбор лежит в адресе.
- **Общая модель — в `entities`.** Корзина — `entities/cart` на Effector, глобальные сторы без `fork`: на сервере событий корзины нет, а `localStorage` читается после гидратации событием `cartMounted` из корневого маршрута. Тесты модели — через `fork()`. Шторка корзины (`widgets/cart-sheet`) рендерится один раз в `app/routes/__root.tsx` и открывается событием `cartOpened(поддомен)`. `features/order-via-whatsapp` зависит от корзины (`cartCleared`) и показывает «Отправлено» через свой стор `$sentOrder`.
- **Страницы собирает слой `app`.** Окно товара на компьютере (S8) — те же `widgets/product-view` с классами `lg:`; маршрут `app/routes/$product.tsx` рисует под окном каталог: `pages/catalog` не читает маршрут сама, а получает `search` и `onSearchChange` пропсами. Разбор адреса каталога (`validateCatalogSearch`, `toProductParams`) — в `entities/product`.
- **Телефон и компьютер.** Для логики — `useIsDesktop` из `@catalog/ui` (на сервере всегда «телефон»). Экраны товара в админке выбирают через него раскладку целиком: макеты там разные, а не одни и те же блоки с `lg:`.
- **Фичи с одинаковым выходом.** `useProductPhotos` (карточка: сразу на сервер, опрос, пока `processing`) и `useNewProductPhotos` (новый товар: `uploadIds()` для `createProduct`) отдают одинаковый `PhotoList`, его рисуют `PhotoStrip` и `PhotoPanel`; страницы товара связывают `features/product-photos` с `features/product-form`.
- **Кеш Query после сохранения** — функции сущностей: `applyShop` (правит в кеше и магазин, и его поля в `me` — по нему маршруты решают, пройден ли мастер; без перечитывания), `applyProduct`, `applyImport`, `invalidateProducts`.

### Где лежит общее для нескольких срезов
- Витрина: превью и события — `shared/api` (`preview.ts`, `track-event.ts`); адрес сайта и теги страницы — `shared/lib` (`site-origin.ts`, `page-head.ts`, `service-urls.ts`); заголовки собирают загрузчики (`pages/*/api/*-head.ts`); `sitemap.xml` и `robots.txt` — файлы маршрутов, сборка карты — `app/lib/sitemap.ts`.
- Админка: ошибки API (статус, код, ошибки полей) — `shared/api/api-error.ts`; проверки почты и пароля — `shared/lib/credentials.ts`; тексты ошибок форм — `shared/hooks/use-form-messages.ts`; общие куски форм — `shared/ui`; формы — `useAppForm` из `shared/ui/app-form` ([ADR 0003](adr/0003-forms-tanstack-form.md)), своих `useState` для значений и ошибок форм не заводим.
- Разделы меню админки — `widgets/app-shell/constants/nav-items.ts`: `match` — какие адреса относятся к разделу, `deskTo` — свой адрес на компьютере. Вложенный экран (на телефоне без шапки и меню) помечается в маршруте `staticData: { subScreen: true }` (тип — `app/router.tsx`).
- Картинки, нужные одному срезу, — в его сегменте `assets/`, импортируются как модули (`widgets/setup-preview/assets`).

## 2. Структура среза (feature / widget / entity / page)

```
<slice>/
├── model/       # бизнес-логика, ТОЛЬКО Effector-часть (сторы, события, эффекты, sample)
├── api/         # запросы к бэкенду среза ({name}.api.ts): обёртки над SDK и Query
├── ui/          # React-компоненты
├── lib/         # хелперы и чистые функции среза
├── hooks/       # React-хуки среза (обвязка UI, без бизнес-логики)
├── constants/   # константы среза
├── types/       # типы среза ({name}.types.ts)
└── index.ts     # ТОЛЬКО публичные экспорты среза
```

Создаём только нужные папки.

- **Модель держит только Effector-часть.** Константы, типы, классы и чистые функции выносятся: функции и классы в `lib/`, константы в `constants/`, типы в `types/`. В файле модели остаются импорты, сторы, события, эффекты и `sample`.
- **Запросы к бэкенду лежат в `api/`**, а не в `lib/`: `api/{name}.api.ts` и `api/index.ts` с реэкспортом. Клиент и типы ответов берём из `@catalog/contract` (сгенерированный SDK), сами `fetch` не пишем. Здесь — `queryOptions` / ключи TanStack Query, нужные срезу, и обёртки над сгенерированными хуками, если нужна доработка. Серверное состояние живёт в Query, не в Effector (ADR 0001).
- **Файлы типов называются `{name}.types.ts`**, чтобы не путать с одноимёнными файлами в `lib/` и `model/`. Реэкспорты всех типов среза — в `types/index.ts`. Типы, которые уже есть в контракте, заново не описываем.
- **Тесты лежат в папке `__tests__/` рядом с тестируемым кодом**: `lib/__tests__/format-price.test.ts`, `model/__tests__/cart.model.test.ts`. Имя файла: `{тестируемый файл}.test.ts`.

## 3. Именование и экспорты

- Файлы и папки — `kebab-case`. Файлы моделей: `{name}.model.ts` (`cart.model.ts`, `product-filters.model.ts`). Файлы api: `{name}.api.ts`.
- В каждой папке модуля (`model/`, `ui/`, `lib/`, компонент и т. д.) есть `index.ts` с реэкспортами.
- `index.ts` содержит **только реэкспорты**. Реализации компонентов и бизнес-логика в них не размещаются.
- Исключения: `index.ts` не нужен у папки `model/` без публичного API (модель подключается ради побочных эффектов, например модель экрана — её импортирует её же `ui`). В `shared/constants`, `shared/types` лежат независимые файлы, общий индекс там не заводим. Ничего не экспортируем «на всякий случай» — только то, что используется.
- Модели: `$$xModel` (объект с публичным API), сторы `$x`, события — глаголы или прошедшее время, эффекты `xFx`.
- Публичный API среза — только то, что экспортируется из его корневого `index.ts`. Внешние слои импортируют **только** через него (`@/features/add-to-cart`), без глубоких путей.
- Строки интерфейса — через Lingui, в `ui/` и `hooks/`; в `model/`, `lib/`, `constants/` — только ключи или данные.

## 4. Декомпозиция компонентов в `ui/`

Компоненты **никогда не лежат плоско**. Если главный компонент разбит на части, каждая часть в своей папке:

```
ui/
├── order-form.tsx                  # главный компонент, использует submit-order
├── index.ts                        # export { OrderForm } from "./order-form"
└── submit-order/
    ├── submit-order.tsx
    └── index.ts                    # реэкспорт submit-order.tsx
```

Вложенность рекурсивна: у декомпозированной части своя папка с тем же устройством. В `shared/ui` каждый компонент — в своей папке (`shared/ui/toast/toast.tsx` + `index.ts`).

## 5. Импорты внутри одного среза

- Внутри среза импортируем **по конкретному сегменту** (`lib`, `hooks`, `constants`, `types`, `model`, `api`), **не через корневой `index.ts` среза** — иначе циклические зависимости.
  - ✅ `@/features/add-to-cart/api`
  - ✅ `@/features/product-filters/model`
  - ❌ `@/features/add-to-cart`
- Между слоями — через публичный `index.ts` нижележащего среза.

## 6. Алиас

- Алиас один: `@/*` → `src/*` (`@/shared/lib`, `@/features/add-to-cart`). Относительные пути только внутри одной папки (`./order-form`).
- `shared/types`, `shared/constants` импортируются по файлу (`@/shared/constants/service`), остальные сегменты `shared` — через индекс (`@/shared/api`, `@/shared/lib`, `@/shared/ui`).
- Пакеты монорепо — по имени: `@catalog/ui`, `@catalog/contract`.

## 7. Состояние и данные (как FSD сочетается со стеком)

- **Серверные данные** (товары, магазин, фасеты) — TanStack Query; запросы и ключи в `api/` среза, предзагрузка — в `loader` маршрута (слой `app`).
- **Клиентская логика** (корзина, шторки) — Effector в `model/`; корзина — `entities/cart`, потому что нужна и карточке товара, и плашке, и шторке корзины.
- **Фильтры, категории, сортировка** — search params роутера, не Effector (ADR 0001, FR-V4). В срезе `product-filters` лежат разбор и сборка параметров (`lib/`) и UI.
- **SSR:** глобальных сторов на сервере нет — либо только клиент, либо `fork`-scope на запрос (ADR 0001).

## 8. Какие срезы есть (сверено с кодом 2026-12-29)

Ориентир, не жёсткая схема; новые срезы добавляем по ходу работы и обновляем таблицу. Что делают экраны и почему — [storefront.md](../04-design/storefront.md) и [admin.md](../04-design/admin.md).

### Витрина и лендинг (`apps/web`)

| Слой | Срезы |
|---|---|
| `entities` | `shop` (магазин, «открыто до…», график, ссылки WhatsApp/2ГИС, демо-магазин — `isDemoStorefront`), `category` (дерево, путь до категории), `product` (плитка в сетке, цена, выбор варианта, адрес товара, разбор адреса каталога), `cart` (позиции, хранение на устройстве, перепроверка, «Вернуть») |
| `features` | `product-search`, `product-filters`, `catalog-sort`, `add-to-cart`, `order-via-whatsapp` (и заявка в демо — `DemoOrder`), `ask-in-whatsapp` (ссылка на чат с готовым текстом, S9), `track-view` (просмотры, раз в сутки), `shop-draft` (правки из админки в превью) |
| `widgets` | `shop-header`, `about-shop-sheet`, `category-bar`, `catalog-grid`, `product-view`, `cart-pill`, `cart-sheet` |
| `pages` | `catalog`, `product`, `landing`, `not-found`, `error`, `shop-unavailable` |

### Админка (`apps/admin`)

| Слой | Срезы |
|---|---|
| `entities` | `session` (текущий аккаунт, `startSession` — кеш после входа), `shop` (магазин, аватар, статус, адрес витрины, `StorefrontLink`, токен превью, `publishBlockers`, график), `product` (списки, счётчики, миниатюра, подписи порядков), `attribute` (свойства, диапазон значений), `category` (дерево, порядок и перенос), `import` (импорт, итог, статусы) |
| `features` | вход: `register`, `login`, `logout`, `forgot-password`, `reset-password`, `change-password`, `resend-verification`; мастер: `setup-name`, `setup-address`, `setup-whatsapp`, `setup-logo`; витрина: `publish-shop`, `copy-link`, `storefront-preview`, `edit-shop-info`, `edit-stock-display`; товары: `product-search`, `product-form`, `product-photos`, `bulk-edit-products`, `toggle-product-visibility`, `import-wizard`; каталог: `manage-categories`, `manage-attributes` |
| `widgets` | `app-shell` (меню, шапка, «Ваша витрина», плашка входа «от имени»), `auth-layout` (экраны без меню), `setup-layout` (экран мастера), `setup-preview` (живое превью в мастере), `shop-settings-layout` (подменю «Магазина» на компьютере), `product-list` (список на телефоне, таблица на компьютере, выбор строк), `category-field` (выбор категории в товаре) |
| `pages` | `home`, `stats`, `account`; `products`, `product`, `new-product`, `quick-photos`, `import`, `import-history`; `shop`, `shop-info`, `shop-categories`, `shop-stock`; `setup`, `register`, `login`, `forgot-password`, `reset-password`, `verify-email`, `impersonate`; `not-found`, `error` |

### Суперадминка (`apps/staff`)

| Слой | Срезы |
|---|---|
| `entities` | `staff` (кто вошёл), `shop` (список магазинов, статус) |
| `features` | `staff-login`, `shop-actions` (заблокировать, разблокировать, войти «от имени») |
| `pages` | `login`, `shops`, `error` |

## 9. Проверка правил

Линтер (`pnpm lint`) проверяет направление импортов между слоями, запрет импортов между срезами одного слоя, запрет глубоких путей (снаружи только `index.ts` среза и сегментов `shared`; `shared/constants` и `shared/types` — по файлу) и импорт среза через его же корневой `index.ts` по алиасу. Инструмент — `eslint-plugin-boundaries`, настройка — [`eslint.fsd.js`](../../eslint.fsd.js) (задача T-100), подключается к `apps/web`, `apps/admin` и `apps/staff`.

Не проверяется (остаётся на ревью): импорт своего корня через `..`, структура среза (модель только Effector, `api/`, `__tests__/`, `{name}.types.ts`, `index.ts` только с реэкспортами), именование.

Новый слой или сегмент `shared` — правим `eslint.fsd.js` вместе с этим документом.
