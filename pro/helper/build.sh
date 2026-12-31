#!/bin/sh
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
BUILD_DIR="${CLOT_PRO_HELPER_BUILD_DIR:-${TMPDIR:-/tmp}/clot-pro-helper-build}"
mkdir -p "$BUILD_DIR"

SDK=$(xcrun --show-sdk-path)
CC=${CC:-clang}
ARCH=${ARCH:-arm64}
MIN_VERSION=14.4

"$CC" -arch "$ARCH" -mmacosx-version-min="$MIN_VERSION" \
    -isysroot "$SDK" \
    -fobjc-arc -Wall -Wextra -Werror -O2 \
    -o "$BUILD_DIR/ClotProHelper" \
    "$ROOT/main.m" \
    "$ROOT/helper_server.m" \
    "$ROOT/prefs_driver.m" \
    "$ROOT/sleep_driver.m" \
    "$ROOT/smc_driver.c" \
    -framework Foundation \
    -lbsm \
    -framework Security \
    -framework IOKit \
    -framework CoreFoundation

plutil -lint "$ROOT/local.clot.pro.helper.plist"

if nm -u "$BUILD_DIR/ClotProHelper" | grep -E '(_socket$|_connect$|_bind$|_listen$|_accept$|_send$|_recv$|_sendto$|_recvfrom$|_getaddrinfo$|_gethostbyname$|_CFSocket|_CFStream|_nw_|_NSURL|_URLSession|CFNetwork)'; then
    echo "Unexpected network symbol in ClotProHelper" >&2
    exit 1
fi

echo "Built $BUILD_DIR/ClotProHelper"
