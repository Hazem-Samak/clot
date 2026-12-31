#!/bin/sh
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
HELPER_ROOT=$(cd "$ROOT/../helper" && pwd)
BUILD_DIR="${CLOT_PRO_BRIDGE_BUILD_DIR:-${TMPDIR:-/tmp}/clot-pro-bridge-build}"
mkdir -p "$BUILD_DIR"

SDK=$(xcrun --show-sdk-path)
CC=${CC:-clang}
ARCH=${ARCH:-arm64}

"$CC" -arch "$ARCH" -mmacosx-version-min=14.4 \
    -isysroot "$SDK" \
    -fobjc-arc -Wall -Wextra -Werror -O2 \
    -I"$ROOT" -I"$HELPER_ROOT" \
    -o "$BUILD_DIR/test_bridge" \
    "$ROOT/tests/test_bridge.m" \
    "$ROOT/clot_powerui.m" \
    "$ROOT/clot_pro_client.m" \
    "$HELPER_ROOT/helper_server.m" \
    "$HELPER_ROOT/prefs_driver.m" \
    "$HELPER_ROOT/sleep_driver.m" \
    "$HELPER_ROOT/smc_driver.c" \
    -framework Foundation \
    -lbsm \
    -framework Security \
    -framework ServiceManagement \
    -framework IOKit \
    -framework CoreFoundation

"$BUILD_DIR/test_bridge"
