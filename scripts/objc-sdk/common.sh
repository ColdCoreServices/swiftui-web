: "${WORK:?}" "${OBJC_TAG:?}" "${OBJC_COMMIT:?}" "${OBJC_SHA256:?}" "${REVISION:?}"

fail() {
  echo "objc-sdk: $*" >&2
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
SWIFTLY_MACOS_PKG_SHA256=a1b48692b00ea6902957423473c87bee7c7f3e18c015a4a09317102f6820b987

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
OUT="$WORK/out"
BUNDLE="$OUT/$SDK_ID.artifactbundle"
TAR="$BUNDLE.tar.gz"
USR="$BUNDLE/$SDK_ID/$TRIPLE/swift.xctoolchain/usr"
UPSTREAM_ASSET="https://github.com/iamcgn/swift-objc-wasm/releases/download/$OBJC_TAG/$UPSTREAM_SDK_ID.artifactbundle.tar.gz"

OBJC_SDK_SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

our_patches_sha256() { LC_ALL=C cat "$OBJC_SDK_SCRIPTS"/patches/*/*.patch | sha256_of | cut -d' ' -f1; }
upstream_patch_series() { LC_ALL=C cat "$OBJC"/patches/*/*.patch | sha256_of | cut -d' ' -f1; }

# Fails unless the swift-objc-wasm bundle at $1 names the patch series $2 in its VERSION. OBJC_SHA256 pins the bundle
# and OBJC_COMMIT the patches, so new pins could otherwise pair that bundle's compiler with a standard library built
# from other patches.
check_upstream_series() {
  grep -qxF "patch series sha256: $2" "$1/VERSION" ||
    fail "the patches at $OBJC_COMMIT are not the ones the $OBJC_TAG bundle was built from (see its VERSION file)"
}

# Extracts the archive $1 into the directory $2 through a sibling directory that is renamed only after tar succeeds,
# so an extraction cut off by Ctrl-C or a full disk never passes for a finished one.
extract_whole() {
  rm -rf "$2" "$2.partial" && mkdir -p "$2.partial" && tar -xf "$1" -C "$2.partial" && mv "$2.partial" "$2" ||
    fail "cannot extract $1"
}

# The macOS release that swift-objc-wasm's Mac tools run on: build-script's DARWIN_DEPLOYMENT_VERSION_OSX for
# release/6.3. A Mac tool built without it needs the macOS of the runner that built it.
MACOS_DEPLOYMENT_TARGET=13.0
check_macos_minimum() {
  local minos
  minos="$(vtool -show-build "$1" | awk '$1 == "minos" { print $2; exit }')"
  [ "$minos" = "$MACOS_DEPLOYMENT_TARGET" ] ||
    fail "$1 needs macOS ${minos:-of an unknown version}, not $MACOS_DEPLOYMENT_TARGET like swift-objc-wasm's Mac tools"
}

# Fails unless every Mach-O file under $1/bin and $1/lib (lib/clang holds only headers and wasm libraries) loads its
# libraries through @rpath, @loader_path, @executable_path, /usr/lib or /System, searches no other rpath, and every
# symlink there stays inside $1. Run it on the build runner and in check.sh: the check runner has the same Xcode,
# Homebrew and toolchain paths, so a tool that loads from one of them passes there and fails on a user's Mac.
check_macos_tools_stand_alone() {
  local root bad=0 link target file dep rpath
  root="$(cd "$1" && pwd -P)"
  while IFS= read -r -d '' link; do
    target="$(readlink -f "$link")"
    if [[ "$target" != "$root"/* ]]; then
      echo "check: $link points at $target, outside $root" >&2
      bad=1
    fi
  done < <(find "$root/bin" "$root/lib" -path "$root/lib/clang" -prune -o -type l -print0)
  while IFS= read -r -d '' file; do
    file -b "$file" | grep -q '^Mach-O' || continue
    while read -r dep; do
      case "$dep" in
        @rpath/* | @loader_path/* | @executable_path/* | /usr/lib/* | /System/*) ;;
        *) echo "check: $file loads $dep, from outside the tools and macOS" >&2; bad=1 ;;
      esac
    # Only lines that start with a tab name libraries: a universal file has one header line per architecture.
    done < <(otool -L "$file" | awk '/^\t/ { print $1 }')
    while read -r rpath; do
      case "$rpath" in
        @loader_path* | @executable_path* | /usr/lib/*) ;;
        *) echo "check: $file searches $rpath, a directory of the build machine" >&2; bad=1 ;;
      esac
    done < <(otool -l "$file" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }')
  done < <(find "$root/bin" "$root/lib" -path "$root/lib/clang" -prune -o -type f -print0)
  [ "$bad" = 0 ] || fail "the Mac tools load files from outside the bundle and macOS; see the lines above"
  echo "PASS every Mac tool loads only the bundle and macOS"
}

# Prints the directory of swift-objc-wasm's $OBJC_TAG bundle, downloaded, checked against OBJC_SHA256 and extracted
# into a directory named by that checksum, so a pin change never reuses another release's extraction. Callers run it
# as $(upstream_bundle), where set -e is off, so keep every step's `|| fail`.
upstream_bundle() {
  local tar="$OUT/upstream.tar.gz" dir="$OUT/upstream-$OBJC_SHA256"
  if [ ! -d "$dir/$UPSTREAM_SDK_ID.artifactbundle" ]; then
    mkdir -p "$OUT" || fail "cannot create $OUT"
    if [ ! -f "$tar" ] || ! echo "$OBJC_SHA256  $tar" | sha256_of -c - >/dev/null 2>&1; then
      curl -fsSL --retry 3 -o "$tar" "$UPSTREAM_ASSET" || fail "cannot download $UPSTREAM_ASSET"
    fi
    echo "$OBJC_SHA256  $tar" | sha256_of -c - >&2 || fail "$UPSTREAM_ASSET does not match OBJC_SHA256"
    extract_whole "$tar" "$dir"
  fi
  echo "$dir/$UPSTREAM_SDK_ID.artifactbundle"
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
    subject="swift-objc-wasm $OBJC_TAG patch series"
    # Give both trees the digest of every patch here, not of patches/$repo: patches/swift-objc-wasm/0002 reaches swift
    # through apply-stdlib-patches.py below, which skips a tree it has patched before, so only a changed subject
    # stops an old tree from building with an edited patch.
    if [ "$VARIANT" = threads ]; then
      subject+=" and the threads patches, sha256 $(our_patches_sha256 | cut -c1-12)"
    fi
    for repo in swift llvm-project; do
      ours=()
      if [ "$VARIANT" = threads ] && [ -d "$OBJC_SDK_SCRIPTS/patches/$repo" ]; then
        ours=("$OBJC_SDK_SCRIPTS/patches/$repo"/*.patch)
      fi
      if [ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$repo" rev-parse "$SWIFT_TAG^{commit}")" ]; then
        # Do not use `git am` here: swift/0001-0003 and llvm-project/0001 are plain `git diff` files with no mail
        # header, and `git am` stops on them with "Patch format detection failed."
        git -C "$repo" apply --3way "$OBJC/patches/$repo"/*.patch
        if [ "${#ours[@]}" -gt 0 ]; then
          git -C "$repo" apply --3way "${ours[@]}"
        fi
        git -C "$repo" add -A
        git -C "$repo" commit --quiet -m "$subject"
      fi
      [ "$(git -C "$repo" log -1 --format=%s)" = "$subject" ] ||
        fail "$SRC/$repo holds another build's patches, not \"$subject\"; run git -C $SRC/$repo reset --hard $SWIFT_TAG and git -C $SRC/$repo clean -fd, then build again"
    done
  )
  python3 "$OBJC/toolchain/apply-patches.py" "$SRC"
  if [ "$VARIANT" = threads ]; then
    python3 "$OBJC/toolchain/apply-stdlib-patches.py" "$SRC"
  fi
}
