#!/usr/bin/env bash
# Use a private network stack with the caller's UID and no uplink.
set -euo pipefail
if (( $# == 0 )); then
  echo "usage: bash scripts/loopback.sh PROGRAM [ARG ...]" >&2
  exit 2
fi
exec unshare --user --map-current-user --keep-caps --net -- bash -euc '
  ip link set dev lo up
  test "$(ip -br link show | wc -l)" -eq 1
  test -z "$(ip route show default)"
  test -z "$(ip -6 route show default)"
  exec setpriv --inh-caps=-all --ambient-caps=-all --bounding-set=-all -- "$@"
' vnpm-loopback "$@"
