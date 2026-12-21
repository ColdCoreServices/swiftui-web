: "${WORK:?}" "${OBJC_TAG:?}" "${OBJC_COMMIT:?}" "${OBJC_SHA256:?}" "${REVISION:?}"

fail() {
  echo "objc-sdk: $*" >&2
  exit 1
}

[[ "$OBJC_TAG" =~ ^v[0-9]+(\.[0-9]+)*$ ]] || fail "OBJC_TAG must look like v0.1.8, not $OBJC_TAG"
[[ "$OBJC_COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "OBJC_COMMIT must be a full commit id of 40 hex digits, not $OBJC_COMMIT"
[[ "$OBJC_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail "OBJC_SHA256 must be a sha256 of 64 hex digits, not $OBJC_SHA256"
[[ "$REVISION" =~ ^[0-9]+$ ]] || fail "REVISION must be a number, not $REVISION"

SWIFT_VERSION=6.3.3
SWIFT_TAG="swift-$SWIFT_VERSION-RELEASE"
SWIFT_SCHEME=release/6.3
UPSTREAM_SDK_ID="${SWIFT_TAG}_wasm-objc"
SWIFTLY_VERSION=1.2.0
SWIFTLY_SHA256=0b26b568811404374c7d7f07276b6aad4145db5d1893a45f307de6a94ca8d9c3
SWIFTLY_MACOS_PKG_SHA256=a1b48692b00ea6902957423473c87bee7c7f3e18c015a4a09317102f6820b987

VARIANT="${VARIANT:-}"
case "$VARIANT" in
  "")
    SDK_ID="$UPSTREAM_SDK_ID"
    TRIPLE=wasm32-unknown-wasip1
    RELEASE_TAG="objc-sdk-linux-${OBJC_TAG#v}-$REVISION"
    ;;
  threads)
    SDK_ID="${SWIFT_TAG}_wasm-objc-threads"
    TRIPLE=wasm32-unknown-wasip1-threads
    RELEASE_TAG="objc-sdk-threads-${OBJC_TAG#v}-$REVISION"
    ;;
  *) fail "VARIANT must be empty or threads, not $VARIANT" ;;
esac
# Do not use TRIPLE in sysroot paths or --target: the WASI sysroot's directories and clang use the short triple.
CLANG_TRIPLE="${TRIPLE/-unknown-/-}"

OBJC="$WORK/objc"
SRC="$WORK/src"
BUILD_ROOT="$SRC/build/objc-wasm"
OUT="$WORK/out"
BUNDLE="$OUT/$SDK_ID.artifactbundle"
TAR="$BUNDLE.tar.gz"
USR="$BUNDLE/$SDK_ID/$TRIPLE/swift.xctoolchain/usr"
UPSTREAM_ASSET="https://github.com/iamcgn/swift-objc-wasm/releases/download/$OBJC_TAG/$UPSTREAM_SDK_ID.artifactbundle.tar.gz"

OBJC_SDK_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

# Prints the directory of swift-objc-wasm's $OBJC_TAG bundle, downloaded, checked against OBJC_SHA256 and extracted
# into a directory named by that checksum, so a pin change never reuses another release's extraction. Callers run it
# as $(upstream_bundle), where set -e is off, so keep every step's `|| fail`.
upstream_bundle() {
  local tar="$OUT/upstream.tar.gz" dir="$OUT/upstream-$OBJC_SHA256"
  if [ ! -d "$dir/$UPSTREAM_SDK_ID.artifactbundle" ]; then
    mkdir -p "$OUT" || fail "cannot create $OUT"
    if [ ! -f "$tar" ] || ! echo "$OBJC_SHA256  $tar" | sha256_of -c - >/dev/null 2>&1; then
      curl -fsSL --retry 3 -o "$tar" "$UPSTREAM_ASSET" || fail "cannot download $UPSTREAM_ASSET"
    fi
    echo "$OBJC_SHA256  $tar" | sha256_of -c - >&2 || fail "$UPSTREAM_ASSET does not match OBJC_SHA256"
    rm -rf "$dir" && mkdir -p "$dir" && tar -xzf "$tar" -C "$dir" || fail "cannot extract $tar"
  fi
  echo "$dir/$UPSTREAM_SDK_ID.artifactbundle"
}
