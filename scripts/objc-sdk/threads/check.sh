#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
host="${1:?usage: check.sh <linux-x86_64|macos-arm64>}"
export VARIANT=threads
if [ "$host" = linux-x86_64 ]; then
  . "$here/../linux/common.sh"
else
  . "$here/../common.sh"
fi

case "$host" in
  linux-x86_64)
    wasmtime_asset="wasmtime-v44.0.0-x86_64-linux"
    wasmtime_sha256=52eba06fe9f4364aa6164a4a3eafb2ca692ba9a756cbe8137b5574871f8cbfc8
    ;;
  macos-arm64)
    wasmtime_asset="wasmtime-v44.0.0-aarch64-macos"
    wasmtime_sha256=38a3b9d9fe64cee21bc9d9268e2c19fa35a7be59e030717545b84da0e6514eab
    ;;
  *) fail "the host must be linux-x86_64 or macos-arm64, not $host" ;;
esac
BUNDLE="$OUT/$host/$SDK_ID.artifactbundle"
TAR="$OUT/$SDK_ID-$host.artifactbundle.tar.gz"
T="$BUNDLE/$SDK_ID/$TRIPLE"
USR="$T/swift.xctoolchain/usr"
[ -f "$TAR" ] && [ -d "$T" ] || fail "no $host bundle in $OUT; run bundle.sh $host first"

if [ "$host" = linux-x86_64 ]; then
  use_stock_toolchain
  check_bundle_stands_alone
else
  check_macos_minimum "$USR/bin/clang-21"
  check_macos_minimum "$USR/bin/swift-frontend"
  check_macos_tools_stand_alone "$USR"
fi
command -v swift >/dev/null || fail "check.sh needs swift $SWIFT_VERSION on PATH to build the Swift package test"

tools="$OUT/wasmtime"
wasmtime="$tools/$wasmtime_asset.extracted/$wasmtime_asset/wasmtime"
if [ ! -x "$wasmtime" ]; then
  mkdir -p "$tools"
  curl -fsSL --retry 3 -o "$tools/$wasmtime_asset.tar.xz" \
    "https://github.com/bytecodealliance/wasmtime/releases/download/v44.0.0/$wasmtime_asset.tar.xz"
  echo "$wasmtime_sha256  $tools/$wasmtime_asset.tar.xz" | sha256_of -c -
  extract_whole "$tools/$wasmtime_asset.tar.xz" "$tools/$wasmtime_asset.extracted"
fi

"$OBJC_SDK_SCRIPTS/tests/run.sh" "$T" "$wasmtime"

# Keep the SDK under test out of SwiftPM's per-user store, where it would replace an installed published SDK.
sdks="$OUT/swift-sdks"
rm -rf "$sdks"
swift sdk install --swift-sdks-path "$sdks" "$TAR"
package="$OBJC_SDK_SCRIPTS/tests/swift"
scratch="$OUT/swift-test-build"
build=(swift build --package-path "$package" --scratch-path "$scratch" --swift-sdks-path "$sdks" --swift-sdk "$SDK_ID" -c release)
if ! "${build[@]}" --target CxxCaller; then
  echo "FAIL CxxCaller: swift-frontend does not compile a C++-interop call that may throw (patches/swift/0001)"
  exit 1
fi
echo "PASS CxxCaller: swift-frontend compiles a C++-interop call that may throw"
"${build[@]}" --product ThreadsSmoke
bin="$("${build[@]}" --show-bin-path)"
[ "$(head -c 2 "$bin/LinkTimeGuarded.build/LinkTimeGuarded.m.o")" = BC ] ||
  fail "LinkTimeGuarded.m.o is not LLVM bitcode, so wasm-ld does not compile its @catch (see Package.swift's -flto)"
echo "PASS LinkTimeGuarded: its object is LLVM bitcode, so wasm-ld compiles its @catch"
program="$bin/ThreadsSmoke.wasm"
if ! "$OBJC_SDK_SCRIPTS/tests/wasm-run.sh" "$wasmtime" "$program"; then
  echo "FAIL ThreadsSmoke"
  exit 1
fi
echo "PASS ThreadsSmoke: Swift with libobjc's locks on two threads"
