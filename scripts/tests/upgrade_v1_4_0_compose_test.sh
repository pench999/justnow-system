#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
temp_dir=$(mktemp -d)
trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM
cp "$root/scripts/tests/fixtures/compose_stub.sh" "$temp_dir/docker"
cp "$root/scripts/tests/fixtures/compose_stub.sh" "$temp_dir/docker-compose"
chmod +x "$temp_dir/docker" "$temp_dir/docker-compose"
export PATH="$temp_dir:$PATH"
export COMPOSE_TEST_LOG="$temp_dir/commands.log"
for COMPOSE_TEST_MODE in v1 v2; do
  export COMPOSE_TEST_MODE
  : > "$COMPOSE_TEST_LOG"
  sh "$root/scripts/upgrade_v1_4_0.sh" --apply > "$temp_dir/output"
  grep -q 'schema check passed' "$temp_dir/output"
  [ "$(grep -c 'exec -T db' "$COMPOSE_TEST_LOG")" = 6 ]
  if grep -q -- '--status' "$COMPOSE_TEST_LOG"; then exit 1; fi
  : > "$COMPOSE_TEST_LOG"
  if COMPOSE_TEST_RUNNING=true sh "$root/scripts/upgrade_v1_4_0.sh" --apply > "$temp_dir/output" 2>&1; then exit 1; fi
  if grep -q 'exec -T db' "$COMPOSE_TEST_LOG"; then exit 1; fi
  if COMPOSE_TEST_INSPECT_ERROR=1 sh "$root/scripts/upgrade_v1_4_0.sh" --apply > "$temp_dir/output" 2>&1; then exit 1; fi
  echo "$COMPOSE_TEST_MODE: migration dispatch and running/inspection guards passed"
done
if COMPOSE_TEST_MODE=none sh "$root/scripts/upgrade_v1_4_0.sh" --apply > "$temp_dir/output" 2>&1; then exit 1; fi
echo 'Missing Compose is rejected.'
