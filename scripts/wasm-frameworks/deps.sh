#!/usr/bin/env bash
# deps.sh: what build.sh needs in the debian:bookworm container: Debian's packages, swiftly, Swift $SWIFT_VERSION and the
# Objective-C SDK. It stops first when the release this run would publish exists already.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
: "${SWIFT_VERSION:?}" "${SWIFTLY_VERSION:?}" "${SWIFTLY_SHA256:?}" "${SWIFTLY_HOME_DIR:?}" "${SDK_URL:?}" "${SDK_SHA256:?}"
: "${RELEASE_TAG:?}" "${GITHUB_REPOSITORY:?}" "${GH_TOKEN:?}"
export DEBIAN_FRONTEND=noninteractive
"$here/../apt-install.sh" --no-install-recommends ca-certificates curl git gnupg gh python3 tzdata
# Do not move this check after the build: release.sh never replaces a published release, so the build would be wasted.
if gh release view "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  echo "wasm-frameworks: the release $RELEASE_TAG exists; dispatch this workflow with the next revision" >&2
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
swiftly install "$SWIFT_VERSION" --use --assume-yes --post-install-file "$tmp/packages.sh"
if [ -s "$tmp/packages.sh" ]; then bash "$tmp/packages.sh"; fi
"$here/../swift-retry-crash.sh" swift sdk install "$SDK_URL" --checksum "$SDK_SHA256"
