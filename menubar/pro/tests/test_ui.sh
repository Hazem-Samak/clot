#!/bin/sh
# Offline AppKit UI test suite for Clot Basic / Clot Pro.
# Builds the production UI object with strict warnings, runs headless layout and
# callback checks, and verifies that no network or live hardware symbols are used.
set -eu
cd "$(dirname "$0")"
tests=$(pwd -P)
pro=$(cd -- "$tests/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-pro-ui.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

xcrun clang -arch arm64 -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -c "$pro/pro_ui.m" -o "$work/pro_ui.o"

xcrun clang -arch arm64 -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -framework AppKit "$tests/test_pro_ui.m" -o "$work/test_pro_ui"

"$work/test_pro_ui"

nm -u "$work/pro_ui.o" > "$work/imports-object"
nm -u "$work/test_pro_ui" > "$work/imports-binary"
if grep -Eq '_(socket|socketpair|connect|bind|listen|accept|send|sendto|recv|recvfrom|getaddrinfo|gethostbyname|CFSocket|CFStream|NSURLSession|URLSession|NSURLConnection|nw_|IOService|IOConnect|IOServiceOpen|SMC|AppleSMC|PowerUI|SMAppService|SMJobBless|dlopen|dlsym|execv|execve|posix_spawn|system|setuid|seteuid|Authorization|IOPMAssertionCreateWithName|IOPSCopyPowerSourcesInfo|sysctlbyname)' "$work/imports-object" "$work/imports-binary"; then
    echo "Unexpected network or hardware symbol in pro_ui" >&2
    grep -En '_(socket|socketpair|connect|bind|listen|accept|send|sendto|recv|recvfrom|getaddrinfo|gethostbyname|CFSocket|CFStream|NSURLSession|URLSession|NSURLConnection|nw_|IOService|IOConnect|IOServiceOpen|SMC|AppleSMC|PowerUI|SMAppService|SMJobBless|dlopen|dlsym|execv|execve|posix_spawn|system|setuid|seteuid|Authorization|IOPMAssertionCreateWithName|IOPSCopyPowerSourcesInfo|sysctlbyname)' "$work/imports-object" "$work/imports-binary" >&2 || true
    exit 1
fi

echo "Clot Pro UI offline suite: passed"
