#!/usr/bin/env bash
# compiler-macos.sh: builds the Mac host tools of the threads SDK (swift-frontend, clang, lld and the LLVM tools) from
# the sources and patches that threads/build.sh builds the Linux ones from, with swift-objc-wasm's own Mac scripts, and
# writes them to $OUT/macos-tools.tar.gz for bundle.sh macos-arm64.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export VARIANT=threads
. "$here/../common.sh"
# build-script takes its architecture from python3, so an x86_64 python3 in an arm64 shell builds x86_64 trees too.
python_arch="$(python3 -c 'import platform; print(platform.machine())')"
[ "$(uname -m)" = arm64 ] && [ "$python_arch" = arm64 ] ||
  fail "compiler-macos.sh builds arm64 tools; run it in a native arm64 shell with an arm64 python3 (this one is $python_arch) on an Apple silicon Mac, not under Rosetta"
command -v ccache >/dev/null || fail "compiler-macos.sh needs ccache; install it with brew install ccache"
# swiftly's own lookup: SWIFTLY_TOOLCHAINS_DIR when it is set, else the per-user toolchains directory.
stock="${SWIFTLY_TOOLCHAINS_DIR:-$HOME/Library/Developer/Toolchains}/$SWIFT_TAG.xctoolchain"
[ -x "$stock/usr/bin/swiftc" ] && [ -x "$stock/usr/bin/swift-driver" ] ||
  fail "no $SWIFT_TAG toolchain at $stock; install it with swiftly first"

# Do not pass the macOS 27 SDK on: LLVM 21 does not compile against its libc++, and Swift 6.3.3 crashes on it (as in
# ci.yml's laptop step). Keep a MACOS_SDK the caller sets, else the selected Xcode's SDK when it is older, else the
# first macOS 26 or 15 SDK installed.
developer_dir="$(xcode-select -p)"
macos_sdk="${MACOS_SDK:-}"
selected_version="$(xcrun --sdk macosx --show-sdk-version)"
if [ -z "$macos_sdk" ] && [ "${selected_version%%.*}" -lt 27 ]; then
  macos_sdk="$(xcrun --sdk macosx --show-sdk-path)"
fi
if [ -z "$macos_sdk" ]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk \
    /Applications/Xcode*.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX26*.sdk \
    /Applications/Xcode*.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX15*.sdk; do
    if [ -d "$sdk" ]; then macos_sdk="$sdk"; break; fi
  done
fi
[ -n "$macos_sdk" ] ||
  fail "the selected Xcode's macOS SDK is $selected_version, which LLVM 21 and Swift $SWIFT_VERSION do not build against; install the Command Line Tools' MacOSX26 SDK or set MACOS_SDK to a macOS 26 or 15 SDK"
echo "macOS SDK: $macos_sdk"

prepare_sources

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
