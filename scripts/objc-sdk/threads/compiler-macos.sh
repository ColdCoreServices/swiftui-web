#!/usr/bin/env bash
# compiler-macos.sh: builds the Mac host tools of the threads SDK (swift-frontend, clang, lld and the LLVM tools) from
# the sources and patches that threads/build.sh builds the Linux ones from, with swift-objc-wasm's own Mac scripts, and
# writes them to $OUT/macos-tools.tar.gz for bundle.sh macos-arm64.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export VARIANT=threads
. "$here/../common.sh"
[ "$(uname -m)" = arm64 ] ||
  fail "compiler-macos.sh builds arm64 tools; run it in a native arm64 shell on an Apple silicon Mac, not under Rosetta"
command -v ccache >/dev/null || fail "compiler-macos.sh needs ccache; install it with brew install ccache"
# swiftly's own lookup: SWIFTLY_TOOLCHAINS_DIR when it is set, else the per-user toolchains directory.
stock="${SWIFTLY_TOOLCHAINS_DIR:-$HOME/Library/Developer/Toolchains}/$SWIFT_TAG.xctoolchain"
[ -x "$stock/usr/bin/swiftc" ] && [ -x "$stock/usr/bin/swift-driver" ] ||
  fail "no $SWIFT_TAG toolchain at $stock; install it with swiftly first"

prepare_sources

# swift-objc-wasm's toolchain/common.sh defaults to the Command Line Tools' MacOSX26 SDK and to Xcode.app, which a
# runner may not have; the runner's selected Xcode and its SDK build release/6.3.
developer_dir="$(xcode-select -p)"
macos_sdk="$(xcrun --sdk macosx --show-sdk-path)"
jobs="$(sysctl -n hw.ncpu)"
export SWIFT_SOURCE="$SRC" DEVELOPER_DIR="$developer_dir" MACOS_SDK="$macos_sdk" JOBS="$jobs"
# Do not drop CMAKE_Swift_COMPILER for a PATH entry: on macOS build-script finds swiftc through xcrun, which returns
# the runner's Xcode Swift and ignores PATH. With it, the stock $SWIFT_VERSION compiles the compiler's Swift half, as on
# Linux, and stays the same when the runner image changes its default Xcode.
export CMAKE_Swift_COMPILER="$stock/usr/bin/swiftc"
"$CMAKE_Swift_COMPILER" --version
# The arguments after swift-objc-wasm's COMMON_ARGS replace its targets and add what the Linux build has: ccache, and
# the stock compiler's driver in place of an early swift-driver.
"$OBJC/toolchain/build-host-compiler.sh" \
  --llvm-targets-to-build="AArch64;WebAssembly" --skip-early-swift-driver \
  --cmake-c-launcher="$(command -v ccache)" --cmake-cxx-launcher="$(command -v ccache)"
ccache --show-stats
STOCK_TOOLCHAIN="$stock" "$OBJC/toolchain/stage-toolchain.sh"

tools="$SRC/build/objc-wasm/toolchain-macosx-arm64/usr"
for tool in swift-frontend clang-21; do
  check_macos_minimum "$tools/bin/$tool"
done
check_macos_tools_stand_alone "$tools"
"$tools/bin/swift-frontend" --version | head -1
mkdir -p "$OUT"
rm -f "$OUT/macos-tools.tar.gz"
tar -C "$(dirname "$tools")" -czf "$OUT/macos-tools.tar.gz" usr
echo "the Mac host tools: $(du -sh "$tools" | cut -f1)"
