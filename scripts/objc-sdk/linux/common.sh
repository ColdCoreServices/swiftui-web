: "${WORK:?}" "${OBJC_TAG:?}" "${OBJC_COMMIT:?}" "${OBJC_SHA256:?}" "${REVISION:?}"

fail() {
  echo "objc-sdk-linux: $*" >&2
  exit 1
}

[[ "$OBJC_TAG" =~ ^v[0-9]+(\.[0-9]+)*$ ]] || fail "OBJC_TAG must look like v0.1.8, not $OBJC_TAG"
[[ "$OBJC_COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "OBJC_COMMIT must be a full commit id of 40 hex digits, not $OBJC_COMMIT"
[[ "$OBJC_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail "OBJC_SHA256 must be a sha256 of 64 hex digits, not $OBJC_SHA256"
[[ "$REVISION" =~ ^[0-9]+$ ]] || fail "REVISION must be a number, not $REVISION"

SWIFT_VERSION=6.3.3
SWIFT_TAG="swift-$SWIFT_VERSION-RELEASE"
SWIFT_SCHEME=release/6.3
SDK_ID="${SWIFT_TAG}_wasm-objc"
SWIFTLY_VERSION=1.2.0
SWIFTLY_SHA256=0b26b568811404374c7d7f07276b6aad4145db5d1893a45f307de6a94ca8d9c3

OBJC="$WORK/objc"
SRC="$WORK/src"
SWIFT_BUILD="$SRC/build/objc-wasm/swift-linux-x86_64"
LLVM_BUILD="$SRC/build/objc-wasm/llvm-linux-x86_64"
OUT="$WORK/out"
BUNDLE="$OUT/$SDK_ID.artifactbundle"
TAR="$BUNDLE.tar.gz"
USR="$BUNDLE/$SDK_ID/wasm32-unknown-wasip1/swift.xctoolchain/usr"
UPSTREAM_ASSET="https://github.com/iamcgn/swift-objc-wasm/releases/download/$OBJC_TAG/$SDK_ID.artifactbundle.tar.gz"
RELEASE_TAG="objc-sdk-linux-${OBJC_TAG#v}-$REVISION"

# Do not add a library here to make check.sh pass unless bookworm's base system or the swift.org $SWIFT_VERSION
# debian12 toolchain itself loads it: simflow's runners have those and run that toolchain, and a compiler that
# loads any other library starts in this container and fails there with "cannot open shared object file".
# The stock swift-driver, which the bundle ships, loads libncurses, libtinfo and libsqlite3.
SYSTEM_LIBRARIES='^(linux-vdso|ld-linux-x86-64|libc|libm|libdl|libpthread|librt|libstdc\+\+|libgcc_s|libuuid|libz|libncurses|libtinfo|libsqlite3)\.so(\.[0-9]+)*$'

export SWIFTLY_HOME_DIR="$WORK/swiftly"
export SWIFTLY_BIN_DIR="$WORK/swiftly/bin"
export SWIFTLY_TOOLCHAINS_DIR="$WORK/swiftly/toolchains"
export CCACHE_DIR="$WORK/ccache"
export CCACHE_MAXSIZE=6G

use_stock_toolchain() {
  local driver
  driver="$(find "$SWIFTLY_TOOLCHAINS_DIR" -type f -path '*/usr/bin/swift-driver' | head -n 1)"
  [ -n "$driver" ] || fail "no swift-driver under $SWIFTLY_TOOLCHAINS_DIR; run deps.sh first"
  STOCK_USR="${driver%/bin/swift-driver}"
  # Do not source swiftly's env.sh in place of this line: swift's CMake takes the toolchain's library directory
  # from the directory of swiftc, swiftly's swiftc is a launcher with no lib directory beside it, and only
  # some of those places in AddSwift.cmake handle swiftly.
  export PATH="$STOCK_USR/bin:$PATH"
}

is_loadable_elf() {
  [ -f "$1" ] && [ ! -L "$1" ] && file -b "$1" | grep -Eq '^ELF .*(executable|shared object)'
}

outside_libraries() {
  local file="$1" root="$2" name arrow path rest
  if file -b "$file" | grep -q 'statically linked'; then
    return 0
  fi
  while read -r name arrow path rest; do
    if [ "$arrow" != "=>" ]; then
      name="$(basename "$name")"
      path=""
    fi
    if [ "$path" = "not" ]; then
      echo "needs $name, and nothing provides it"
    elif [[ "$path" != "$root"/* ]] && [[ ! "$name" =~ $SYSTEM_LIBRARIES ]]; then
      echo "loads $name from ${path:-the system}, which SYSTEM_LIBRARIES in common.sh does not allow"
    fi
  done < <(ldd "$file")
}
