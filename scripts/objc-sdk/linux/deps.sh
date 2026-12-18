#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"

# Do not add libedit-dev, libxml2-dev or libzstd-dev: the compiler build links every library whose headers it
# finds, and check.sh then refuses the bundle, because simflow's runners do not have those libraries.
export DEBIAN_FRONTEND=noninteractive
"$here/../../apt-install.sh" build-essential clang cmake ninja-build python3 python3-distutils python3-setuptools \
  git curl ca-certificates gnupg unzip zstd jq patchelf ccache uuid-dev zlib1g-dev pkg-config rsync file gh \
  libcurl4 libxml2 libedit2 libsqlite3-0 libncurses6 tzdata

mkdir -p "$WORK"
free_gb="$(df --output=avail -BG "$WORK" | tail -n 1 | tr -dc '0-9')"
[ "$free_gb" -ge 45 ] || fail "$WORK has ${free_gb}G free, and the compiler build needs 45G"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/swiftly.tar.gz" "https://download.swift.org/swiftly/linux/swiftly-$SWIFTLY_VERSION-x86_64.tar.gz"
echo "$SWIFTLY_SHA256  $tmp/swiftly.tar.gz" | sha256sum -c -
tar -xzf "$tmp/swiftly.tar.gz" -C "$tmp"
SHELL=/bin/sh "$tmp/swiftly" init --skip-install --no-modify-profile --assume-yes
set +u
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
