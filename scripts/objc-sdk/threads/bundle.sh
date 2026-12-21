#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
host="${1:?usage: bundle.sh <linux-x86_64|macos-arm64>}"
export VARIANT=threads
if [ "$host" = linux-x86_64 ]; then
  . "$here/../linux/common.sh"
else
  . "$here/../common.sh"
fi

half="$OUT/wasm-half"
[ -d "$half/$TRIPLE" ] || fail "$half/$TRIPLE is missing; run wasm-half.sh, or unpack its wasm-half.tar.gz in $OUT"
BUNDLE="$OUT/$host/$SDK_ID.artifactbundle"
TAR="$OUT/$SDK_ID-$host.artifactbundle.tar.gz"
T="$BUNDLE/$SDK_ID/$TRIPLE"
USR="$T/swift.xctoolchain/usr"
rm -rf "$OUT/${host:?}" && mkdir -p "$BUNDLE/$SDK_ID"
cp -R "$half/$TRIPLE" "$T"

case "$host" in
  linux-x86_64)
    use_stock_toolchain
    install_linux_host_tools
    host_tools="linux-x86_64, built from $SWIFT_TAG with swift-objc-wasm's and this repository's patches"
    stock_tools="stock driver and its libraries: swift.org $SWIFT_TAG for debian12"
    ;;
  macos-arm64)
    : "${MACOS_CLANG:?the Mac bundle needs MACOS_CLANG, the clang-21 that clang-macos.sh builds}"
    up="$OUT/upstream"
    if [ ! -d "$up/$UPSTREAM_SDK_ID.artifactbundle" ]; then
      [ -f "$OUT/upstream.tar.gz" ] || curl -fsSL --retry 3 -o "$OUT/upstream.tar.gz" "$UPSTREAM_ASSET"
      echo "$OBJC_SHA256  $OUT/upstream.tar.gz" | sha256_of -c -
      mkdir -p "$up" && tar -xzf "$OUT/upstream.tar.gz" -C "$up"
    fi
    mac="$up/$UPSTREAM_SDK_ID.artifactbundle/$UPSTREAM_SDK_ID/wasm32-unknown-wasip1/swift.xctoolchain/usr"
    [ -x "$mac/bin/swift-frontend" ] || fail "the $OBJC_TAG bundle has no compiler at $mac/bin, so its layout has changed"
    # Through tar, not cp -R: swift, swiftc and the other aliases are hard links to two binaries, and cp copies each.
    mac_parts=(bin lib/swift/host lib/swift/macosx lib/clang)
    if [ -f "$mac/lib/libzstd.1.dylib" ]; then mac_parts+=(lib/libzstd.1.dylib); fi
    mkdir -p "$USR/lib/swift"
    (cd "$mac" && tar -cf - "${mac_parts[@]}") | (cd "$USR" && tar -xf -)
    rm -f "$USR/bin/clang-21"
    cp "$MACOS_CLANG" "$USR/bin/clang-21"
    host_tools="macos-arm64, swift-objc-wasm $OBJC_TAG's, with clang-21 rebuilt with this repository's clang patch"
    stock_tools=""
    ;;
  *) fail "the host must be linux-x86_64 or macos-arm64, not $host" ;;
esac

cat > "$BUNDLE/info.json" <<JSON
{
  "artifacts": {
    "$SDK_ID": {
      "type": "swiftSDK",
      "version": "0.0.1",
      "variants": [ { "path": "$SDK_ID/$TRIPLE/swift-sdk.json" } ]
    }
  },
  "schemaVersion": "1.0"
}
JSON
cp "$half/LICENSE.txt" "$half/NOTICE.txt" "$half/THIRD_PARTY_NOTICES.md" "$BUNDLE/"
{
  echo "$SDK_ID: Swift SDK for $TRIPLE with Objective-C interop and WebAssembly exceptions"
  echo "swift-objc-wasm $OBJC_TAG ($OBJC_COMMIT) with this repository's patches, sha256 $(cat "$OBJC_SDK_SCRIPTS"/patches/*/*.patch | sha256_of | cut -d' ' -f1)"
  echo "built by ${GITHUB_REPOSITORY:-a local run} at ${GITHUB_SHA:-an unknown commit}"
  echo "host tools: $host_tools"
  if [ -n "$stock_tools" ]; then echo "$stock_tools"; fi
} > "$BUNDLE/VERSION"

rm -f "$TAR" "$TAR.sha256"
tar -C "$OUT/$host" -czf "$TAR" "$SDK_ID.artifactbundle"
(cd "$OUT" && sha256_of "$(basename "$TAR")" > "$TAR.sha256")
cat "$BUNDLE/VERSION" "$TAR.sha256"
