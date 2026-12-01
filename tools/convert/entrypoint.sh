#!/bin/sh
# Starts ccm-convert, or a shell to run it from, as the owner of the mounted
# /work folder, so the songs it writes belong to you on the host instead of
# to root.
#
#   (no arguments, with -it)  a bash shell; run ccm-convert as often as you
#                             like, then exit
#   bash / sh / shell         the same shell, asked for by name
#   bash -c '...'             a command run by bash
#   anything else             passed to ccm-convert
#
# - Started as root (the default) and /work is owned by someone else: switch to
#   that user and group first.
# - Started with --user, or /work is owned by root (rootless Docker, Podman,
#   Docker Desktop): run as is.
# CCM_RUN_AS_ROOT=1 turns the switch off.
set -eu

home="${HOME:-/tmp/home}"

shell=0
if [ $# -eq 0 ]; then
  if [ -t 0 ]; then shell=1; else set -- /usr/local/bin/ccm-convert; fi
else
  case "$1" in
    bash|sh|shell) if [ $# -eq 1 ]; then shell=1; else shift; set -- bash "$@"; fi ;;
    *) set -- /usr/local/bin/ccm-convert "$@" ;;
  esac
fi

# The shell skips the rc files (Debian's would complain about the unnamed user
# it runs as) and gets its prompt from PS1 instead.
if [ "$shell" = 1 ]; then
  if [ -t 0 ]; then cat /etc/ccm-banner.txt; fi
  export PS1='ccm:\w\$ '
  set -- bash --norc -i
fi

if [ "$(id -u)" = 0 ] && [ -z "${CCM_RUN_AS_ROOT:-}" ]; then
  uid=$(stat -c %u .)
  gid=$(stat -c %g .)
  if [ "$uid" != 0 ]; then
    mkdir -p "$home"
    chown "$uid:$gid" "$home"
    exec setpriv --reuid="$uid" --regid="$gid" --clear-groups -- "$@"
  fi
fi

mkdir -p "$home" 2>/dev/null || export HOME=/tmp
exec "$@"
