# Продакшен-образы (T-602, docs/02-architecture/deploy.md). Цели:
#   api   — API и процесс фоновых задач (тот же образ, разная команда: dist/main.js и dist/worker.js);
#   web   — витрина и лендинг (TanStack Start, SSR, srvx);
#   caddy — Caddy с модулем DNS Cloudflare (wildcard-сертификат) и статикой админки и суперадминки.
# Адреса фронтов вшиваются при сборке (VITE_*): образ собирается под свой домен. Собирает GitHub Actions
# (.github/workflows/images.yml); локально: docker build --target api --build-arg VITE_ROOT_DOMAIN=localhost .

ARG NODE_IMAGE=node:22-bookworm-slim
ARG CADDY_VERSION=2.10

# ---------- сборка всего монорепо ----------
FROM ${NODE_IMAGE} AS build
WORKDIR /repo
RUN corepack enable
# Адреса фронтов — при сборке. Домен пустым быть не может: любой адрес стал бы «не найден»
ARG VITE_ROOT_DOMAIN=localhost
ARG VITE_DEMO_SHOP=""
ENV VITE_ROOT_DOMAIN=${VITE_ROOT_DOMAIN} VITE_DEMO_SHOP=${VITE_DEMO_SHOP} CI=true
COPY . .
RUN pnpm install --frozen-lockfile
# turbo сам запускает generate (контракт) и собирает зависимости приложений
RUN pnpm turbo run build --filter=@catalog/api --filter=@catalog/web --filter=@catalog/admin --filter=@catalog/staff
# Отдельные папки только с зависимостями для работы: в них нет devDependencies и исходников соседей
RUN pnpm --filter @catalog/api deploy --prod --legacy /out/api \
  && pnpm --filter @catalog/web deploy --prod --legacy /out/web

# ---------- API и процесс задач ----------
# Таймаут внутри проверки короче, чем у Docker: по своему Docker процесс проверки не завершает, и у зависшей службы они
# копятся (T-605)
FROM ${NODE_IMAGE} AS api
ENV NODE_ENV=production
LABEL app=catalog-online
# Раскладка как в репозитории: сид демо (`demo:publish`) берёт фото из design-assets/storefront в корне
WORKDIR /srv/app/apps/api
COPY --from=build --chown=node:node /out/api ./
COPY --from=build --chown=node:node /repo/design-assets/storefront /srv/app/design-assets/storefront
USER node
EXPOSE 3001
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.API_PORT||3001)+'/health',{signal:AbortSignal.timeout(2500)}).then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
CMD ["node", "dist/main.js"]
# Сборка (sha коммита) — метка в журнале ошибок (T-605); последним слоем, чтобы не сбрасывать кеш
ARG APP_VERSION=local
ENV APP_VERSION=${APP_VERSION}

# ---------- витрина и лендинг ----------
FROM ${NODE_IMAGE} AS web
ENV NODE_ENV=production PORT=3000
LABEL app=catalog-online
WORKDIR /srv/app/apps/web
COPY --from=build --chown=node:node /out/web ./
USER node
EXPOSE 3000
# robots.txt — SSR без похода в API: упал API — витрина не считается зависшей
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:3000/robots.txt',{signal:AbortSignal.timeout(2500)}).then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
CMD ["node", "serve.js"]

# ---------- Caddy: HTTPS, маршруты, статика админки и суперадминки ----------
FROM caddy:${CADDY_VERSION}-builder AS caddy-build
RUN xcaddy build --with github.com/caddy-dns/cloudflare@v0.2.4

FROM caddy:${CADDY_VERSION} AS caddy
LABEL app=catalog-online
# служебный адрес Caddy, наружу не открыт
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1:2019/config/
COPY --from=caddy-build /usr/bin/caddy /usr/bin/caddy
COPY infra/prod/Caddyfile /etc/caddy/Caddyfile
COPY --from=build /repo/apps/admin/dist /srv/admin
COPY --from=build /repo/apps/staff/dist /srv/staff
