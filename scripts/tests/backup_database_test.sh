#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temp_dir=$(mktemp -d)
trap 'rm -rf -- "$temp_dir"' EXIT
mkdir -p "$temp_dir/bin" "$temp_dir/project/scripts"
cp "$root/scripts/backup_database.sh" "$temp_dir/project/scripts/"
cp "$root/scripts/tests/fixtures/backup_compose_stub.sh" "$temp_dir/bin/docker"
cp "$root/scripts/tests/fixtures/backup_compose_stub.sh" "$temp_dir/bin/docker-compose"
chmod +x "$temp_dir/bin/"*
export PATH="$temp_dir/bin:$PATH"
export BACKUP_TEST_LOG="$temp_dir/commands.log"
script="$temp_dir/project/scripts/backup_database.sh"
cd /
for BACKUP_TEST_COMPOSE in v1 v2; do
  export BACKUP_TEST_COMPOSE
  dest="$temp_dir/$BACKUP_TEST_COMPOSE"
  mkdir -m 700 "$dest"
  printf 'old' > "$dest/justnow-db-old.sql.gz"
  touch -d '40 days ago' "$dest/justnow-db-old.sql.gz"
  printf 'preserve' > "$dest/unrelated.sql.gz"
  touch -d '40 days ago' "$dest/unrelated.sql.gz"
  bash "$script" --backup-dir "$dest" --keep-days 30 > /dev/null
  [[ ! -e "$dest/justnow-db-old.sql.gz" && -f "$dest/unrelated.sql.gz" ]]
  mapfile -t backups < <(find "$dest" -maxdepth 1 -name 'justnow-db-*.sql.gz')
  [[ ${#backups[@]} == 1 && $(stat -c %a "${backups[0]}") == 600 ]]
  gzip -t "${backups[0]}"
  (cd "$dest"; sha256sum -c "${backups[0]}.sha256" > /dev/null)
  grep -q "cwd=$temp_dir/project" "$BACKUP_TEST_LOG"
  printf 'keep on failure' > "$dest/justnow-db-failure-sentinel.sql.gz"
  touch -d '40 days ago' "$dest/justnow-db-failure-sentinel.sql.gz"
  for BACKUP_TEST_DUMP in fail empty; do
    if BACKUP_TEST_DUMP=$BACKUP_TEST_DUMP bash "$script" --backup-dir "$dest" > /dev/null 2>&1; then exit 1; fi
    [[ -f "$dest/justnow-db-failure-sentinel.sql.gz" ]]
    [[ $(find "$dest" -maxdepth 1 -name 'justnow-db-*.sql.gz' | wc -l) == 2 ]]
    [[ $(find "$dest" -maxdepth 1 -name '.justnow-db-work.*' | wc -l) == 0 ]]
  done
  bash "$script" --backup-dir "$dest" --keep-days 0 > /dev/null
  [[ -f "$dest/justnow-db-failure-sentinel.sql.gz" ]]
  exec 8> "$dest/.justnow-db-backup.lock"
  flock 8
  status=0
  bash "$script" --backup-dir "$dest" > /dev/null 2>&1 || status=$?
  [[ $status == 75 ]]
  flock -u 8
  exec 8>&-
  echo "$BACKUP_TEST_COMPOSE: backup, checksum, permissions, retention, failures, cleanup and lock passed"
done
mkdir -m 755 "$temp_dir/public"
if bash "$script" --backup-dir "$temp_dir/public" > /dev/null 2>&1; then exit 1; fi
if bash "$script" --keep-days invalid > /dev/null 2>&1; then exit 1; fi
echo 'Unsafe directory permissions and invalid arguments are rejected.'
