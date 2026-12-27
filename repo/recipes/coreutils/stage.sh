#!/usr/bin/env bash
set -euo pipefail

STAGE="$1"
DISTRO_ROOT="$2"
SYSROOT="$3"
TARGET="$4"
CROSS_CC="$5"

VERSION=9.7
SRC="$DISTRO_ROOT/vendor/coreutils"
if [ ! -f "$SRC/configure" ]; then
  mkdir -p "$SRC"
  tmp="$(mktemp -d)"
  curl -fsSL "https://ftp.gnu.org/gnu/coreutils/coreutils-${VERSION}.tar.xz" -o "$tmp/coreutils.tar.xz"
  tar -xJf "$tmp/coreutils.tar.xz" --strip-components=1 -C "$SRC"
  rm -rf "$tmp"
fi

WORK="$STAGE/.build"
rm -rf "$WORK"
mkdir -p "$WORK/build"

CC="$CROSS_CC"
CFLAGS="${CFLAGS:-} --sysroot=$SYSROOT -O2 -pipe -I$SYSROOT/usr/include"
LDFLAGS="${LDFLAGS:-} --sysroot=$SYSROOT -L$SYSROOT/usr/lib64 -L$SYSROOT/lib64"
tmp="$(mktemp -d)"
cat > "$tmp/t.c" <<'C'
int main(void){return 0;}
C
if ! "$CC" $CFLAGS $LDFLAGS "$tmp/t.c" -o "$tmp/t" >/dev/null 2>&1; then
  CC="${HOST_CC:-cc}"
  CFLAGS="${CFLAGS:-} --sysroot=$SYSROOT -O2 -pipe -I$SYSROOT/usr/include"
  LDFLAGS="${LDFLAGS:-} --sysroot=$SYSROOT -L$SYSROOT/usr/lib64 -L$SYSROOT/lib64"
fi
rm -rf "$tmp"

CROSS_PREFIX="${CROSS_CC%-gcc}"
pick_tool() {
  local name="$1" fallback="$2"
  if command -v "${CROSS_PREFIX}-${name}" >/dev/null 2>&1; then
    echo "${CROSS_PREFIX}-${name}"
  else
    echo "$fallback"
  fi
}

export CC
export AR="${AR:-$(pick_tool ar ar)}"
export RANLIB="${RANLIB:-$(pick_tool ranlib ranlib)}"
export STRIP="${STRIP:-$(pick_tool strip strip)}"
export CFLAGS
export LDFLAGS

BUILD=$("$CC" -dumpmachine 2>/dev/null || echo x86_64-linux-gnu)

pushd "$WORK/build" >/dev/null
"$SRC/configure" \
  --host="$TARGET" \
  --build="$BUILD" \
  --prefix=/usr \
  --disable-nls
make -j"$(nproc)" AR="$AR" RANLIB="$RANLIB" run_help2man='$(SHELL) $(srcdir)/man/dummy-man'
make DESTDIR="$STAGE" install
popd >/dev/null

rm -rf "$WORK"
