#!/usr/bin/env sh
# Восстановление из копии (T-604, docs/02-architecture/deploy.md).
#   ./restore.sh list               — какие копии базы есть
#   ./restore.sh check [имя]        — проверить копию: развернуть во временную базу и посчитать строки (раз в неделю из cron)
#   ./restore.sh db <имя|latest>    — ЗАМЕНИТЬ рабочую базу копией (спросит подтверждение)
#   ./restore.sh back <база>        — вернуть базу, которую заменила команда db (её имя она печатает)
#   ./restore.sh files [ГГГГ-ММ-ДД] — вернуть в хранилище файлы, которых в нём нет (ничего не удаляет); с датой копии —
#                                     и те, что удалили после неё
set -eu
cd "$(dirname "$0")"
. ./lib.sh
umask 077

CHECK_DB=catalog_restore_check
bucket="$(env_value BACKUP_S3_BUCKET)"
[ -n "$bucket" ] || { echo "BACKUP_S3_BUCKET не задан" >&2; exit 1; }

rclone() {
  docker compose --progress quiet run --rm -T rclone "$@" </dev/null
}

# psql суперпользователем базы; $1 — база, дальше — аргументы
db() {
  target="$1"
  shift
  docker compose exec -T postgres sh -c 'db="$1"; shift; exec psql -U "$POSTGRES_USER" -d "$db" -v ON_ERROR_STOP=1 -qAt "$@"' sh "$target" "$@" </dev/null
}

# скачать копию в backups/ (если её там нет) и напечатать имя
fetch() {
  dump="${1:-latest}"
  if [ "$dump" = latest ]; then dump="$(rclone lsf "dst:$bucket/db" | sort | tail -n 1)"; fi
  [ -n "$dump" ] || { echo "копий нет" >&2; exit 1; }
  mkdir -p backups
  [ -f "backups/$dump" ] || rclone copyto "dst:$bucket/db/$dump" "/backups/$dump" >&2
  echo "$dump"
}

# развернуть дамп $2 в пустую базу $1
load() {
  docker compose exec -T postgres sh -c 'exec pg_restore -U "$POSTGRES_USER" -d "$1" --no-owner --exit-on-error' sh "$1" <"backups/$2"
}

name="$(env_value POSTGRES_DB)"

confirm() {
  printf 'Для подтверждения введите имя базы: '
  read -r answer
  [ "$answer" = "$name" ] || { echo "отменено"; exit 1; }
}

# База $1 становится рабочей, а прежняя рабочая — $2: не удаляется, есть куда вернуться.
# Оба переименования — в одной транзакции: либо замена целиком, либо всё как было
swap() {
  docker compose stop web api worker
  if ! {
    db postgres -c "select pg_terminate_backend(pid) from pg_stat_activity where datname in ('$name', '$1')" >/dev/null &&
      db postgres -c "alter database \"$name\" rename to \"$2\"; alter database \"$1\" rename to \"$name\""
  }; then
    docker compose up -d --wait
    return 1
  fi
  trap - EXIT
  echo "база заменена. Прежняя — $2. Вернуть её: ./restore.sh back $2"
  echo "Всё проверено — удалить: docker compose exec postgres sh -c 'dropdb -U \"\$POSTGRES_USER\" $2'"
  docker compose up -d --wait
}

case "${1:-}" in
  list)
    rclone lsl "dst:$bucket/db"
    ;;

  check)
    trap 'code=$?; rm -f backups/check.dump; db postgres -c "drop database if exists $CHECK_DB" || true; if [ "$code" -ne 0 ]; then echo "копия НЕ восстанавливается" >&2; ping_monitor HEARTBEAT_BACKUP_URL /fail; fi' EXIT
    # проверяем то, что лежит в хранилище, а не локальный файл с тем же именем
    dump="${2:-$(rclone lsf "dst:$bucket/db" | sort | tail -n 1)}"
    [ -n "$dump" ] || { echo "копий нет" >&2; exit 1; }
    mkdir -p backups
    rclone copyto "dst:$bucket/db/$dump" "/backups/check.dump" --ignore-times
    db postgres -c "drop database if exists $CHECK_DB"
    db postgres -c "create database $CHECK_DB"
    load "$CHECK_DB" check.dump
    accounts="$(db "$CHECK_DB" -c 'select count(*) from accounts')"
    counts="$(db "$CHECK_DB" -c "select 'магазинов ' || (select count(*) from shops) || ', товаров ' || (select count(*) from products)")"
    [ "$accounts" -gt 0 ] || { echo "в копии нет ни одного аккаунта" >&2; exit 1; }
    echo "копия $dump восстанавливается: $counts, аккаунтов $accounts"
    ;;

  db)
    [ -n "${2:-}" ] || { echo "какую копию? ./restore.sh list" >&2; exit 1; }
    dump="$(fetch "$2")"
    [ -r "backups/$dump" ] || { echo "backups/$dump не читается: запускайте через sudo" >&2; exit 1; }
    stamp="$(date -u +%Y%m%d%H%M%S)"
    old="${name}_before_$stamp"
    new="${name}_new_$stamp"
    echo "Рабочая база $name будет ЗАМЕНЕНА копией $dump. Пока копия разворачивается, сайт работает; на замену — меньше минуты."
    confirm
    # Сначала всё, что может сорваться, — в стороне от рабочей базы: сорвалось — она не тронута и сайт работает
    trap 'code=$?; if [ "$code" -ne 0 ]; then echo "НЕ восстановлено, рабочая база прежняя" >&2; db postgres -c "drop database if exists \"$new\"" || true; fi' EXIT
    db postgres -c "create database \"$new\""
    load "$new" "$dump"
    # копия может быть старше кода
    url="$(env_value DATABASE_URL)"
    DATABASE_URL="${url%/*}/$new" docker compose run --rm -T api node dist/core/db/migrate.run.js </dev/null
    swap "$new" "$old"
    echo "готово. Удалённые после копии фото: ./restore.sh files $(echo "$dump" | cut -c4-13)"
    ;;

  back)
    old="${2:-}"
    [ -n "$old" ] || { echo "какую базу? список:" >&2; db postgres -c "select datname from pg_database where datname like '${name}\\_%'" >&2; exit 1; }
    echo "Рабочая база $name будет ЗАМЕНЕНА базой $old."
    confirm
    swap "$old" "${name}_before_$(date -u +%Y%m%d%H%M%S)"
    ;;

  files)
    since="${2:-}"
    case "$since" in
      '' | [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
      *) echo "дата — ГГГГ-ММ-ДД" >&2; exit 1 ;;
    esac
    for kind in public private; do
      to="$(env_value "S3_$(echo "$kind" | tr '[:lower:]' '[:upper:]')_BUCKET")"
      echo "→ $to"
      rclone copy "dst:$bucket/files/$kind" "src:$to" --size-only --metadata --fast-list --transfers 8
      [ -n "$since" ] || continue
      for dir in $(rclone lsf --dirs-only "dst:$bucket/files-deleted"); do
        day="${dir%/}"
        [ "$(echo "$day" | tr -d -)" -ge "$(echo "$since" | tr -d -)" ] || continue
        # в этот день из этого хранилища могло ничего не удалиться
        [ -n "$(rclone lsf "dst:$bucket/files-deleted/$day/$kind" 2>/dev/null || true)" ] || continue
        echo "  удалённые к $day"
        rclone copy "dst:$bucket/files-deleted/$day/$kind" "src:$to" --ignore-existing --metadata --transfers 8
      done
    done
    ;;

  *)
    sed -n '2,8p' "$0"
    exit 1
    ;;
esac
