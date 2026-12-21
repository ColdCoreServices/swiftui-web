#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"
use_stock_toolchain

mkdir -p "$OUT"
[ -f "$OUT/upstream.tar.gz" ] || curl -fsSL --retry 3 -o "$OUT/upstream.tar.gz" "$UPSTREAM_ASSET"
echo "$OBJC_SHA256  $OUT/upstream.tar.gz" | sha256sum -c -
rm -rf "$BUNDLE"
tar -xzf "$OUT/upstream.tar.gz" -C "$OUT"
rm "$OUT/upstream.tar.gz"
[ -x "$USR/bin/swift-frontend" ] || fail "the $OBJC_TAG bundle has no compiler at $USR/bin, so its layout has changed"

series="$(LC_ALL=C cat "$OBJC"/patches/*/*.patch | sha256sum | cut -d' ' -f1)"
grep -qxF "patch series sha256: $series" "$BUNDLE/VERSION" ||
  fail "the patches at $OBJC_COMMIT are not the ones the $OBJC_TAG bundle was built from (see its VERSION file)"

mac_tools="$(ls "$USR/bin")"
rm -rf "${USR:?}/bin" "$USR/lib/swift/host" "$USR/lib/clang" "$USR/lib/swift/macosx" "$USR/lib/libzstd.1.dylib"
install_linux_host_tools

for tool in $mac_tools; do
  [ -e "$USR/bin/$tool" ] || fail "the $OBJC_TAG bundle has the tool $tool, and this bundle does not"
done

{
  echo "host tools: linux-x86_64, built by ${GITHUB_REPOSITORY:-a local run} at ${GITHUB_SHA:-an unknown commit}"
  echo "stock driver and its libraries: swift.org $SWIFT_TAG for debian12"
} >> "$BUNDLE/VERSION"

tar -C "$OUT" -czf "$TAR" "$SDK_ID.artifactbundle"
(cd "$OUT" && sha256sum "$(basename "$TAR")" > "$TAR.sha256")
cat "$BUNDLE/VERSION" "$TAR.sha256"
