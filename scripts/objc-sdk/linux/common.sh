: "${WORK:?}" "${OBJC_TAG:?}" "${OBJC_COMMIT:?}" "${OBJC_SHA256:?}" "${REVISION:?}"

fail() {
  echo "objc-sdk-linux: $*" >&2
  exit 1
}

[[ "$OBJC_TAG" =~ ^v[0-9]+(\.[0-9]+)*$ ]] || fail "OBJC_TAG must look like v0.1.8, not $OBJC_TAG"
[[ "$OBJC_COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "OBJC_COMMIT must be a full commit id of 40 hex digits, not $OBJC_COMMIT"
[[ "$OBJC_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail "OBJC_SHA256 must be a sha256 of 64 hex digits, not $OBJC_SHA256"
[[ "$REVISION" =~ ^[0-9]+$ ]] || fail "REVISION must be a number, not $REVISION"

SWIFT_VERSION=6.3.3
SWIFT_TAG="swift-$SWIFT_VERSION-RELEASE"
SWIFT_SCHEME=release/6.3
UPSTREAM_SDK_ID="${SWIFT_TAG}_wasm-objc"
SWIFTLY_VERSION=1.2.0
SWIFTLY_SHA256=0b26b568811404374c7d7f07276b6aad4145db5d1893a45f307de6a94ca8d9c3

VARIANT="${VARIANT:-}"
case "$VARIANT" in
  "")
    SDK_ID="$UPSTREAM_SDK_ID"
    TRIPLE=wasm32-unknown-wasip1
    RELEASE_TAG="objc-sdk-linux-${OBJC_TAG#v}-$REVISION"
    ;;
  threads)
    SDK_ID="${SWIFT_TAG}_wasm-objc-threads"
    TRIPLE=wasm32-unknown-wasip1-threads
    RELEASE_TAG="objc-sdk-threads-${OBJC_TAG#v}-$REVISION"
    ;;
  *) fail "VARIANT must be empty or threads, not $VARIANT" ;;
esac
# Do not use TRIPLE in sysroot paths or --target: the WASI sysroot's directories and clang use the short triple.
CLANG_TRIPLE="${TRIPLE/-unknown-/-}"

OBJC="$WORK/objc"
SRC="$WORK/src"
BUILD_ROOT="$SRC/build/objc-wasm"
SWIFT_BUILD="$BUILD_ROOT/swift-linux-x86_64"
LLVM_BUILD="$BUILD_ROOT/llvm-linux-x86_64"
OUT="$WORK/out"
BUNDLE="$OUT/$SDK_ID.artifactbundle"
TAR="$BUNDLE.tar.gz"
USR="$BUNDLE/$SDK_ID/$TRIPLE/swift.xctoolchain/usr"
UPSTREAM_ASSET="https://github.com/iamcgn/swift-objc-wasm/releases/download/$OBJC_TAG/$UPSTREAM_SDK_ID.artifactbundle.tar.gz"

# Do not add a library here to make check.sh pass unless bookworm's base system or the swift.org $SWIFT_VERSION
# debian12 toolchain itself loads it: simflow's runners have those and run that toolchain, and a compiler that
# loads any other library starts in this container and fails there with "cannot open shared object file".
# The stock swift-driver, which the bundle ships, loads libncurses, libtinfo and libsqlite3.
SYSTEM_LIBRARIES='^(linux-vdso|ld-linux-x86-64|libc|libm|libdl|libpthread|librt|libstdc\+\+|libgcc_s|libuuid|libz|libncurses|libtinfo|libsqlite3)\.so(\.[0-9]+)*$'

OBJC_SDK_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

export SWIFTLY_HOME_DIR="$WORK/swiftly"
export SWIFTLY_BIN_DIR="$WORK/swiftly/bin"
export SWIFTLY_TOOLCHAINS_DIR="$WORK/swiftly/toolchains"
export CCACHE_DIR="$WORK/ccache"
export CCACHE_MAXSIZE=6G

use_stock_toolchain() {
  local driver
  driver="$(find "$SWIFTLY_TOOLCHAINS_DIR" -type f -path '*/usr/bin/swift-driver' | head -n 1)"
  [ -n "$driver" ] || fail "no swift-driver under $SWIFTLY_TOOLCHAINS_DIR; run deps.sh first"
  STOCK_USR="${driver%/bin/swift-driver}"
  # Do not source swiftly's env.sh in place of this line: swift's CMake takes the toolchain's library directory
  # from the directory of swiftc, swiftly's swiftc is a launcher with no lib directory beside it, and only
  # some of those places in AddSwift.cmake handle swiftly.
  export PATH="$STOCK_USR/bin:$PATH"
}

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

is_loadable_elf() {
  [ -f "$1" ] && [ ! -L "$1" ] && file -b "$1" | grep -Eq '^ELF .*(executable|shared object)'
}

outside_libraries() {
  local file="$1" root="$2" name arrow path rest
  if file -b "$file" | grep -q 'statically linked'; then
    return 0
  fi
  while read -r name arrow path rest; do
    if [ "$arrow" != "=>" ]; then
      name="$(basename "$name")"
      path=""
    fi
    if [ "$path" = "not" ]; then
      echo "needs $name, and nothing provides it"
    elif [[ "$path" != "$root"/* ]] && [[ ! "$name" =~ $SYSTEM_LIBRARIES ]]; then
      echo "loads $name from ${path:-the system}, which SYSTEM_LIBRARIES in common.sh does not allow"
    fi
  done < <(ldd "$file")
}

check_bundle_stands_alone() {
  local bad=0 link target file runpath entry problem tool version
  while IFS= read -r -d '' link; do
    target="$(realpath -m "$link")"
    if [[ "$target" != "$BUNDLE"/* ]] || [ ! -e "$target" ]; then
      echo "check: $link points at $(readlink "$link"), which is not a file of the bundle" >&2
      bad=1
    fi
  done < <(find "$USR/bin" "$USR/lib/swift/host" "$USR/lib/swift/linux" -type l -print0)

  while IFS= read -r -d '' file; do
    if ! is_loadable_elf "$file"; then
      continue
    fi
    runpath="$(patchelf --print-rpath "$file")"
    for entry in ${runpath//:/ }; do
      # shellcheck disable=SC2016
      if [[ "$entry" != '$ORIGIN'* ]]; then
        echo "check: $file searches $entry, a directory of the build machine" >&2
        bad=1
      fi
    done
    while IFS= read -r problem; do
      echo "check: $file $problem" >&2
      bad=1
    done < <(outside_libraries "$file" "$BUNDLE")
  done < <(find "$USR/bin" "$USR/lib/swift/host" "$USR/lib/swift/linux" -type f -print0)
  [ "$bad" = 0 ] || fail "the bundle does not stand alone; see the lines above"
  echo "PASS every tool of the bundle loads only the bundle and the libraries of simflow's runners"

  for tool in swift-frontend swiftc clang wasm-ld llvm-ar; do
    version="$("$USR/bin/$tool" --version)"
    echo "$tool: ${version%%$'\n'*}"
  done
}

prepare_sources() {
  [ -d "$OBJC/.git" ] || git clone --quiet https://github.com/iamcgn/swift-objc-wasm.git "$OBJC"
  git -C "$OBJC" checkout --quiet --force --detach "$OBJC_COMMIT"
  git -C "$OBJC" clean -fdq
  [ "$(git -C "$OBJC" rev-parse "$OBJC_TAG^{commit}")" = "$OBJC_COMMIT" ] ||
    fail "swift-objc-wasm's tag $OBJC_TAG does not name commit $OBJC_COMMIT"
  if [ "$VARIANT" = threads ]; then
    git -C "$OBJC" apply "$OBJC_SDK_SCRIPTS/patches/swift-objc-wasm"/*.patch
  fi

  mkdir -p "$SRC"
  (
    cd "$SRC" || exit 1
    [ -d swift/.git ] || git clone --quiet --depth 1 --branch "$SWIFT_TAG" https://github.com/swiftlang/swift.git swift
    python3 "$OBJC_SDK_SCRIPTS/linux/checkout.py" "$SRC" "$SWIFT_TAG" "$SWIFT_SCHEME"

    export GIT_AUTHOR_NAME=objc-sdk-linux GIT_AUTHOR_EMAIL=objc-sdk-linux@users.noreply.github.com
    export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
    series="swift-objc-wasm $OBJC_TAG patch series${VARIANT:+ and the $VARIANT patches}"
    for repo in swift llvm-project; do
      if [ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$repo" rev-parse "$SWIFT_TAG^{commit}")" ]; then
        # Do not use `git am` here: swift/0001-0003 and llvm-project/0001 are plain `git diff` files with no mail
        # header, and `git am` stops on them with "Patch format detection failed."
        git -C "$repo" apply --3way "$OBJC/patches/$repo"/*.patch
        if [ "$VARIANT" = threads ] && [ -d "$OBJC_SDK_SCRIPTS/patches/$repo" ]; then
          git -C "$repo" apply --3way "$OBJC_SDK_SCRIPTS/patches/$repo"/*.patch
        fi
        git -C "$repo" add -A
        git -C "$repo" commit --quiet -m "$series"
      fi
      [ "$(git -C "$repo" log -1 --format=%s)" = "$series" ] ||
        fail "$SRC/$repo holds another build's patches, not \"$series\"; remove $SRC and build again"
    done
  )
  python3 "$OBJC/toolchain/apply-patches.py" "$SRC"
  if [ "$VARIANT" = threads ]; then
    python3 "$OBJC/toolchain/apply-stdlib-patches.py" "$SRC"
  fi
}

# Keep --release, --no-assertions, the stdlib flags and the skips that name no Apple platform equal to COMMON_ARGS
# in swift-objc-wasm's toolchain/common.sh: the WebAssembly half of the bundle was built by a compiler with those
# flags, and a compiler with assertions on stops on app code that the Mac bundle builds. Do not copy the rest: this
# build has no AArch64 target, no Apple platform to skip and no macOS SDK, builds with the stock toolchain
# (hosttools, no early driver), and turns off libedit, libxml2 and zstd so that no tool loads a library that
# SYSTEM_LIBRARIES in common.sh does not allow. Keep SWIFT_BUILD_STDLIB_CXX_MODULE off while the host stdlib is
# off: on Linux its libstdcxx module map depends on the target swift-stdlib-linux, and CMake stops without it.
# Keep --skip-build-linux, the Linux twin of COMMON_ARGS's --skip-build-osx: without it build-script asks ninja
# for swift-test-stdlib-linux-x86_64, a target that CMake does not make while the stdlib flags are off.
run_build_script() {
  (
    cd "$SRC" || exit 1
    nice -n 19 ./swift/utils/build-script \
      --release --no-assertions --build-subdir objc-wasm --reconfigure \
      --skip-build-linux --bootstrapping=hosttools --skip-early-swift-driver \
      --skip-build-benchmarks --skip-test-swift --skip-test-cmark --skip-build-compiler-rt \
      --build-swift-dynamic-stdlib=0 --build-swift-dynamic-sdk-overlay=0 \
      --build-swift-static-stdlib=0 --build-swift-static-sdk-overlay=0 --build-swift-libexec=0 \
      --llvm-targets-to-build="X86;WebAssembly" \
      --cmake-c-launcher="$(command -v ccache)" --cmake-cxx-launcher="$(command -v ccache)" \
      --extra-cmake-options="-DLLVM_PARALLEL_LINK_JOBS=1 -DSWIFT_PARALLEL_LINK_JOBS=1 -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZSTD=OFF -DSWIFT_BUILD_STDLIB_CXX_MODULE=FALSE" \
      --jobs "$(nproc)" "$@"
  )
  ccache --show-stats
  for tool in "$SWIFT_BUILD/bin/swift-frontend" "$LLVM_BUILD/bin/clang-21" "$LLVM_BUILD/bin/lld" "$LLVM_BUILD/bin/llvm-ar"; do
    [ -x "$tool" ] || fail "the build made no $tool"
  done
}

install_linux_host_tools() {
  mkdir -p "$USR/bin" "$USR/lib/swift/linux"
  cp "$SWIFT_BUILD/bin/swift-frontend" "$LLVM_BUILD/bin/clang-21" "$LLVM_BUILD/bin/lld" "$LLVM_BUILD/bin/llvm-ar" "$USR/bin/"
  for tool in llvm-nm llvm-objdump llvm-dwarfdump llvm-lipo; do
    cp "$LLVM_BUILD/bin/$tool" "$USR/bin/"
  done
  cp "$STOCK_USR/bin/swift-driver" "$STOCK_USR/bin/swift-help" "$USR/bin/"
  cp -RL "$SWIFT_BUILD/lib/swift/host" "$USR/lib/swift/"
  cp -RL "$STOCK_USR/lib/swift/host/plugins" "$USR/lib/swift/host/"
  cp -RL "$LLVM_BUILD/lib/clang" "$USR/lib/"

  local queue=() file needed source dir linux host
  while IFS= read -r -d '' file; do
    if is_loadable_elf "$file"; then
      queue+=("$file")
    fi
  done < <(find "$USR/bin" "$USR/lib/swift/host" -type f -print0)
  while [ "${#queue[@]}" -gt 0 ]; do
    file="${queue[0]}"
    queue=("${queue[@]:1}")
    for needed in $(patchelf --print-needed "$file"); do
      if [[ "$needed" =~ $SYSTEM_LIBRARIES ]] || [ -e "$USR/lib/swift/host/$needed" ] ||
        [ -e "$USR/lib/swift/host/compiler/$needed" ] || [ -e "$USR/lib/swift/linux/$needed" ]; then
        continue
      fi
      source=""
      for dir in "$STOCK_USR/lib/swift/linux" "$STOCK_USR/lib/swift/host" "$STOCK_USR/lib"; do
        if [ -f "$dir/$needed" ]; then
          source="$dir/$needed"
          break
        fi
      done
      [ -n "$source" ] || fail "$file needs $needed, which is in no directory of the build or of the Swift $SWIFT_VERSION toolchain"
      cp -L "$source" "$USR/lib/swift/linux/$needed"
      queue+=("$USR/lib/swift/linux/$needed")
    done
  done

  while IFS= read -r -d '' file; do
    if is_loadable_elf "$file"; then
      dir="$(dirname "$file")"
      linux="$(realpath --relative-to="$dir" "$USR/lib/swift/linux")"
      host="$(realpath --relative-to="$dir" "$USR/lib/swift/host")"
      patchelf --set-rpath "\$ORIGIN:\$ORIGIN/$linux:\$ORIGIN/$host:\$ORIGIN/$host/compiler" "$file"
    fi
  done < <(find "$USR/bin" "$USR/lib/swift/host" "$USR/lib/swift/linux" -type f -print0)

  for alias in clang clang++ clang-cl; do ln -s clang-21 "$USR/bin/$alias"; done
  for alias in wasm-ld ld.lld ld64.lld lld-link; do ln -s lld "$USR/bin/$alias"; done
  ln -s llvm-ar "$USR/bin/llvm-ranlib"
  for alias in swift swift-autolink-extract swift-symbolgraph-extract swift-api-extract swift-cache-tool swift-api-digester; do
    ln "$USR/bin/swift-frontend" "$USR/bin/$alias"
  done
  ln "$USR/bin/swift-driver" "$USR/bin/swiftc"
}
