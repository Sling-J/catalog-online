# Общее для deploy.sh, heal.sh, backup.sh и restore.sh (подключается через `.`). Папка с compose.yml — текущая.
ENV="${COMPOSE_ENV_FILES:-.env}"

# Значение переменной из .env. Не `. .env`: в значениях бывают пробелы и скобки (CADDY_TLS)
env_value() {
  sed -n "s/^$1=//p" "$ENV" | tail -n 1 | tr -d '\r'
}

# Сигнал сторожу (T-605): ping <переменная с адресом> [/fail]. Нет адреса или сети — не повод останавливаться
ping_monitor() {
  url="$(env_value "$1")"
  [ -n "$url" ] || return 0
  curl -fsS -m 10 --retry 2 "$url${2:-}" >/dev/null || echo "сигнал $1 не отправлен" >&2
}
