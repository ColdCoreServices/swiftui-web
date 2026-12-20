#!/usr/bin/env bash
# build.sh <sdk-id> <sdk-sha256> <out-dir>: compiles the products of products.txt for WebAssembly and writes
# <out-dir>/swiftui-web-wasm.tar.gz with its .sha256. Run it with swiftly on PATH and the toolchain of .swift-version
# installed.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
sdk="${1:?usage: build.sh <sdk-id> <sdk-sha256> <out-dir>}"
sdk_sha256="${2:?usage: build.sh <sdk-id> <sdk-sha256> <out-dir>}"
out="${3:?usage: build.sh <sdk-id> <sdk-sha256> <out-dir>}"
mkdir -p "$out" && out="$(cd "$out" && pwd)"
# swiftly picks the toolchain that the working folder's .swift-version names, so ask it from the root.
cd "$root"
# Do not call swift through swiftly's proxy: the proxy exits 1 when swift dies on a signal, and swift-retry-crash.sh
# retries only on exit 139.
PATH="$(swiftly use --print-location)/usr/bin:$PATH"
# Keep these equal to simflow's packages/ios-runtime/build-wasm.sh: it refuses a bundle built with other flags.
flags=(-c release -Xswiftc -Osize -Xswiftc -Xfrontend -Xswiftc -internalize-at-link)
rm -rf "$out/stub" && mkdir -p "$out/stub"
python3 "$here/bundle.py" stub --root "$root" --products "$here/products.txt" --out "$out/stub"
# Resolve in a step of its own: SwiftPM on Linux at times crashes after its downloads, and the build is never retried.
"$root/scripts/swift-retry-crash.sh" swift package --package-path "$out/stub" resolve
swift build --disable-sandbox --package-path "$out/stub" --swift-sdk "$sdk" "${flags[@]}"
python3 "$here/bundle.py" pack --root "$root" --products "$here/products.txt" --stub "$out/stub" \
  --sdk "$sdk" --sdk-sha256 "$sdk_sha256" --flags "${flags[*]}" --out "$out"
