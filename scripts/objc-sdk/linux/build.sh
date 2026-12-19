#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"
use_stock_toolchain

[ -d "$OBJC/.git" ] || git clone --quiet https://github.com/iamcgn/swift-objc-wasm.git "$OBJC"
git -C "$OBJC" checkout --quiet --detach "$OBJC_COMMIT"
[ "$(git -C "$OBJC" rev-parse "$OBJC_TAG^{commit}")" = "$OBJC_COMMIT" ] ||
  fail "swift-objc-wasm's tag $OBJC_TAG does not name commit $OBJC_COMMIT"

mkdir -p "$SRC"
cd "$SRC"
[ -d swift/.git ] || git clone --quiet --depth 1 --branch "$SWIFT_TAG" https://github.com/swiftlang/swift.git swift
python3 "$here/checkout.py" "$SRC" "$SWIFT_TAG" "$SWIFT_SCHEME"

export GIT_AUTHOR_NAME=objc-sdk-linux GIT_AUTHOR_EMAIL=objc-sdk-linux@users.noreply.github.com
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
for repo in swift llvm-project; do
  if [ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$repo" rev-parse "$SWIFT_TAG^{commit}")" ]; then
    # Do not use `git am` here: swift/0001-0003 and llvm-project/0001 are plain `git diff` files with no mail
    # header, and `git am` stops on them with "Patch format detection failed."
    git -C "$repo" apply --3way "$OBJC/patches/$repo"/*.patch
    git -C "$repo" add -A
    git -C "$repo" commit --quiet -m "swift-objc-wasm $OBJC_TAG patch series"
  fi
done
python3 "$OBJC/toolchain/apply-patches.py" "$SRC"

# Keep --release, --no-assertions, the stdlib flags and the skips that name no Apple platform equal to COMMON_ARGS
# in swift-objc-wasm's toolchain/common.sh: the WebAssembly half of the bundle was built by a compiler with those
# flags, and a compiler with assertions on stops on app code that the Mac bundle builds. Do not copy the rest: this
# build has no AArch64 target, no Apple platform to skip and no macOS SDK, builds with the stock toolchain
# (hosttools, no early driver), and turns off libedit, libxml2 and zstd so that no tool loads a library that
# SYSTEM_LIBRARIES in common.sh does not allow. Keep SWIFT_BUILD_STDLIB_CXX_MODULE off while the host stdlib is
# off: on Linux its libstdcxx module map depends on the target swift-stdlib-linux, and CMake stops without it.
# Keep --skip-build-linux, the Linux twin of COMMON_ARGS's --skip-build-osx: without it build-script asks ninja
# for swift-test-stdlib-linux-x86_64, a target that CMake does not make while the stdlib flags are off.
nice -n 19 ./swift/utils/build-script \
  --release --no-assertions --build-subdir objc-wasm --reconfigure \
  --skip-build-linux --bootstrapping=hosttools --skip-early-swift-driver \
  --skip-build-benchmarks --skip-test-swift --skip-test-cmark --skip-build-compiler-rt \
  --build-swift-dynamic-stdlib=0 --build-swift-dynamic-sdk-overlay=0 \
  --build-swift-static-stdlib=0 --build-swift-static-sdk-overlay=0 --build-swift-libexec=0 \
  --llvm-targets-to-build="X86;WebAssembly" \
  --cmake-c-launcher="$(command -v ccache)" --cmake-cxx-launcher="$(command -v ccache)" \
  --extra-cmake-options="-DLLVM_PARALLEL_LINK_JOBS=1 -DSWIFT_PARALLEL_LINK_JOBS=1 -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZSTD=OFF -DSWIFT_BUILD_STDLIB_CXX_MODULE=FALSE" \
  --jobs "$(nproc)"

ccache --show-stats
for tool in "$SWIFT_BUILD/bin/swift-frontend" "$LLVM_BUILD/bin/clang-21" "$LLVM_BUILD/bin/lld" "$LLVM_BUILD/bin/llvm-ar"; do
  [ -x "$tool" ] || fail "the build made no $tool"
done
