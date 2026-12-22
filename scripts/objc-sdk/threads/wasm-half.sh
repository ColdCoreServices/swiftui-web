#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export VARIANT=threads
. "$here/../common.sh"

build_host=linux-x86_64
pkg="$BUILD_ROOT/wasmswiftsdk-$build_host/Toolchains/$TRIPLE/usr/lib/swift_static"
foundation="$BUILD_ROOT/wasmswiftsdk-$build_host/foundation/$TRIPLE"
sysroot="$BUILD_ROOT/wasi-sysroot/$CLANG_TRIPLE/sysroot"
parts="$OUT/parts"
for dir in "$pkg/wasi" "$foundation/lib" "$sysroot/lib/$CLANG_TRIPLE" "$parts/eh-runtimes/lib" "$parts/libobjc/install/lib" \
  "$parts/libxml2/lib/$CLANG_TRIPLE"; do
  [ -d "$dir" ] || fail "$dir is missing; run threads/build.sh first"
done

up="$(upstream_bundle)"
up_static="$up/$UPSTREAM_SDK_ID/wasm32-unknown-wasip1/swift.xctoolchain/usr/lib/swift_static"
series="$(upstream_patch_series)"
check_upstream_series "$up" "$series"

T="$OUT/wasm-half/$TRIPLE"
S="$T/swift.xctoolchain/usr/lib/swift_static"
lib="$T/WASI.sdk/lib/$CLANG_TRIPLE"
rm -rf "$OUT/wasm-half" && mkdir -p "$S"
# bundle.sh checks the Mac tools' bundle against this; the Mac has no $OBJC checkout to read the patches from.
echo "$series" > "$OUT/wasm-half/upstream-patch-series"

# Remove build-script's libc++ headers from both include/c++ and include/$CLANG_TRIPLE/c++: its __config_site turns
# exceptions off, and a copy left in either directory can shadow the exceptions build's headers.
cp -R "$sysroot" "$T/WASI.sdk"
rm -f "$lib"/libc++*.a "$lib/libc++.modules.json"
rm -rf "$T/WASI.sdk/include/c++" "$T/WASI.sdk/include/$CLANG_TRIPLE/c++" "$T/WASI.sdk/share/libc++"
cp "$parts/eh-runtimes/lib/libc++.a" "$parts/eh-runtimes/lib/libc++abi.a" "$parts/eh-runtimes/lib/libunwind.a" "$lib/"
cp -R "$parts/eh-runtimes/include/c++" "$T/WASI.sdk/include/"

cp -R "$up_static/." "$S/"
rm -rf "$S/wasi" "$S/shims" "$S/embedded" "$S/clang/lib"
cp -R "$pkg/wasi" "$pkg/shims" "$S/"
cp -R "$pkg/clang/lib" "$S/clang/"

# Do not drop this copy as a duplicate: build-script builds swift-foundation for the threads triple but does not
# install its modules, so the SDK has no Foundation without it.
for name in FoundationEssentials FoundationInternationalization _FoundationCollections; do
  rm -rf "$S/wasi/$name.swiftmodule" && mkdir -p "$S/wasi/$name.swiftmodule"
  for ext in swiftmodule swiftdoc swiftinterface private.swiftinterface swiftsourceinfo; do
    if [ -f "$foundation/swift/$name.$ext" ]; then
      cp "$foundation/swift/$name.$ext" "$S/wasi/$name.swiftmodule/$TRIPLE.$ext"
    fi
  done
  [ -f "$S/wasi/$name.swiftmodule/$TRIPLE.swiftmodule" ] || fail "the threads Foundation build made no $name.swiftmodule"
  cp "$foundation/lib/lib$name.a" "$S/wasi/"
done
for name in _FoundationCShims _FoundationICU; do
  cp "$foundation/lib/lib$name.a" "$S/wasi/"
done

# Keep libobjc.a in both directories: swiftc links from swift_static/wasi, and clang's -lobjc searches only lib/$CLANG_TRIPLE.
objc="$parts/libobjc/install"
cp -R "$objc/include/objc" "$objc/include/Block" "$T/WASI.sdk/include/"
cp "$objc/include/Block.h" "$T/WASI.sdk/include/"
cp "$objc/lib/libobjc.a" "$S/wasi/"
cp "$objc/lib/libobjc.a" "$lib/"

rm -rf "$T/WASI.sdk/include/libxml2" "$T/WASI.sdk/include/libxml" "$lib/libxml2.a" "$lib/pkgconfig/libxml-2.0.pc" \
  "$lib/cmake"/libxml2-*
cp -R "$parts/libxml2/include/libxml2/libxml" "$T/WASI.sdk/include/libxml"
mkdir -p "$T/WASI.sdk/include/libxml2"
cp "$OBJC/sdk/libxml2/module.modulemap" "$T/WASI.sdk/include/libxml2/"
cp "$parts/libxml2/lib/$CLANG_TRIPLE/libxml2.a" "$lib/"
count="$(find "$T" -name libxml2.a | wc -l | tr -d ' ')"
[ "$count" = 1 ] || fail "expected one libxml2.a in the SDK, found $count"

# toolset.json holds no comments. Do not drop swiftCompiler's -Xllvm -wasm-enable-eh and -wasm-use-legacy-eh=false as
# copies of cCompiler's options: SwiftPM passes cCompiler's options to swiftc as -Xcc, so the clang importer builds
# its modules with the wasm exception model, and swift-frontend never applies clang's -mllvm, so without the pair LLVM's
# WebAssembly target aborts. With patches/llvm-project/0004 the pair also keeps the exception handlers that Swift's
# objects get from header inline functions. Change it together with -fwasm-exceptions and -wasm-use-legacy-eh in
# cCompiler and cxxCompiler.
cp "$here/toolset.json" "$T/toolset.json"
cat > "$T/swift-sdk.json" <<JSON
{
  "schemaVersion" : "4.0",
  "targetTriples" : {
    "$TRIPLE" : {
      "sdkRootPath" : "WASI.sdk",
      "swiftResourcesPath" : "swift.xctoolchain/usr/lib/swift_static",
      "swiftStaticResourcesPath" : "swift.xctoolchain/usr/lib/swift_static",
      "toolsetPaths" : [
        "toolset.json"
      ]
    }
  }
}
JSON

git -C "$SRC/llvm-project" diff "$SWIFT_TAG" -- clang llvm > "$OUT/wasm-half/clang.patch"
[ -s "$OUT/wasm-half/clang.patch" ] || fail "llvm-project has no changes from $SWIFT_TAG, so the clang patches were not applied"
cp "$OBJC/LICENSE.txt" "$OBJC/NOTICE.txt" "$OBJC/THIRD_PARTY_NOTICES.md" "$OUT/wasm-half/"
tar -C "$OUT" -czf "$OUT/wasm-half.tar.gz" wasm-half
echo "the WebAssembly half: $(du -sh "$T" | cut -f1); $(ls "$S/wasi" | wc -l | tr -d ' ') entries in swift_static/wasi"
