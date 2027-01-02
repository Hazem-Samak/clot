#!/bin/sh
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD_DIR="${CLOT_PRO_HELPER_BUILD_DIR:-${TMPDIR:-/tmp}/clot-pro-helper-build}"
mkdir -p "$BUILD_DIR"

SDK=$(xcrun --show-sdk-path)
CC=${CC:-clang}
ARCH=${ARCH:-arm64}

"$CC" -arch "$ARCH" -mmacosx-version-min=14.4 \
    -isysroot "$SDK" \
    -fobjc-arc -Wall -Wextra -Werror -O2 \
    -I"$ROOT" \
    -o "$BUILD_DIR/test_helper" \
    "$ROOT/tests/test_helper.m" \
    "$ROOT/helper_server.m" \
    "$ROOT/prefs_driver.m" \
    "$ROOT/sleep_driver.m" \
    "$ROOT/smc_driver.c" \
    "$ROOT/../../menubar/pro/pro_storage.m" \
    -framework Foundation \
    -lbsm \
    -framework Security \
    -framework IOKit \
    -framework CoreFoundation

"$BUILD_DIR/test_helper"
