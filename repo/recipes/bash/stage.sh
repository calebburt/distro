#!/usr/bin/env bash
set -euo pipefail

STAGE="$1"
DISTRO_ROOT="$2"
SYSROOT="$3"
TARGET="$4"
CROSS_CC="$5"

SRC="$DISTRO_ROOT/vendor/bash"
if [ ! -d "$SRC" ]; then
  echo "missing source: $SRC" >&2
  exit 1
fi

WORK="$STAGE/.build"
rm -rf "$WORK"
mkdir -p "$WORK/build"

# Build for target. On same-arch hosts the minimal cross-gcc may be unable to
# link; fall back to the host compiler with --sysroot.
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
  elif command -v "$fallback" >/dev/null 2>&1; then
    echo "$fallback"
  else
    echo "$fallback"
  fi
}

export CC
if [ "$CC" = "${HOST_CC:-cc}" ]; then
  export AR="${AR:-$(pick_tool ar ar)}"
  export RANLIB="${RANLIB:-$(pick_tool ranlib ranlib)}"
  export STRIP="${STRIP:-$(pick_tool strip strip)}"
else
  export AR="${AR:-$(pick_tool ar ar)}"
  export RANLIB="${RANLIB:-$(pick_tool ranlib ranlib)}"
  export STRIP="${STRIP:-$(pick_tool strip strip)}"
fi
export CFLAGS
export LDFLAGS

# Cache vars helpful when cross-compiling bash.
export bash_cv_getcwd_malloc=yes
export bash_cv_job_control_missing=present
export bash_cv_sys_named_pipes=present
export bash_cv_func_sigsetjmp=present
export bash_cv_printf_a_format=yes
export ac_cv_func_chown_works=yes
export ac_cv_func_strcoll_works=yes
export ac_cv_func_working_mktime=yes

BUILD=$("$CC" -dumpmachine 2>/dev/null || echo x86_64-linux-gnu)

pushd "$WORK/build" >/dev/null
"$SRC/configure" \
  --host="$TARGET" \
  --build="$BUILD" \
  --prefix=/usr \
  --without-bash-malloc \
  --enable-readline \
  --disable-nls
make -j"$(nproc)" AR="$AR" RANLIB="$RANLIB"
make DESTDIR="$STAGE" install-strip 2>/dev/null || make DESTDIR="$STAGE" install
popd >/dev/null

# Package manager expects info.json describing bin/lib links.
cat > "$STAGE/info.json" <<'JSON'
{
  "bin": [
    {"name": "bash", "target": "usr/bin/bash"},
    {"name": "bashbug", "target": "usr/bin/bashbug"}
  ]
}
JSON

rm -rf "$WORK"
