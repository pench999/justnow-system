#!/bin/sh
set -eu
printf '%s %s\n' "$(basename "$0")" "$*" >> "$BACKUP_TEST_LOG"
if [ "$(basename "$0")" = docker ]; then
  if [ "$1" = inspect ]; then
    for last in "$@"; do :; done
    if [ "$last" = web-container ]; then echo true; else echo false; fi
    exit 0
  fi
  [ "$1" = compose ] || exit 2
  [ "$BACKUP_TEST_COMPOSE" = v2 ] || exit 1
  shift
else
  [ "$BACKUP_TEST_COMPOSE" = v1 ] || exit 1
fi
case "$1" in
  version|stop|start) exit 0 ;;
  ps) printf '%s-container\n' "$3" ;;
  exec)
    if [ "${BACKUP_TEST_FAIL:-0}" = 1 ]; then printf 'partial'; exit 23; fi
    printf '%s\n' '-- MySQL dump fixture' 'CREATE TABLE fixture (id INT);'
    ;;
  *) exit 2 ;;
esac
