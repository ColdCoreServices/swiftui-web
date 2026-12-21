#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
export VARIANT=threads
. "$here/../common.sh"
: "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}" "${GH_TOKEN:?}"

files=()
notes="$OUT/release-notes.md"
{
  echo "The Swift SDK \`$SDK_ID\`: $TRIPLE with Objective-C interop, real threads and WebAssembly exceptions."
  echo
  echo "Built from swift-objc-wasm $OBJC_TAG ($OBJC_COMMIT) with this repository's patches in scripts/objc-sdk/patches."
  for host in macos-arm64 linux-x86_64; do
    tar="$OUT/$SDK_ID-$host.artifactbundle.tar.gz"
    [ -f "$tar" ] && [ -f "$tar.sha256" ] || fail "no $host bundle in $OUT"
    (cd "$OUT" && sha256_of -c "$(basename "$tar").sha256" >&2) || fail "$(basename "$tar") does not match its .sha256"
    files+=("$tar" "$tar.sha256")
    echo
    echo "$host:"
    echo '```sh'
    echo "swift sdk install https://github.com/$GITHUB_REPOSITORY/releases/download/$RELEASE_TAG/$(basename "$tar") \\"
    echo "  --checksum $(cut -d' ' -f1 "$tar.sha256")"
    echo '```'
  done
} > "$notes"

# Do not upload over a published file (`gh release upload --clobber`), and do not delete a release to publish it
# again: simflow pins these files' sha256 in toolchain.env, so a replaced file makes every build fail at
# `swift sdk install` until that pin moves. Publish the next revision.
gh release create "$RELEASE_TAG" "${files[@]}" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
  --title "Objective-C SDK with threads ${OBJC_TAG#v}-$REVISION" --notes-file "$notes"
