#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  printf '%s\n' 'Usage: bash scripts/backup_database.sh [--backup-dir DIR] [--keep-days N]' \
    'Default: /var/backups/justnow-system; retain 30 days. Use --keep-days 0 to disable pruning.'
}

backup_dir=/var/backups/justnow-system
keep_days=30
while (( $# )); do
  case "$1" in
    --backup-dir|--keep-days)
      option=$1
      (( $# >= 2 )) || { usage >&2; exit 2; }
      if [[ $option == --backup-dir ]]; then backup_dir=$2; else keep_days=$2; fi
      shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
[[ $keep_days =~ ^(0|[1-9][0-9]{0,4})$ ]] || { echo 'Invalid --keep-days (0..99999).' >&2; exit 2; }
[[ -n $backup_dir ]] || { echo 'Empty backup directory.' >&2; exit 2; }

cd "$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if docker compose version >/dev/null 2>&1; then
  compose() { docker compose "$@"; }
elif command -v docker-compose >/dev/null 2>&1 && docker-compose version >/dev/null 2>&1; then
  compose() { docker-compose "$@"; }
else
  echo 'Docker Compose is required (docker compose or docker-compose).' >&2
  exit 1
fi
for required in gzip sha256sum flock find stat mktemp; do
  command -v "$required" >/dev/null || { echo "Missing command: $required" >&2; exit 1; }
done
mkdir -p -m 700 -- "$backup_dir"
backup_dir=$(cd -- "$backup_dir" && pwd -P)
permissions=$(stat -c %a -- "$backup_dir")
(( (8#$permissions & 077) == 0 )) || { echo 'Backup directory must not allow group/other access (use mode 700).' >&2; exit 1; }
exec 9> "$backup_dir/.justnow-db-backup.lock"
flock -n 9 || { echo 'Another DB backup is running.' >&2; exit 75; }

work_dir=$(mktemp -d "$backup_dir/.justnow-db-work.XXXXXX")
cleanup() {
  rm -f -- "$work_dir/dump.sql.gz" "$work_dir/checksum" "$work_dir/expired"
  rmdir -- "$work_dir" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
name="justnow-db-$(date -u +%Y%m%dT%H%M%SZ)-${work_dir##*.}.sql.gz"

# pipefail prevents a failed mysqldump from being accepted as a valid gzip file.
compose exec -T db sh -c '
  : "${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD is required}"
  : "${MYSQL_DATABASE:?MYSQL_DATABASE is required}"
  export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"
  exec mysqldump -uroot --single-transaction --routines --events --triggers --hex-blob --no-tablespaces "$MYSQL_DATABASE"
' | gzip -c > "$work_dir/dump.sql.gz"
bytes=$(gzip -cd -- "$work_dir/dump.sql.gz" | wc -c)
(( bytes > 0 )) || { echo 'Empty SQL dump; backup was not published.' >&2; exit 1; }
hash=$(sha256sum "$work_dir/dump.sql.gz")
printf '%s  %s\n' "${hash%% *}" "$name" > "$work_dir/checksum"
mv -- "$work_dir/dump.sql.gz" "$backup_dir/$name"
mv -- "$work_dir/checksum" "$backup_dir/$name.sha256"
printf '%s Backup saved: %s/%s (SQL bytes: %s)\n' "$(date -u +%FT%TZ)" "$backup_dir" "$name" "$bytes"

# Only prune this script's backup names, and only after a successful new backup.
if (( keep_days > 0 )); then
  find "$backup_dir" -maxdepth 1 -type f -name 'justnow-db-*.sql.gz' \
    ! -name "$name" -mmin "+$((keep_days * 1440))" -print0 > "$work_dir/expired"
  while IFS= read -r -d '' old; do
    rm -f -- "$old" "$old.sha256"
    printf '%s Expired backup removed: %s\n' "$(date -u +%FT%TZ)" "$old"
  done < "$work_dir/expired"
fi
