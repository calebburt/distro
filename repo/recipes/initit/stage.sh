#!/usr/bin/env bash
set -euo pipefail

STAGE="$1"
DISTRO_ROOT="$2"
SYSROOT="$3"
TARGET="$4"
CROSS_CC="$5"

cd "$DISTRO_ROOT/vendor/initit"
make pack
cp -r pack $STAGE
