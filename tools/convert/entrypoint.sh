#!/bin/sh
# Runs ccm-convert as the owner of the mounted /work folder, so the songs it
# writes belong to you on the host instead of to root.
#
# - Started as root (the default) and /work is owned by someone else: switch to
#   that user and group, then run the converter.
# - Started with --user, or /work is owned by root (rootless Docker, Podman,
#   Docker Desktop): just run the converter as is.
# CCM_RUN_AS_ROOT=1 turns the switch off.
set -eu

home="${HOME:-/tmp/home}"

if [ "$(id -u)" = 0 ] && [ -z "${CCM_RUN_AS_ROOT:-}" ]; then
  uid=$(stat -c %u .)
  gid=$(stat -c %g .)
  if [ "$uid" != 0 ]; then
    mkdir -p "$home"
    chown "$uid:$gid" "$home"
    exec setpriv --reuid="$uid" --regid="$gid" --clear-groups -- /usr/local/bin/ccm-convert "$@"
  fi
fi

mkdir -p "$home" 2>/dev/null || export HOME=/tmp
exec /usr/local/bin/ccm-convert "$@"
