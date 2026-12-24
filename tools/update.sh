#!/bin/sh
# Install dependencies and write the registry. Use this in place of "deft update".
#
# The sockets library is not in the Dylan package catalog, so deft can't install it. This
# adds a registry entry for a checkout of its "dev" branch, which is expected to be in
# ../sockets unless SOCKETS_DIR says otherwise. When sockets is in the catalog, add it to
# dylan-package.json and delete this script.

set -e
cd "$(dirname "$0")/.."

sockets=$(cd "${SOCKETS_DIR:-../sockets}" && pwd) || {
  echo "Check out the dev branch of https://github.com/cgay/sockets in ../sockets" >&2
  exit 1
}

case "$(uname -s)" in
  Darwin)  os=darwin ;;
  FreeBSD) os=freebsd ;;
  *)       os=linux ;;
esac
case "$(uname -m)" in
  arm64|aarch64) arch=aarch64 ;;
  amd64|x86_64)  arch=x86_64 ;;
  *)             arch=$(uname -m) ;;
esac

lid="$sockets/sources/$os-sockets.lid"
if [ ! -f "$lid" ]; then
  echo "$lid not found. Is $sockets on the dev branch?" >&2
  exit 1
fi

deft update
mkdir -p "registry/$arch-$os"
echo "$lid" > "registry/$arch-$os/sockets"
echo "Using sockets from $sockets"

# time 0.2 works on ARM, but unix-time.lid lists only the x86_64 platforms, so deft skips it
# on ARM. Delete this once a release of time lists the aarch64 platforms.
if [ ! -f "registry/$arch-$os/time" ]; then
  echo "$PWD/_packages/time/current/src/sources/unix-time.lid" > "registry/$arch-$os/time"
  echo "Added a registry entry for time on $arch-$os"
fi
