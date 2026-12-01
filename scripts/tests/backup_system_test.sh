#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temp_dir=$(mktemp -d)
trap 'rm -rf -- "$temp_dir"' EXIT
project="$temp_dir/project"
mkdir -p "$temp_dir/bin" "$project/scripts" "$project/data/host_images" "$project/docker/nginx" "$temp_dir/source"
cp "$root/scripts/backup_system.sh" "$root/scripts/backup_database.sh" "$project/scripts/"
cp "$root/scripts/tests/fixtures/system_backup_compose_stub.sh" "$temp_dir/bin/docker"
cp "$root/scripts/tests/fixtures/system_backup_compose_stub.sh" "$temp_dir/bin/docker-compose"
cp "$root/scripts/tests/fixtures/system_backup_tar_stub.sh" "$temp_dir/bin/tar"
export BACKUP_TEST_REAL_TAR
BACKUP_TEST_REAL_TAR=$(command -v tar)
chmod +x "$temp_dir/bin/"*
printf 'DB_PASSWORD=test-only\n' > "$project/.env"
printf '1.4.0\n' > "$project/VERSION"
printf 'services: {}\n' > "$project/compose.yaml"
printf 'test-image-content' > "$project/data/host_images/sample.png"
printf 'test-only-htpasswd' > "$project/docker/nginx/.htpasswd"
printf 'unique-test-only-keyring' > "$temp_dir/source/credential_keys.json"
export PATH="$temp_dir/bin:$PATH"
export BACKUP_TEST_LOG="$temp_dir/commands.log"
script="$project/scripts/backup_system.sh"
cd /
for BACKUP_TEST_COMPOSE in v1 v2; do
  export BACKUP_TEST_COMPOSE
  main="$temp_dir/main-$BACKUP_TEST_COMPOSE"
  keys="$temp_dir/keys-$BACKUP_TEST_COMPOSE"
  args=(--backup-dir "$main" --key-backup-dir "$keys" --key-file "$temp_dir/source/credential_keys.json" --stop-app)
  : > "$BACKUP_TEST_LOG"
  bash "$script" "${args[@]}" > /dev/null
  mapfile -t snapshots < <(find "$main" -maxdepth 1 -type d -name 'justnow-system-*')
  [[ ${#snapshots[@]} == 1 ]]
  snapshot=${snapshots[0]##*/}
  (cd "$main/$snapshot"; sha256sum -c SHA256SUMS > /dev/null)
  (cd "$keys/$snapshot"; sha256sum -c SHA256SUMS > /dev/null)
  cmp "$temp_dir/source/credential_keys.json" "$keys/$snapshot/credential_keys.json"
  [[ $(stat -c %a "$keys/$snapshot/credential_keys.json") == 600 ]]
  [[ $(tar -xOzf "$main/$snapshot/settings.tar.gz" .env) == 'DB_PASSWORD=test-only' ]]
  [[ $(tar -xOzf "$main/$snapshot/images.tar.gz" ./sample.png) == test-image-content ]]
  if tar -tzf "$main/$snapshot/settings.tar.gz" | grep -q credential_keys; then exit 1; fi
  grep -q 'stop web$' "$BACKUP_TEST_LOG"
  grep -q 'start web$' "$BACKUP_TEST_LOG"
  if grep -Eq '(stop|start).*app' "$BACKUP_TEST_LOG"; then exit 1; fi
  touch -d '40 days ago' "$main/$snapshot" "$keys/$snapshot"
  : > "$BACKUP_TEST_LOG"
  if BACKUP_TEST_FAIL=1 bash "$script" "${args[@]}" > /dev/null 2>&1; then exit 1; fi
  [[ -d $main/$snapshot && -d $keys/$snapshot ]]
  grep -q 'start web$' "$BACKUP_TEST_LOG"
  [[ $(find "$main" "$keys" -maxdepth 1 -name '.*work.*' | wc -l) == 0 ]]
  : > "$BACKUP_TEST_LOG"
  if BACKUP_TEST_TAR_FAIL=1 bash "$script" "${args[@]}" > /dev/null 2>&1; then exit 1; fi
  [[ -d $main/$snapshot && -d $keys/$snapshot ]]
  grep -q 'start web$' "$BACKUP_TEST_LOG"
  [[ $(find "$main" "$keys" -maxdepth 1 -name '.*work.*' | wc -l) == 0 ]]
  exec 7> "$main/.justnow-system-backup.lock"
  flock 7
  status=0
  bash "$script" "${args[@]}" > /dev/null 2>&1 || status=$?
  [[ $status == 75 ]]
  flock -u 7
  exec 7>&-
  bash "$script" "${args[@]}" > /dev/null
  [[ ! -d $main/$snapshot && -d $keys/$snapshot ]]
  echo "$BACKUP_TEST_COMPOSE: DB/files, separate keys, checksums, state restore, failure cleanup and separate retention passed"
done
for invalid in "$main" "$main/nested" "$temp_dir/source"; do
  if bash "$script" --backup-dir "$main" --key-backup-dir "$invalid" --key-file "$temp_dir/source/credential_keys.json" > /dev/null 2>&1; then exit 1; fi
done
if bash "$script" --backup-dir "$main" --key-backup-dir "$keys" --key-file "$temp_dir/source/credential_keys.json" --extra-config ../source > /dev/null 2>&1; then exit 1; fi
if bash "$script" --backup-dir "$main" --key-backup-dir "$keys" --key-file "$project/.env" > /dev/null 2>&1; then exit 1; fi
if bash "$script" --backup-dir "$main" --key-backup-dir "$keys" --key-file "$temp_dir/source/credential_keys.json" --key-mount "$temp_dir" > /dev/null 2>&1; then exit 1; fi
if bash "$script" --backup-dir "$main" --key-backup-dir "$keys" --key-keep-days 1 > /dev/null 2>&1; then exit 1; fi
ln -s "$main" "$temp_dir/alias"
if bash "$script" --backup-dir "$main" --key-backup-dir "$temp_dir/alias" --key-file "$temp_dir/source/credential_keys.json" > /dev/null 2>&1; then exit 1; fi
echo 'Overlapping paths, symlink aliases, key inclusion, invalid mount and short key retention are rejected.'
