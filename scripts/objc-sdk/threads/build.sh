#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export VARIANT=threads
. "$here/../linux/common.sh"
use_stock_toolchain

prepare_sources

parts="$OUT/parts"
rm -rf "$parts" && mkdir -p "$parts/objc-headers/include"
# Do not point SWIFT_OBJC_WASM_RUNTIME at the libobjc build: libobjc compiles with the clang this build-script run
# makes, so it does not exist yet, and the stdlib needs only its headers.
cp -R "$OBJC/runtime/include/." "$parts/objc-headers/include/"
# Stage the host tools before the stdlib run: build-script's wasm stdlib takes its clang, llvm-ar and swiftc from
# toolchain-linux-x86_64/usr and installs nothing there itself, as swift-objc-wasm's stage-toolchain.sh shows.
run_build_script
staged="$BUILD_ROOT/toolchain-linux-x86_64/usr"
rm -rf "$staged"
USR="$staged" install_linux_host_tools
SWIFT_OBJC_WASM_RUNTIME="$parts/objc-headers" run_build_script --build-wasm-stdlib --skip-test-wasm-stdlib

sysroot="$BUILD_ROOT/wasi-sysroot/$CLANG_TRIPLE/sysroot"
[ -d "$sysroot/lib/$CLANG_TRIPLE" ] || fail "build-script made no $CLANG_TRIPLE sysroot at $sysroot"
# Do not pass build-script's resource-dir as RESOURCE_DIR: it holds only compiler-rt, and C files then miss stddef.h.
resource="$parts/resource-dir"
cp -R "$LLVM_BUILD/lib/clang/21" "$resource"
cp -R "$BUILD_ROOT/wasi-sysroot/$CLANG_TRIPLE/resource-dir/lib" "$resource/"

LLVM_PROJECT="$SRC/llvm-project" CLANG="$LLVM_BUILD/bin/clang" TOOLBIN="$LLVM_BUILD/bin" SYSROOT="$sysroot" \
  RESOURCE_DIR="$resource" BUILD="$WORK/eh-runtimes-build" PREFIX="$parts/eh-runtimes" \
  "$OBJC_SDK_SCRIPTS/build-eh-runtimes.sh"

CLANG="$LLVM_BUILD/bin/clang" AR="$LLVM_BUILD/bin/llvm-ar" TARGET="$CLANG_TRIPLE" SYSROOT="$sysroot" \
  RESOURCE_DIR="$resource" WITH_OBJC=1 OUT="$parts/libobjc" \
  EXTRA_CFLAGS="-pthread -fexceptions -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false" \
  "$OBJC/runtime/build.sh"

CLANG="$LLVM_BUILD/bin/clang" TARGET="$TRIPLE" SYSROOT="$sysroot" RESOURCE_DIR="$resource" \
  SOURCE="$SRC/libxml2" WORK="$WORK/libxml2-build" OUT="$parts/libxml2" SWIFT_SOURCE="$SRC" \
  "$OBJC/sdk/build-libxml2.sh"
