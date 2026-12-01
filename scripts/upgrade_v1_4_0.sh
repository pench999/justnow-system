#!/bin/sh
# Run from the checkout being upgraded. Does not initialize or drop databases.
set -eu

cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
mode=${1:---check}
case "$mode" in
  --check|--apply) ;;
  *) echo 'Usage: sh scripts/upgrade_v1_4_0.sh [--check|--apply]' >&2; exit 2 ;;
esac

if docker compose version >/dev/null 2>&1; then
  compose() { docker compose "$@"; }
elif command -v docker-compose >/dev/null 2>&1 && docker-compose version >/dev/null 2>&1; then
  compose() { docker-compose "$@"; }
else
  echo 'Docker Compose is required (docker compose or docker-compose).' >&2
  exit 1
fi

db_query() {
  compose exec -T db sh -c '
    export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"
    exec mysql --batch --skip-column-names -uroot "$MYSQL_DATABASE"
  '
}

if [ "$mode" = --apply ]; then
  containers=$(compose ps -q app web)
  for container in $containers; do
    running=$(docker inspect --format '{{.State.Running}}' "$container")
    if [ "$running" != false ]; then
      echo 'Stop app and web and take a backup before applying migrations.' >&2
      exit 1
    fi
  done
  for migration in \
    add_host_location_column.sql \
    create_rack_group_labels_table.sql \
    add_ip_scope_columns.sql \
    create_host_images_table.sql \
    create_host_credentials_tables.sql
  do
    echo "Applying $migration"
    db_query < "scripts/instant/$migration"
  done
fi

counts=$(db_query <<'SQL'
SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND
 ((TABLE_NAME='hosts' AND COLUMN_NAME='location') OR
  (TABLE_NAME IN ('ipsegments','ipaddresses') AND COLUMN_NAME='scope'));
SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA=DATABASE() AND
 TABLE_NAME IN ('rack_group_labels','host_images','host_credentials','credential_access_log');
SELECT COUNT(DISTINCT TABLE_NAME,INDEX_NAME) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=DATABASE() AND
 ((TABLE_NAME='ipsegments' AND INDEX_NAME='ipsegments_scope_address_idx') OR
  (TABLE_NAME='ipaddresses' AND INDEX_NAME='ipaddresses_scope_address_idx'));
SQL
)
expected=$(printf '3\n4\n2')
if [ "$counts" != "$expected" ]; then
  printf 'v1.4.0 schema is incomplete. Expected column/table/index counts: 3/4/2; got:\n%s\n' "$counts" >&2
  exit 1
fi
echo 'v1.4.0 schema check passed (columns, tables, scope indexes).'
