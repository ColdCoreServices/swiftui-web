#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/common.sh"
use_stock_toolchain

check_bundle_stands_alone

swift sdk remove "$SDK_ID" >/dev/null 2>&1 || true
swift sdk install "$TAR"
SDK="$SDK_ID" WASMKIT="$STOCK_USR/bin/wasmkit" "$OBJC/tests/e2e/run.sh"
