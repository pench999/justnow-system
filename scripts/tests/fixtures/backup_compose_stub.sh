#!/bin/sh
set -eu
if [ "$(basename "$0")" = docker ]; then
  [ "$1" = compose ] || exit 2
  [ "$BACKUP_TEST_COMPOSE" = v2 ] || exit 1
  shift
else
  [ "$BACKUP_TEST_COMPOSE" = v1 ] || exit 1
fi
case "$1" in
  version) exit 0 ;;
  exec)
    printf 'cwd=%s\n' "$PWD" >> "$BACKUP_TEST_LOG"
    case "${BACKUP_TEST_DUMP:-ok}" in
      fail) printf 'partial dump'; exit 23 ;;
      empty) exit 0 ;;
      ok) printf '%s\n' '-- MySQL dump test fixture' 'CREATE TABLE fixture (id INT);' 'INSERT INTO fixture VALUES (42);' ;;
    esac
    ;;
  *) exit 2 ;;
esac
