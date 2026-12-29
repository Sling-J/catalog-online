#!/usr/bin/env sh
# Копия базы и файлов (T-604, docs/02-architecture/deploy.md): раз в сутки из cron, в хранилище BACKUP_S3_*.
#   db/db-<время UTC>.dump          — база целиком, 30 дней
#   files/public, files/private     — файлы хранилища как сейчас
#   files-deleted/<дата>/…          — удалённое и заменённое с прошлой копии, 30 дней
# Свежие дампы ещё и на сервере, в backups/ (3 дня): вернуть базу без скачивания. Получилось — сигнал
# HEARTBEAT_BACKUP_URL, нет — он же с /fail.
set -eu
cd "$(dirname "$0")"
. ./lib.sh
umask 077

KEEP_DAYS=30
KEEP_LOCAL_DAYS=3

trap 'code=$?; if [ "$code" -ne 0 ]; then echo "копия НЕ сделана" >&2; ping_monitor HEARTBEAT_BACKUP_URL /fail; fi' EXIT

bucket="$(env_value BACKUP_S3_BUCKET)"
[ -n "$bucket" ] || { echo "BACKUP_S3_BUCKET не задан" >&2; exit 1; }

rclone() {
  docker compose --progress quiet run --rm -T rclone "$@" </dev/null
}

today="$(date -u +%F)"
# числом: ГГГГММДД
oldest="$(date -u -d "$KEEP_DAYS days ago" +%Y%m%d)"
name="db-$(date -u +%Y-%m-%dT%H%M%SZ).dump"
mkdir -p backups

echo "→ база: $name"
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' >"backups/$name.part"
# дамп читается целиком? оборванный не должен считаться копией
docker compose exec -T postgres pg_restore -f /dev/null <"backups/$name.part"
mv "backups/$name.part" "backups/$name"
rclone copyto "/backups/$name" "dst:$bucket/db/$name"

# Ключи файлов не меняются (новая картинка — новый ключ), поэтому сравниваем только размер: без запроса на каждый файл.
# --metadata — вместе с Content-Type и Cache-Control
for kind in public private; do
  from="$(env_value "S3_$(echo "$kind" | tr '[:lower:]' '[:upper:]')_BUCKET")"
  echo "→ файлы: $from"
  rclone sync "src:$from" "dst:$bucket/files/$kind" --backup-dir "dst:$bucket/files-deleted/$today/$kind" \
    --size-only --metadata --fast-list --transfers 8
done

echo "→ уборка старше $KEEP_DAYS дней"
# по дате в имени, а не по времени файла: у удалённого сегодня фото время файла — день загрузки
for dump in $(rclone lsf "dst:$bucket/db"); do
  day="$(echo "$dump" | cut -c4-13 | tr -d -)"
  if [ "$day" -lt "$oldest" ]; then rclone deletefile "dst:$bucket/db/$dump"; fi
done
for dir in $(rclone lsf --dirs-only "dst:$bucket/files-deleted" 2>/dev/null || true); do
  if [ "$(echo "${dir%/}" | tr -d -)" -lt "$oldest" ]; then rclone purge "dst:$bucket/files-deleted/${dir%/}"; fi
done
find backups -name 'db-*.dump*' -mtime "+$((KEEP_LOCAL_DAYS - 1))" -delete

echo "копия готова: $name, $(wc -c <"backups/$name") байт"
ping_monitor HEARTBEAT_BACKUP_URL
