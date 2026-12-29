---
status: draft
owner: founder
updated: 2026-12-30
---

# Деплой и сервер

Как устроен продакшен и что делать руками. Решения — [ADR 0006](adr/0006-hosting.md) (хостинг) и [ADR 0007](adr/0007-deploy.md) (образы, адреса). Файлы — `Dockerfile` в корне, `infra/prod/`, `.github/workflows/images.yml`.

## Схема

```
браузер ──HTTPS──► Caddy (80, 443)
                    ├─ <домен>, <магазин>.<домен> ──► web:3000  (SSR витрины и лендинга) ──► api:3001 (внутренняя сеть)
                    ├─ app.<домен>                ──► статика админки   (в образе Caddy)
                    ├─ staff.<домен>              ──► статика суперадминки
                    └─ /v1/* на любом адресе      ──► api:3001
api, worker ──► postgres:5432 (внутренняя сеть), объектное хранилище ps.kz, SMTP
браузер ──► объектное хранилище: загрузка по подписанной ссылке, готовые фото — напрямую
```

- Сертификаты: Caddy сам получает и продлевает два — на `<домен>` и wildcard на `*.<домен>` (DNS-проверка через API Cloudflare).
- IP покупателя: Caddy пишет его в `X-Forwarded-For`, SSR витрины дописывает адрес Caddy, API верит только внутренней сети (`TRUST_PROXY=loopback, uniquelocal` — в `compose.yml`). Подробно — [api.md](api.md), «Ограничение частоты».

## Файлы

| Файл | Что |
|---|---|
| `Dockerfile` | Цели `api`, `web`, `caddy`. Адреса фронтов — аргументы сборки `VITE_ROOT_DOMAIN`, `VITE_DEMO_SHOP` |
| `.github/workflows/images.yml` | Сборка трёх образов и публикация в ghcr.io при push в `main` и вручную. Нужны переменные репозитория `ROOT_DOMAIN` (обязательно) и `DEMO_SHOP` |
| `infra/prod/compose.yml` | Сервисы caddy, web, api, worker, postgres; какие переменные видит каждый; лимиты памяти; тома `pgdata`, `caddy_data` |
| `infra/prod/Caddyfile` | Маршруты и сертификаты |
| `infra/prod/.env.example` | Все переменные продакшена с пояснениями |
| `infra/prod/deploy.sh` | Выкладка: образы → миграции → перезапуск → ожидание health check → уборка старых образов |
| `infra/prod/heal.sh` | Автоподъём зависших служб со снимком состояния и сигнал сторожу, раз в минуту |
| `infra/prod/backup.sh`, `restore.sh` | Копия базы и файлов, восстановление и его проверка |
| `infra/prod/crontab` | Расписание трёх скриптов на сервере |
| `infra/prod/journald.conf` | Срок и объём журнала сервера: логи всех служб |
| `infra/prod/lib.sh` | Общее для скриптов: чтение `.env`, сигнал сторожу |
| `infra/prod/compose.local.yml`, `local.env` | Проверка продакшен-сборки на своём компьютере |

## Первый запуск

Порядок: всё, кроме сервера, можно сделать заранее.

**1. Домен и DNS.**
- Купить домен `.kz` на ps.kz.
- Завести зону в Cloudflare (бесплатный тариф), в настройках домена на ps.kz указать NS-серверы Cloudflare.
- Записи: `A @ → IP сервера` и `A * → IP сервера`, обе **без проксирования** (серое облако, ADR 0006).
- Токен API Cloudflare: шаблон «Edit zone DNS», только эта зона → `CLOUDFLARE_API_TOKEN`.

**2. Хранилище (объектное хранилище ps.kz).**
- Два бакета: публичный (готовые фото, логотипы) и закрытый (исходники, файлы импорта). Публичному — анонимное чтение политикой в консоли ps.kz.
- Ключ доступа → `S3_ACCESS_KEY`, `S3_SECRET_KEY`; адрес и регион — из консоли; `S3_PUBLIC_URL` — адрес публичного бакета для браузера.
- CORS закрытого бакета (загрузка из админки) ставит команда из шага 6.
- Третий бакет — для копий: закрытый, в другом городе, архивного класса (ADR 0006), со **своим** ключом → `BACKUP_S3_*`.

**3. Образы.** В GitHub: Settings → Secrets and variables → Actions → Variables: `ROOT_DOMAIN=<домен>`, `DEMO_SHOP=aigerim-kids`. Запустить Actions → Images → Run workflow (дальше — сам на каждый push в `main`). Пока `ROOT_DOMAIN` не задан, сборка пропускается и при ручном запуске.

**4. Сервер** (Ubuntu 24.04, доступ по ключу SSH):
- пользователь без root с sudo, вход по паролю и root по SSH — выключить;
- фаервол: открыты 22, 80, 443 (`ufw allow OpenSSH`, `ufw allow 80,443/tcp`, `ufw allow 443/udp`, `ufw enable`);
- автообновления безопасности (`unattended-upgrades`);
- часовой пояс — UTC, по нему идёт расписание: `sudo timedatectl set-timezone UTC && sudo systemctl restart cron`;
- Docker Engine и плагин compose — по инструкции docs.docker.com для Ubuntu;
- вход в реестр: `sudo docker login ghcr.io` — логин GitHub и токен с правом `read:packages`.

Docker и все скрипты — от root, через `sudo`: так же их запускает cron, и файлы в `backups/` доступны только ему. Команды ниже и до конца документа — в `/opt/catalog`.

**5. Файлы на сервере:** папка, например `/opt/catalog`, в ней `compose.yml`, `crontab`, `journald.conf` и все скрипты `*.sh` (из `infra/prod/`, `chmod +x *.sh`) и `.env` по образцу `.env.example` (`chmod 600 .env`). Пароли и `APP_SECRET` — случайные: `openssl rand -hex 32` (не base64: знак `/` в пароле ломает `DATABASE_URL`). Пароль базы запоминается в томе при первом запуске: ошиблись — пока данных нет, `sudo docker compose down -v` и заново. Копию `.env` держать в менеджере паролей: в копиях базы его нет, а без него новый сервер не поднять.

Журнал — до первого запуска (раздел «Логи»):

```bash
sudo mkdir -p /etc/systemd/journald.conf.d && sudo cp journald.conf /etc/systemd/journald.conf.d/zz-catalog.conf && sudo systemctl restart systemd-journald
```

**6. Запуск** (в папке с `compose.yml`):

```bash
sudo ./deploy.sh
```

```bash
sudo docker compose run --rm api node dist/core/storage/setup/run.js
```

```bash
sudo docker compose run --rm api node dist/core/db/seed/demo-publish.run.js
```

```bash
sudo docker compose run --rm -it api node dist/modules/staff/create-staff.run.js <почта>
```

Это выкладка (миграции и запуск), хранилища и их CORS, демо-магазин для лендинга, сотрудник суперадминки (пароль спросит).

**7. Расписание и мониторинг:** завести сторожей и журнал ошибок (раздел «Мониторинг»), вписать адреса в `.env`, затем

```bash
sudo cp crontab /etc/cron.d/catalog
```

Скрипты читают `.env` при каждом запуске, а службы — только при создании: после `SENTRY_DSN` — `sudo docker compose up -d`. В `crontab` путь `/opt/catalog` — папка другая, поправить. Сразу сделать первую копию и проверить её: `sudo ./backup.sh`, `sudo ./restore.sh check`.

**8. Проверить:** `https://<домен>` (лендинг), `https://aigerim-kids.<домен>` (демо), `https://app.<домен>` (регистрация, вход, загрузка фото), `https://staff.<домен>`. Автоподъём: заморозить процесс — `sudo docker compose exec worker sh -c 'kill -STOP $(cat /proc/1/task/1/children)'` — через ~7 минут служба должна подняться сама и прийти сообщение; `sudo reboot` — всё поднимается без рук.

## Выкладка и откат

Push в `main` запускает CI и Images **независимо друг от друга**: образы с тегом sha собираются, даже если CI упал. Поэтому перед выкладкой убедиться, что оба зелёные. На сервере:

```bash
sudo ./deploy.sh
```

Откат — на прежнюю сборку:

```bash
sudo ./deploy.sh <sha прежнего коммита>
```

Выложенный тег скрипт запоминает в `.env` (`IMAGE_TAG`). `deploy.sh` без аргумента всегда берёт последнюю сборку `main`.

`deploy.sh` обновляет только образы. Изменились файлы в `infra/prod/` — перед выкладкой скопировать их на сервер (Git Bash, из корня репозитория), а `crontab` и `journald.conf` ещё и поставить на место (шаги 5 и 7):

```bash
tar -C infra/prod -cf - compose.yml crontab journald.conf {deploy,heal,backup,restore,lib}.sh | ssh <сервер> 'cat > catalog.tar'
```

```bash
sudo tar -C /opt/catalog --no-same-owner -xf ~/catalog.tar && sudo chmod +x /opt/catalog/*.sh
```

Миграции применяются перед перезапуском, поэтому изменения базы должны работать и со старым кодом (ADR 0007, «Последствия»). Логи — раздел «Логи», база — `docker compose exec postgres psql -U catalog catalog`.

## Автоподъём

| Что случилось | Кто поднимает |
|---|---|
| Процесс упал, не хватило памяти | Docker (`restart: always`) |
| Перезагрузился сервер | Docker при старте системы; остановленное руками (`docker compose stop`) тоже поднимется |
| Процесс завис, но не упал | `heal.sh`: Docker помечает контейнер `unhealthy`, но сам его не перезапускает |
| Служба перезапускается во время запроса | Caddy держит запрос до 30 с и повторяет (`lb_try_duration`) |

- Health check есть у всех служб. `api` — `/health` (видит базу); `web` — `/robots.txt` (без похода в API); `caddy` — служебный адрес; `worker` — отметка, которую раз в минуту ставит задача через саму очередь (`core/health/worker-alive`): стоит очередь — отметка стареет.
- `/health` снаружи — без ожидания: во время выкладки он несколько секунд отвечает 502, покупатели при этом ждут, а не видят ошибку.
- За сколько поднимается зависшее: `api` и `web` — 1–2 минуты, база — 2–3, `worker` — около 7.
- Зависла база — `heal.sh` сначала поднимает её, остальных не трогает. После запуска базе дают до 10 минут на восстановление (сбой питания) и не перезапускают.
- Почему скрипт на сервере, а не готовый контейнер вроде autoheal: тому нужен доступ к сокету Docker, то есть права root на сервер у чужого образа.

## Логи

Логи всех служб и скриптов — в журнале сервера (journald), а не в файлах Docker: те удаляются вместе с контейнером при каждой выкладке. Хранятся 30 дней, но не больше 2 ГБ; перезагрузку переживают. Умер диск — логов нет.

| Что нужно | Команда |
|---|---|
| Следить сейчас | `docker compose logs -f api worker` (только текущие контейнеры) |
| Все службы за время, когда сломалось | `journalctl -u docker --since "2027-01-10 14:00" --until "2027-01-10 14:15" -o cat` |
| Одна служба, и до выкладки тоже | `journalctl -t catalog-api-1 --since today -o cat` |
| Только ошибки API, задач и витрины | `journalctl -u docker -o cat --grep '"level":50'` |
| Почему `heal.sh` перезапустил службу | `journalctl -t catalog` — снимок перед перезапуском |
| Не хватило памяти | `journalctl -k --grep 'out of memory'` |

- Снимок `heal.sh`: последние проверки здоровья, CPU и память, состояние процессов, запросы к базе дольше 5 с и кто кого ждёт, место на диске. STAT `R` и CPU около 100 % — бесконечный цикл; `D` — ждёт диск; `S` без CPU — ждёт базу или сеть.
- Ошибка API: по `req.id` видны и запрос, и сама ошибка; тот же номер — в заголовке ответа `X-Request-Id`.
- Витрина пишет строку на запрос и ошибки SSR (`logServerError` из `@/shared/lib` в `onError` маршрута): сам роутер об ошибке загрузчика молчит.
- В логах нет cookie, заголовков входа и токенов из адресов (`core/logging/log-request`, `apps/web/serve.js`). IP покупателей есть — поэтому срок ограничен.

## Копии и восстановление

`backup.sh` раз в сутки (03:30 по Алматы) кладёт в бакет копий дамп базы и файлы обоих бакетов; удалённые файлы и дампы хранятся 30 дней, последние 3 дампа — ещё и на сервере в `backups/`. `restore.sh check` раз в неделю разворачивает последнюю копию во временную базу. Потерять можно изменения не больше чем за сутки (NFR-8).

Команды, через `sudo`:

| Команда | Что делает |
|---|---|
| `./backup.sh` | копия сейчас |
| `./restore.sh list` | какие копии есть |
| `./restore.sh check` | разворачивается ли последняя копия |
| `./restore.sh db latest` | заменить рабочую базу копией. Копия разворачивается рядом, пока сайт работает; сорвалось — рабочая база не тронута. Прежняя остаётся под именем `catalog_before_…` |
| `./restore.sh back catalog_before_…` | вернуть прежнюю базу |
| `./restore.sh files` | вернуть файлы, которых нет в хранилище |
| `./restore.sh files 2027-01-09` | то же и файлы, удалённые после копии этого дня: база вернула товары — нужны и их фото |

**Сервер умер целиком:** новый VPS → шаги 4–5 первого запуска (`.env` — из менеджера паролей) → `sudo docker compose up -d --wait postgres` → `sudo ./restore.sh db latest` → записи DNS на новый IP → шаг 7. Пропали и бакеты — до базы создать их заново (шаг 2) и поставить CORS (вторая команда шага 6), затем `sudo ./restore.sh files`.

## Мониторинг

| Что ловит | Чем | Настройка |
|---|---|---|
| Сайт не открывается снаружи (сервер, сеть, сертификат, API, база) | внешняя проверка `https://<домен>/health` и `https://aigerim-kids.<домен>` | адреса — в кабинете сервиса |
| Служба зависла и перезапущена, диск занят на 85 %, службы не поднимаются | сторож: `heal.sh` шлёт сигнал раз в минуту, тревога — когда его нет 5 минут | `HEARTBEAT_SERVER_URL` |
| Копия не сделана или не разворачивается | сторож: сигнал раз в сутки, запас 2 часа | `HEARTBEAT_BACKUP_URL` |
| Неожиданные ошибки API и фоновых задач (повторы кончились) | журнал ошибок Sentry (`core/error-log`) | `SENTRY_DSN` |

- В Sentry одна и та же ошибка уходит не чаще раза в час, всего — не больше 80 за сутки с процесса: месячный лимит не кончится за одну аварию. Полный список — в логах.
- Персональные данные в Sentry не уходят: без запроса, адреса с параметрами, пользователя и значений SQL; почты, IP и телефоны в тексте ошибки маскируются (`scrubEvent`, ADR 0006).
- Рекомендация по сервисам (решение основателя — [open-questions.md](../open-questions.md)): сторожа — Healthchecks.io, внешняя проверка — UptimeRobot, журнал — облачный Sentry.

## Проверка без сервера

Продакшен-сборка целиком на своём компьютере: Caddy со своими сертификатами на 8443, хранилище — SeaweedFS разработки (`docker compose up -d` в корне). Из корня репозитория:

```bash
docker build --target api -t catalog-local-api --build-arg VITE_ROOT_DOMAIN=localhost .
```

```bash
docker build --target web -t catalog-local-web --build-arg VITE_ROOT_DOMAIN=localhost .
```

```bash
docker build --target caddy -t catalog-local-caddy --build-arg VITE_ROOT_DOMAIN=localhost .
```

```bash
docker compose -f infra/prod/compose.yml -f infra/prod/compose.local.yml --env-file infra/prod/local.env up -d
```

Миграции и демо-данные — `docker compose … run --rm api node dist/core/db/migrate.run.js` и `… dist/core/db/seed/run.js` (с теми же `-f` и `--env-file`). Адреса: `https://localhost:8443`, `https://aigerim-kids.localhost:8443`, `https://app.localhost:8443`; сертификат Caddy браузер не знает — предупреждение ожидаемо. Убрать — `… down -v`.

Скрипты — там же, из `infra/prod` в Git Bash (бакет `catalog-backup` создать заранее). `deploy.sh` у себя не запускать: он скачивает образы из реестра.

```bash
MSYS_NO_PATHCONV=1 COMPOSE_FILE="compose.yml;compose.local.yml" COMPOSE_ENV_FILES=local.env ./backup.sh
```

## Чего ещё нет
- Метрики: время ответа, длина очередей, event loop, пул базы — остаток T-605.
- Журнал ошибок Sentry — только API и фоновые задачи. Ошибки SSR витрины — в логе сервера, ошибки в браузере покупателя не видны нигде.
- Точка восстановления — раз в сутки; непрерывной копии (WAL) нет.
- Почта (SMTP, SPF, DKIM) — T-603; без `SMTP_URL` письма только в логе процесса задач.
- Выкладка запускается руками на сервере (`deploy.sh`), не из CI.
- Заголовок `Content-Security-Policy: frame-ancestors` для витрины: в `Caddyfile` его нет. Превью в админке работает и без него, но встроить витрину в iframe может любой сайт ([storefront.md](../04-design/storefront.md), «Превью из админки»).
