#!/usr/bin/env bash
# compiler-macos.sh: builds the Mac host tools of the threads SDK (swift-frontend, clang, lld and the LLVM tools) from
# the sources and patches that threads/build.sh builds the Linux ones from, with swift-objc-wasm's own Mac scripts, and
# writes them to $OUT/macos-tools.tar.gz for bundle.sh macos-arm64.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export VARIANT=threads
. "$here/../common.sh"
command -v ccache >/dev/null || fail "compiler-macos.sh needs ccache"
stock="$HOME/Library/Developer/Toolchains/$SWIFT_TAG.xctoolchain"
[ -x "$stock/usr/bin/swift-driver" ] || fail "no $SWIFT_TAG toolchain at $stock; install it with swiftly first"
# Do not use swiftly's swiftc here: it is a launcher with no lib directory beside it, which swift's CMake looks for.
export PATH="$stock/usr/bin:$PATH"

prepare_sources

# swift-objc-wasm's toolchain/common.sh defaults to the Command Line Tools' MacOSX26 SDK and to Xcode.app, which a
# runner may not have; the runner's selected Xcode and its SDK build release/6.3.
developer_dir="$(xcode-select -p)"
macos_sdk="$(xcrun --sdk macosx --show-sdk-path)"
jobs="$(sysctl -n hw.ncpu)"
export SWIFT_SOURCE="$SRC" DEVELOPER_DIR="$developer_dir" MACOS_SDK="$macos_sdk" JOBS="$jobs"
# The arguments after swift-objc-wasm's COMMON_ARGS replace its targets and add what the Linux build has: ccache, and
# the host toolchain's swift-driver in place of an early one.
"$OBJC/toolchain/build-host-compiler.sh" \
  --llvm-targets-to-build="AArch64;WebAssembly" --skip-early-swift-driver \
  --cmake-c-launcher="$(command -v ccache)" --cmake-cxx-launcher="$(command -v ccache)"
ccache --show-stats
STOCK_TOOLCHAIN="$stock" "$OBJC/toolchain/stage-toolchain.sh"

tools="$SRC/build/objc-wasm/toolchain-macosx-arm64/usr"
for tool in swift-frontend clang-21; do
  check_macos_minimum "$tools/bin/$tool"
done
"$tools/bin/swift-frontend" --version | head -1
mkdir -p "$OUT"
rm -f "$OUT/macos-tools.tar.gz"
tar -C "$(dirname "$tools")" -czf "$OUT/macos-tools.tar.gz" usr
echo "the Mac host tools: $(du -sh "$tools" | cut -f1)"
