#!/usr/bin/env bash
# dkr-r-offline <args>: DKR-R with no network. A user namespace of its own owns
# a network namespace holding only loopback (the input helper talks to the game
# over 127.0.0.1); a second one maps the player back to their own uid. Fails
# closed: if namespaces are refused, the game does not start online instead.
set -euo pipefail
uid=$(id -u)
gid=$(id -g)
if ! unshare --user --map-root-user --net true 2>/dev/null; then
  echo "dkr-r-offline: this machine refuses user namespaces, so DKR-R cannot be started without network." >&2
  echo "dkr-r-offline: 'gotg play n64/usa.diddy_kong_racing_rev1 online' starts it with network." >&2
  exit 1
fi
# shellcheck disable=SC2016 # expanded by the inner shell
exec unshare --user --map-root-user --net -- "$BASH" -c '
  ip link set lo up
  uid=$1 gid=$2
  shift 2
  exec unshare --user --map-user="$uid" --map-group="$gid" -- "$@"
' dkr-r-offline "$uid" "$gid" @dkr@ "$@"
