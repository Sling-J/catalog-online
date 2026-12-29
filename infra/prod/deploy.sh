#!/usr/bin/env sh
# Выкладка на сервере (T-602, docs/02-architecture/deploy.md): скачать образы, применить миграции, перезапустить,
# дождаться health check всех служб (не поднялись — код 1), убрать старые образы.
#   ./deploy.sh            — последняя сборка main (latest)
#   ./deploy.sh <sha>      — конкретная сборка (откат — тем же способом, на прежний sha)
# Удалось — тег запоминается в .env: иначе после отката любой `docker compose up` вернул бы сломанную сборку.
# Запускать из папки с compose.yml и .env.
set -eu
cd "$(dirname "$0")"

. ./lib.sh

export IMAGE_TAG="${1:-latest}"
case "$IMAGE_TAG" in
  *[!A-Za-z0-9._-]*) echo "неверный тег: $IMAGE_TAG" >&2; exit 1 ;;
esac

echo "→ образы $IMAGE_TAG"
docker compose pull caddy web api worker

echo "→ миграции"
docker compose run --rm api node dist/core/db/migrate.run.js

echo "→ перезапуск"
docker compose up -d --remove-orphans --wait --wait-timeout 180
if grep -q '^IMAGE_TAG=' "$ENV"; then
  sed -i "s/^IMAGE_TAG=.*/IMAGE_TAG=$IMAGE_TAG/" "$ENV"
else
  echo "IMAGE_TAG=$IMAGE_TAG" >>"$ENV"
fi

# Каждая выкладка — ещё ~1 ГБ образов; без уборки диск кончится и встанет база. Неделю держим для быстрого отката,
# более старые откат скачает из реестра
echo "→ уборка образов старше недели"
docker image prune -af --filter label=app=catalog-online --filter until=168h

docker compose ps
