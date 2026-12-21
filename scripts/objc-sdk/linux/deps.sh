#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"

# Do not let apt add the headers of libedit, libxml2 or libzstd: swift's and LLVM's CMake use each one they find,
# and check.sh then refuses the bundle. --no-install-recommends keeps Debian's clang-14 from pulling in
# llvm-14-dev, which depends on libxml2-dev, libtinfo-dev and libz3-dev.
export DEBIAN_FRONTEND=noninteractive
"$here/../../apt-install.sh" --no-install-recommends build-essential clang cmake ninja-build python3 \
  python3-distutils python3-setuptools git curl ca-certificates gnupg unzip zstd jq patchelf ccache uuid-dev \
  zlib1g-dev pkg-config rsync file gh libcurl4 libxml2 libedit2 libsqlite3-0 libncurses6 tzdata

mkdir -p "$WORK"
free_gb="$(df --output=avail -BG "$WORK" | tail -n 1 | tr -dc '0-9')"
[ "$free_gb" -ge 45 ] || fail "$WORK has ${free_gb}G free, and the compiler build needs 45G"

# Do not move these checks into assemble.sh or release.sh: there a wrong OBJC_SHA256, or a release that exists
# already, fails only after the 3-4 hour compiler build.
mkdir -p "$OUT"
curl -fsSL --retry 3 -o "$OUT/upstream.tar.gz" "$UPSTREAM_ASSET"
echo "$OBJC_SHA256  $OUT/upstream.tar.gz" | sha256sum -c -
if [ -n "${GITHUB_REPOSITORY:-}" ] && [ "${PUBLISH:-true}" = true ]; then
  : "${GH_TOKEN:?the deps step needs GH_TOKEN to look for the release $RELEASE_TAG}"
  if gh release view "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
    fail "the release $RELEASE_TAG exists; raise REVISION to publish a new build"
  fi
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/swiftly.tar.gz" "https://download.swift.org/swiftly/linux/swiftly-$SWIFTLY_VERSION-x86_64.tar.gz"
echo "$SWIFTLY_SHA256  $tmp/swiftly.tar.gz" | sha256sum -c -
tar -xzf "$tmp/swiftly.tar.gz" -C "$tmp"
SHELL=/bin/sh "$tmp/swiftly" init --skip-install --no-modify-profile --assume-yes
set +u
# shellcheck disable=SC1091
. "$SWIFTLY_HOME_DIR/env.sh"
set -u
swiftly install "$SWIFT_VERSION" --use --assume-yes --post-install-file "$tmp/packages.sh"
if [ -s "$tmp/packages.sh" ]; then
  echo "swiftly lists system packages this toolchain may need:"
  cat "$tmp/packages.sh"
fi

use_stock_toolchain
"$STOCK_USR/bin/swift" --version
[ -x "$STOCK_USR/bin/wasmkit" ] || fail "the Swift $SWIFT_VERSION toolchain has no wasmkit, which check.sh runs the test programs with"
for tool in swift-driver swift-help; do
  [ -x "$STOCK_USR/bin/$tool" ] || fail "the Swift $SWIFT_VERSION toolchain has no $tool, which assemble.sh ships"
  while IFS= read -r problem; do
    fail "the stock $tool $problem"
  done < <(outside_libraries "$STOCK_USR/bin/$tool" "$STOCK_USR")
done
[ -d "$STOCK_USR/lib/swift/host/plugins" ] ||
  fail "the Swift $SWIFT_VERSION toolchain has no lib/swift/host/plugins, which assemble.sh ships"
