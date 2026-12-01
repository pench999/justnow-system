#!/bin/sh
set -eu
printf '%s %s\n' "$(basename "$0")" "$*" >> "$COMPOSE_TEST_LOG"
if [ "$(basename "$0")" = docker ]; then
  if [ "$1" = inspect ]; then
    if [ "${COMPOSE_TEST_INSPECT_ERROR:-0}" = 1 ]; then exit 1; fi
    printf '%s\n' "${COMPOSE_TEST_RUNNING:-false}"
    exit 0
  fi
  [ "$1" = compose ] || exit 2
  [ "$COMPOSE_TEST_MODE" = v2 ] || exit 1
  shift
else
  [ "$COMPOSE_TEST_MODE" = v1 ] || exit 1
fi
case "$1" in
  version) exit 0 ;;
  ps)
    [ "$*" = 'ps -q app web' ] || exit 2
    echo test-app-container
    ;;
  exec)
    input=$(cat)
    if printf '%s' "$input" | grep -q 'COUNT(DISTINCT TABLE_NAME,INDEX_NAME)'; then
      printf '3\n4\n2\n'
    fi
    ;;
  *) exit 2 ;;
esac
