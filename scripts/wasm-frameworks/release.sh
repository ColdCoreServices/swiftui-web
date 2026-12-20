#!/usr/bin/env bash
# release.sh <out-dir>: publishes build.sh's bundle in <out-dir> as the release $RELEASE_TAG, at this commit.
set -euo pipefail
out="${1:?usage: release.sh <out-dir>}"
: "${RELEASE_TAG:?}" "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}" "${GH_TOKEN:?}" "${SDK_ID:?}"
tar="$out/swiftui-web-wasm.tar.gz"
checksum="$(cut -d' ' -f1 "$tar.sha256")"
notes="$out/release-notes.md"
{
  echo "The products of scripts/wasm-frameworks/products.txt at $GITHUB_SHA, compiled for WebAssembly with $SDK_ID."
  echo "simflow pins it in packages/ios-runtime/toolchain.env:"
  echo
  echo '```sh'
  echo "FRAMEWORKS_COMMIT=$GITHUB_SHA"
  echo "FRAMEWORKS_PREBUILT_URL=https://github.com/$GITHUB_REPOSITORY/releases/download/$RELEASE_TAG/$(basename "$tar")"
  echo "FRAMEWORKS_PREBUILT_SHA256=$checksum"
  echo '```'
} > "$notes"
# Do not upload over a published file, and do not delete a release to publish it again: simflow pins this file's sha256,
# so a replaced file fails every simflow build until that pin moves. Publish the next revision.
gh release create "$RELEASE_TAG" "$tar" "$tar.sha256" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
  --title "$RELEASE_TAG" --notes-file "$notes"
