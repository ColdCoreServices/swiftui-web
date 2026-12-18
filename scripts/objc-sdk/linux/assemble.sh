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
mkdir -p "$USR/bin" "$USR/lib/swift/linux"

cp "$SWIFT_BUILD/bin/swift-frontend" "$LLVM_BUILD/bin/clang-21" "$LLVM_BUILD/bin/lld" "$LLVM_BUILD/bin/llvm-ar" "$USR/bin/"
for tool in llvm-nm llvm-objdump llvm-dwarfdump llvm-lipo; do
  cp "$LLVM_BUILD/bin/$tool" "$USR/bin/"
done
cp "$STOCK_USR/bin/swift-driver" "$STOCK_USR/bin/swift-help" "$USR/bin/"
cp -RL "$SWIFT_BUILD/lib/swift/host" "$USR/lib/swift/"
cp -RL "$STOCK_USR/lib/swift/host/plugins" "$USR/lib/swift/host/"
cp -RL "$LLVM_BUILD/lib/clang" "$USR/lib/"

queue=()
while IFS= read -r -d '' file; do
  if is_loadable_elf "$file"; then
    queue+=("$file")
  fi
done < <(find "$USR/bin" "$USR/lib/swift/host" -type f -print0)
while [ "${#queue[@]}" -gt 0 ]; do
  file="${queue[0]}"
  queue=("${queue[@]:1}")
  for needed in $(patchelf --print-needed "$file"); do
    if [[ "$needed" =~ $SYSTEM_LIBRARIES ]] || [ -e "$USR/lib/swift/host/$needed" ] ||
      [ -e "$USR/lib/swift/host/compiler/$needed" ] || [ -e "$USR/lib/swift/linux/$needed" ]; then
      continue
    fi
    source=""
    for dir in "$STOCK_USR/lib/swift/linux" "$STOCK_USR/lib/swift/host" "$STOCK_USR/lib"; do
      if [ -f "$dir/$needed" ]; then
        source="$dir/$needed"
        break
      fi
    done
    [ -n "$source" ] || fail "$file needs $needed, which is in no directory of the build or of the Swift $SWIFT_VERSION toolchain"
    cp -L "$source" "$USR/lib/swift/linux/$needed"
    queue+=("$USR/lib/swift/linux/$needed")
  done
done

while IFS= read -r -d '' file; do
  if is_loadable_elf "$file"; then
    dir="$(dirname "$file")"
    linux="$(realpath --relative-to="$dir" "$USR/lib/swift/linux")"
    host="$(realpath --relative-to="$dir" "$USR/lib/swift/host")"
    patchelf --set-rpath "\$ORIGIN:\$ORIGIN/$linux:\$ORIGIN/$host:\$ORIGIN/$host/compiler" "$file"
  fi
done < <(find "$USR/bin" "$USR/lib/swift/host" "$USR/lib/swift/linux" -type f -print0)

for alias in clang clang++ clang-cl; do ln -s clang-21 "$USR/bin/$alias"; done
for alias in wasm-ld ld.lld ld64.lld lld-link; do ln -s lld "$USR/bin/$alias"; done
ln -s llvm-ar "$USR/bin/llvm-ranlib"
for alias in swift swift-autolink-extract swift-symbolgraph-extract swift-api-extract swift-cache-tool swift-api-digester; do
  ln "$USR/bin/swift-frontend" "$USR/bin/$alias"
done
ln "$USR/bin/swift-driver" "$USR/bin/swiftc"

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
