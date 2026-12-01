#!/bin/sh
set -eu
if [ "${BACKUP_TEST_TAR_FAIL:-0}" = 1 ]; then
  case "$*" in *settings.tar.gz*) exit 31 ;; esac
fi
exec "$BACKUP_TEST_REAL_TAR" "$@"
