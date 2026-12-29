#!/usr/bin/env sh
# Автоподъём (T-605, docs/02-architecture/deploy.md): раз в минуту из cron. Упавший контейнер Docker поднимает сам
# (restart), зависший — нет, он только помечается unhealthy: такой перезапускаем здесь.
# Всё в порядке — сигнал HEARTBEAT_SERVER_URL; перезапустили или кончается диск — тот же адрес с /fail.
# Перед перезапуском — снимок состояния в журнал: после него причину зависания уже не увидеть.
# Сервис стартует или пропал — молчим: сторож сам поднимет тревогу, когда сигналов не будет несколько минут.
set -eu
cd "$(dirname "$0")"
. ./lib.sh

DISK_LIMIT=85

# Каждая команда — не дольше 10 с и без права уронить скрипт: главное — перезапустить
try() {
  timeout 10 "$@" 2>&1 || echo "(нет ответа: $1 $2)"
}

# Что видно по снимку: STAT R и CPU ~100% — бесконечный цикл, D — ждёт диск, S без CPU — ждёт базу или сеть
snapshot() {
  id="$(docker compose ps -q "$1")"
  echo "--- снимок $1"
  try docker inspect "$id" --format 'запущен {{.State.StartedAt}}, перезапусков Docker {{.RestartCount}}, сборка {{.Config.Image}}
{{range .State.Health.Log}}проверка {{.Start}}: код {{.ExitCode}} {{.Output}}
{{end}}'
  try docker stats --no-stream --format 'CPU {{.CPUPerc}}, память {{.MemUsage}}, процессов {{.PIDs}}' "$id"
  try docker top "$id" -o pid,stat,wchan:24,pcpu,rss,etime,args
}

# Запросы к базе дольше 5 с и кто кого ждёт; значений в тексте нет — запросы параметризованы
snapshot_queries() {
  echo "--- долгие запросы к базе"
  try docker compose exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -F " | " -c "
    select pid, state, wait_event_type, wait_event, pg_blocking_pids(pid), now() - xact_start, left(query, 200)
    from pg_stat_activity
    where pid <> pg_backend_pid() and xact_start < now() - interval \$\$5 seconds\$\$
    order by xact_start limit 20"'
}

status="$(docker compose ps --format '{{.Service}} {{.State}} {{.Health}}')"

unhealthy="$(echo "$status" | awk '$3 == "unhealthy" { print $1 }')"
if [ -n "$unhealthy" ]; then
  # зависла база — сначала она: остальные «больны» из-за неё
  if echo "$unhealthy" | grep -qx postgres; then unhealthy=postgres; fi
  # список через перенос строки — без кавычек намеренно
  # shellcheck disable=SC2086
  echo "перезапуск зависших:" $unhealthy
  for service in $unhealthy; do snapshot "$service"; done
  snapshot_queries
  echo "--- сервер"
  try df -h .
  try free -m
  # shellcheck disable=SC2086
  docker compose restart $unhealthy
  ping_monitor HEARTBEAT_SERVER_URL /fail
  exit 0
fi

disk="$(df -P . | awk 'NR == 2 { sub("%", "", $5); print $5 }')"
if [ "$disk" -ge "$DISK_LIMIT" ]; then
  echo "диск занят на $disk%"
  ping_monitor HEARTBEAT_SERVER_URL /fail
  exit 0
fi

for service in $(docker compose config --services); do
  if ! echo "$status" | grep -qx "$service running healthy"; then
    echo "$service не готов"
    exit 0
  fi
done
ping_monitor HEARTBEAT_SERVER_URL
