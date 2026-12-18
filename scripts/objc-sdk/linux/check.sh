#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"
use_stock_toolchain

bad=0
complain() {
  echo "check: $*" >&2
  bad=1
}

while IFS= read -r -d '' link; do
  target="$(realpath -m "$link")"
  if [[ "$target" != "$BUNDLE"/* ]] || [ ! -e "$target" ]; then
    complain "$link points at $(readlink "$link"), which is not a file of the bundle"
  fi
done < <(find "$USR/bin" "$USR/lib/swift/host" "$USR/lib/swift/linux" -type l -print0)

while IFS= read -r -d '' file; do
  if ! is_loadable_elf "$file"; then
    continue
  fi
  runpath="$(patchelf --print-rpath "$file")"
  for entry in ${runpath//:/ }; do
    # shellcheck disable=SC2016
    if [[ "$entry" != '$ORIGIN'* ]]; then
      complain "$file searches $entry, a directory of the build machine"
    fi
  done
  while IFS= read -r problem; do
    complain "$file $problem"
  done < <(outside_libraries "$file" "$BUNDLE")
done < <(find "$USR/bin" "$USR/lib/swift/host" "$USR/lib/swift/linux" -type f -print0)
[ "$bad" = 0 ] || fail "the bundle does not stand alone; see the lines above"
echo "PASS every tool of the bundle loads only the bundle and the libraries of simflow's runners"

for tool in swift-frontend swiftc clang wasm-ld llvm-ar; do
  version="$("$USR/bin/$tool" --version)"
  echo "$tool: ${version%%$'\n'*}"
done

swift sdk remove "$SDK_ID" >/dev/null 2>&1 || true
swift sdk install "$TAR"
SDK="$SDK_ID" WASMKIT="$STOCK_USR/bin/wasmkit" "$OBJC/tests/e2e/run.sh"
