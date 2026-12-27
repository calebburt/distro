#!/usr/bin/env bash
set -euo pipefail

STAGE="$1"
DISTRO_ROOT="$2"
SYSROOT="$3"
TARGET="$4"
CROSS_CC="$5"

SRC="$DISTRO_ROOT/vendor/packages/src"

if [ "${BUILD_FOR:-target}" = "host" ]; then
  CC="${HOST_CC:-cc}"
  CFLAGS="-std=c23 -Wall -Wextra -Wpedantic -O2 -D_POSIX_C_SOURCE=200809L"
  LDFLAGS="${LDFLAGS:-}"
else
  # Prefer the target cross compiler, but this repo's minimal toolchain may be
  # gcc-only (no target libgcc/crt). In that case, fall back to host cc with the
  # target sysroot (works when host arch == target arch, e.g. aarch64).
  if [ -n "$CROSS_CC" ] && [ -x "$CROSS_CC" ]; then
    CC="$CROSS_CC"
  else
    CC="${HOST_CC:-cc}"
  fi
  CFLAGS="-std=c23 -Wall -Wextra -Wpedantic -O2 -D_POSIX_C_SOURCE=200809L --sysroot=$SYSROOT -I$SYSROOT/usr/include"
  LDFLAGS="${LDFLAGS:-} --sysroot=$SYSROOT -L$SYSROOT/usr/lib64 -L$SYSROOT/lib64 -B$SYSROOT/usr/lib64 -B$SYSROOT/lib64"
  # If the chosen compiler cannot link a simple program against the sysroot,
  # fall back to host cc with --sysroot (common on same-arch hosts).
  tmp="$(mktemp -d)"
  cat > "$tmp/t.c" <<'C'
  int main(void){return 0;}
C
  if ! "$CC" $CFLAGS $LDFLAGS "$tmp/t.c" -o "$tmp/t" >/dev/null 2>&1; then
    if command -v "${HOST_CC:-cc}" >/dev/null 2>&1; then
      CC="${HOST_CC:-cc}"
      CFLAGS="-std=c23 -Wall -Wextra -Wpedantic -O2 -D_POSIX_C_SOURCE=200809L --sysroot=$SYSROOT -I$SYSROOT/usr/include"
      LDFLAGS="${LDFLAGS:-} --sysroot=$SYSROOT -L$SYSROOT/usr/lib64 -L$SYSROOT/lib64"
    fi
  fi
  rm -rf "$tmp"
fi

if [ ! -d "$SRC" ]; then
  echo "missing source: $SRC" >&2
  exit 1
fi

WORK="$STAGE/.build"
rm -rf "$WORK"
mkdir -p "$WORK"

COMMON=(common json config state)
PACKAGES=(fetch repo archive install setup main)
PKGBUILD=(archive pkgbuild)

compile() {
  local out="$1"; shift
  local objs=()
  for f in "$@"; do
    "$CC" $CFLAGS -c "$SRC/$f.c" -o "$WORK/$f.o"
    objs+=("$WORK/$f.o")
  done
  "$CC" $CFLAGS $LDFLAGS -o "$WORK/$out" "${objs[@]}"
}

compile packages "${COMMON[@]}" "${PACKAGES[@]}"
compile pkgbuild "${COMMON[@]}" "${PKGBUILD[@]}"

install -d "$STAGE/usr/bin"
install -m 0755 "$WORK/packages" "$STAGE/usr/bin/packages"
install -m 0755 "$WORK/pkgbuild" "$STAGE/usr/bin/pkgbuild"

cat > "$STAGE/info.json" <<'JSON'
{
  "bin": [
    {"name": "packages", "target": "usr/bin/packages"},
    {"name": "pkgbuild", "target": "usr/bin/pkgbuild"}
  ]
}
JSON

rm -rf "$WORK"
