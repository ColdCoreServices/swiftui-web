#!/usr/bin/env bash
# Builds libunwind, libc++abi and libc++ for wasm32-wasip1-threads with WebAssembly exceptions (exnref), as static
# libraries, from an llvm-project checkout (swiftlang/llvm-project at the SDK's Swift tag), and installs them with
# libc++'s headers under PREFIX. React Native and JSI throw and catch, and libobjc throws Objective-C exceptions as
# C++ ones, so the threads SDK links these three instead of the SDK's no-exceptions libc++.
#
#   LLVM_PROJECT  llvm-project checkout; needs runtimes, libunwind, libcxx, libcxxabi, cmake, llvm/cmake,
#                 llvm/utils/llvm-lit, third-party and libc (libc++ includes libc's shared headers)
#   CLANG         clang of the SDK's Swift release (clang++ beside it)
#   TOOLBIN       directory with llvm-ar and llvm-ranlib
#   SYSROOT       WASI sysroot with lib/wasm32-wasip1-threads
#   RESOURCE_DIR  clang resource directory with the wasm32-wasip1-threads compiler-rt builtins
#   WASI_CMAKE    directory holding Platform/WASI.cmake (default: scripts/objc-sdk/cmake beside this script)
#   BUILD, PREFIX build and install directories
set -euo pipefail
: "${LLVM_PROJECT:?}" "${CLANG:?}" "${TOOLBIN:?}" "${SYSROOT:?}" "${RESOURCE_DIR:?}" "${BUILD:?}" "${PREFIX:?}"
WASI_CMAKE=${WASI_CMAKE:-"$(cd "$(dirname "$0")" && pwd)/cmake"}

FLAGS="--target=wasm32-wasip1-threads -pthread -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false --sysroot=$SYSROOT -resource-dir=$RESOURCE_DIR"
rm -rf "$BUILD"
# UNIX=ON: CMake's WASI platform file sets no UNIX, and the runtimes stop on "Unable to determine platform" without it.
# *_HIDE_SYMBOLS and *_HERMETIC_STATIC_LIBRARY: the default export macros expand to __declspec, which wasm rejects.
# LIBCXX_ABI_VERSION=2 and LIBCXX_HAS_MUSL_LIBC: Swift's wasm runtime (libswiftCore.a) is compiled against the
# libc++ that build-script makes with these, and refers to std::__2 symbols, which an ABI 1 libc++ lacks.
cmake -S "$LLVM_PROJECT/runtimes" -B "$BUILD" -G Ninja \
  -DCMAKE_SYSTEM_NAME=WASI -DCMAKE_SYSTEM_PROCESSOR=wasm32 -DCMAKE_BUILD_TYPE=Release -DUNIX=ON \
  -DCMAKE_MODULE_PATH="$WASI_CMAKE" \
  -DCMAKE_C_COMPILER="$CLANG" -DCMAKE_CXX_COMPILER="$CLANG++" \
  -DCMAKE_AR="$TOOLBIN/llvm-ar" -DCMAKE_RANLIB="$TOOLBIN/llvm-ranlib" \
  -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON \
  -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" \
  -DLIBUNWIND_ENABLE_SHARED=OFF -DLIBUNWIND_ENABLE_THREADS=ON -DLIBUNWIND_USE_COMPILER_RT=ON -DLIBUNWIND_HIDE_SYMBOLS=ON \
  -DLIBCXXABI_HERMETIC_STATIC_LIBRARY=ON -DLIBCXX_HERMETIC_STATIC_LIBRARY=ON \
  -DLIBCXXABI_ENABLE_SHARED=OFF -DLIBCXXABI_ENABLE_EXCEPTIONS=ON -DLIBCXXABI_USE_LLVM_UNWINDER=ON \
  -DLIBCXXABI_ENABLE_THREADS=ON -DLIBCXXABI_HAS_PTHREAD_API=ON -DLIBCXXABI_USE_COMPILER_RT=ON \
  -DLIBCXX_ENABLE_SHARED=OFF -DLIBCXX_ENABLE_EXCEPTIONS=ON -DLIBCXX_ENABLE_THREADS=ON -DLIBCXX_HAS_PTHREAD_API=ON \
  -DLIBCXX_ENABLE_FILESYSTEM=ON -DLIBCXX_ENABLE_EXPERIMENTAL_LIBRARY=OFF -DLIBCXX_CXX_ABI=libcxxabi \
  -DLIBCXX_ABI_VERSION=2 -DLIBCXX_HAS_MUSL_LIBC=ON \
  -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
  -DLIBCXXABI_INCLUDE_TESTS=OFF -DLIBUNWIND_INCLUDE_TESTS=OFF
ninja -C "$BUILD" install
# libunwind's assembly files hold no WebAssembly code and build for the host (with the wasm target clang stops on
# "Unsupported target"), so libunwind.a would ship host objects. Remove them.
while IFS= read -r member; do
  "$TOOLBIN/llvm-ar" d "$PREFIX/lib/libunwind.a" "$member"
done < <("$TOOLBIN/llvm-ar" t "$PREFIX/lib/libunwind.a" | grep '\.S\.o$' || true)
for lib in libc++.a libc++abi.a libunwind.a; do
  [ -f "$PREFIX/lib/$lib" ] || { echo "build-eh-runtimes: $PREFIX/lib/$lib was not installed" >&2; exit 1; }
done
echo "installed libc++, libc++abi and libunwind with WebAssembly exceptions under $PREFIX"
