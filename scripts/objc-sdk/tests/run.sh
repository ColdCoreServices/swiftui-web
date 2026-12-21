#!/usr/bin/env bash
# run.sh <sdk-target-dir> <wasmtime>: builds each C, C++, Objective-C and Objective-C++ program in this directory with
# the threads SDK whose target directory (<bundle>/<sdk id>/wasm32-unknown-wasip1-threads) is given, using the
# compiler and linker options of its toolset.json, and runs it under that wasmtime with threads and exceptions on.
# Prints a PASS or FAIL line per program and exits 1 when any fails. TEST_SECONDS (default 120) stops a program that
# hangs.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
T="$(cd "${1:?usage: run.sh <sdk-target-dir> <wasmtime>}" && pwd)"
wasmtime="${2:?usage: run.sh <sdk-target-dir> <wasmtime>}"
usr="$T/swift.xctoolchain/usr"

toolset_options() {
  python3 -c 'import json, sys; print("\n".join(json.load(open(sys.argv[1]))[sys.argv[2]].get("extraCLIOptions", [])))' \
    "$T/toolset.json" "$1"
}
c_options=() cxx_options=() link_options=()
while IFS= read -r option; do c_options+=("$option"); done < <(toolset_options cCompiler)
while IFS= read -r option; do cxx_options+=("$option"); done < <(toolset_options cxxCompiler)
while IFS= read -r option; do link_options+=("-Wl,$option"); done < <(toolset_options linker)
common=(--target=wasm32-wasip1-threads --sysroot="$T/WASI.sdk" -resource-dir="$usr/lib/swift_static/clang" -O1)
objc=(-fobjc-exceptions -fblocks -fno-objc-arc)

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
status=0
for src in "$here"/*.c "$here"/*.cpp "$here"/*.m "$here"/*.mm; do
  [ -f "$src" ] || continue
  name="$(basename "${src%.*}")"
  case "$src" in
    *.c) compile=("$usr/bin/clang" "${common[@]}" "${c_options[@]}") ;;
    *.m) compile=("$usr/bin/clang" "${common[@]}" "${c_options[@]}" "${objc[@]}") ;;
    *.cpp) compile=("$usr/bin/clang++" "${common[@]}" "${cxx_options[@]}") ;;
    *.mm) compile=("$usr/bin/clang++" "${common[@]}" "${cxx_options[@]}" "${objc[@]}") ;;
  esac
  if ! "${compile[@]}" -c "$src" -o "$out/$name.o" 2> "$out/$name.err"; then
    echo "FAIL $name: compile: $(grep -m2 error "$out/$name.err" | tr '\n' ' ')"; status=1; continue
  fi
  if ! "$usr/bin/clang++" "${common[@]}" "${cxx_options[@]}" "$out/$name.o" -lobjc "${link_options[@]}" \
    -o "$out/$name.wasm" 2> "$out/$name.err"; then
    echo "FAIL $name: link: $(grep -m3 error "$out/$name.err" | tr '\n' ' ')"; status=1; continue
  fi
  "$wasmtime" run -W exceptions=y,threads=y,shared-memory=y -S threads=y "$out/$name.wasm" > "$out/$name.out" 2>&1 &
  pid=$!
  ( sleep "${TEST_SECONDS:-120}"; kill -9 "$pid" 2>/dev/null ) &
  watchdog=$!
  rc=0
  wait "$pid" || rc=$?
  kill "$watchdog" 2>/dev/null || true
  if [ "$rc" = 0 ]; then
    echo "PASS $name: $(tail -1 "$out/$name.out")"
  else
    echo "FAIL $name (exit $rc): $(tail -3 "$out/$name.out" | tr '\n' ' ')"; status=1
  fi
done
exit "$status"
