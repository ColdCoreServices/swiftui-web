#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
patch="$(cd "$(dirname "${1:?usage: clang-macos.sh <clang.patch> <out-dir>}")" && pwd)/$(basename "$1")"
out="${2:?usage: clang-macos.sh <clang.patch> <out-dir>}"
export VARIANT=threads
. "$here/../common.sh"

src="$WORK/llvm-project"
build="$WORK/clang-build"
if [ ! -d "$src/.git" ]; then
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$SWIFT_TAG" --filter=blob:none --sparse \
    https://github.com/swiftlang/llvm-project.git "$src"
fi
git -C "$src" sparse-checkout set llvm clang cmake third-party
git -C "$src" checkout --quiet --force "$SWIFT_TAG"
git -C "$src" apply "$patch"

launcher=()
if command -v ccache >/dev/null; then
  launcher=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
fi
cmake -S "$src/llvm" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_DEPLOYMENT_TARGET" \
  -DLLVM_ENABLE_PROJECTS=clang -DLLVM_TARGETS_TO_BUILD=WebAssembly -DLLVM_INCLUDE_TESTS=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF -DCLANG_INCLUDE_TESTS=OFF \
  -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_ZLIB=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF ${launcher[@]+"${launcher[@]}"}
ninja -C "$build" clang
mkdir -p "$out"
cp "$build/bin/clang-21" "$out/clang-21"
check_macos_minimum "$out/clang-21"
"$out/clang-21" --version | head -1
