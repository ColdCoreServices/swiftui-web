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
  echo
  echo "A program built with it runs only in an engine with WebAssembly exception handling (exnref) and wasi-threads,"
  echo "and imports a shared memory of at most 1 GiB: for example \`wasmtime run -W exceptions=y,threads=y,shared-memory=y"
  echo "-S threads=y\`. A browser also needs cross-origin isolation (the COOP and COEP headers) before it allows the"
  echo "shared memory."
  echo
  echo "Swift code built with it keeps the exception handlers of the C and Objective-C header functions it inlines. Two"
  echo "limits: C++ interop compiles but does not link yet (the SDK has no libswiftCxx), and in code compiled with it a"
  echo "Swift frame does not trap a C++ or Objective-C exception that reaches it, as on Windows; and SourceKit-LSP's"
  echo "sourcekitd stops when it builds a clang module for this SDK (on Linux SourceKit-LSP exits with it), because"
  echo "sourcekitd ignores the toolset's \`-Xllvm\` options."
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
    echo
    echo '```'
    tar -xzOf "$tar" "$SDK_ID.artifactbundle/VERSION"
    echo '```'
  done
} > "$notes"

# Do not upload over a published file (`gh release upload --clobber`), and do not delete a release to publish it
# again: simflow pins these files' sha256 in toolchain.env, so a replaced file makes every build fail at
# `swift sdk install` until that pin moves. Publish the next revision.
gh release create "$RELEASE_TAG" "${files[@]}" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" \
  --title "Objective-C SDK with threads ${OBJC_TAG#v}-$REVISION" --notes-file "$notes"
