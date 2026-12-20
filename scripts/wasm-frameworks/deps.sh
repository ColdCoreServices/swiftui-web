#!/usr/bin/env bash
# deps.sh: what build.sh needs in the debian:bookworm container: Debian's packages, swiftly, Swift $SWIFT_VERSION and the
# Objective-C SDK. It stops first when the release this run would publish exists already.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
: "${SWIFT_VERSION:?}" "${SWIFTLY_VERSION:?}" "${SWIFTLY_SHA256:?}" "${SWIFTLY_HOME_DIR:?}" "${SDK_URL:?}" "${SDK_SHA256:?}"
: "${RELEASE_TAG:?}" "${GITHUB_REPOSITORY:?}" "${GH_TOKEN:?}"
[[ "$RELEASE_TAG" =~ ^wasm-frameworks-[0-9a-f]{40}-[0-9]+$ ]] ||
  { echo "wasm-frameworks: the revision must be a number; RELEASE_TAG is '$RELEASE_TAG'" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive
"$here/../apt-install.sh" --no-install-recommends ca-certificates curl git gnupg gh python3 tzdata
# Do not move this check after the build: release.sh never replaces a published release, so the build would be wasted.
if lookup="$(gh release view "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" 2>&1 >/dev/null)"; then
  echo "wasm-frameworks: the release $RELEASE_TAG exists; dispatch this workflow with the next revision" >&2
  exit 1
elif [ "$lookup" != "release not found" ]; then
  echo "wasm-frameworks: could not look up the release $RELEASE_TAG: $lookup" >&2
  exit 1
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
# Do not add --use: in the checkout it rewrites the tracked .swift-version with SWIFT_VERSION, so a commit that names
# another release would build with this one and its bundle's manifest would say so.
swiftly install "$SWIFT_VERSION" --assume-yes --post-install-file "$tmp/packages.sh"
if [ -s "$tmp/packages.sh" ]; then
  # Keep the here-string: swiftly writes this file with no final newline, and read returns 1 on input that ends without
  # one, which set -e turns into a silent exit.
  read -r -a missing <<<"$(sed -n 's/^apt-get -y install //p' "$tmp/packages.sh")"
  if [ "${#missing[@]}" -eq 0 ]; then
    echo "wasm-frameworks: swiftly's post-install file is not one apt-get install line:" >&2
    cat "$tmp/packages.sh" >&2
    exit 1
  fi
  "$here/../apt-install.sh" --no-install-recommends "${missing[@]}"
fi
# Do not call swift through swiftly's proxy: the proxy exits 1 when swift dies on a signal, and swift-retry-crash.sh
# retries only on exit 139.
PATH="$(swiftly use --print-location)/usr/bin:$PATH"
"$here/../swift-retry-crash.sh" swift sdk install "$SDK_URL" --checksum "$SDK_SHA256"
