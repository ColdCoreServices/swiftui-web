#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"
: "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}" "${GH_TOKEN:?}"

checksum="$(cut -d' ' -f1 "$TAR.sha256")"
notes="$OUT/release-notes.md"
{
  echo "The Swift SDK \`$SDK_ID\` with compilers for Linux x86_64."
  echo
  echo "The WebAssembly half is swift-objc-wasm $OBJC_TAG ($OBJC_COMMIT), as published. The host tools are built"
  echo "here from $SWIFT_TAG with the patch series of that commit."
  echo
  echo '```sh'
  echo "swift sdk install https://github.com/$GITHUB_REPOSITORY/releases/download/$RELEASE_TAG/$(basename "$TAR") \\"
  echo "  --checksum $checksum"
  echo '```'
  echo
  echo "VERSION:"
  echo '```'
  cat "$BUNDLE/VERSION"
  echo '```'
} > "$notes"

# Do not upload over a published file (`gh release upload --clobber`), and do not delete a release to publish
# it again: simflow pins this file's sha256 in toolchain.env, so a replaced file makes every build fail at
# `swift sdk install` until that pin moves. Publish the next revision.
gh release create "$RELEASE_TAG" "$TAR" "$TAR.sha256" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
  --title "Objective-C SDK for Linux ${OBJC_TAG#v}-$REVISION" --notes-file "$notes"
