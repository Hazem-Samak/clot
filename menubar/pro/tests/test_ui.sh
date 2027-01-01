#!/bin/sh
# Offline AppKit UI and native-services test suite for Clot Basic / Clot Pro.
# Builds the production UI and services objects with strict warnings, runs
# headless layout/callback/render checks, and verifies that no network, live
# hardware, or privileged helper symbols are used.
set -eu
cd "$(dirname "$0")"
tests=$(pwd -P)
pro=$(cd -- "$tests/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-pro-ui.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

xcrun clang -arch arm64 -fobjc-arc -DCLOT_PRO=1 -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -c "$pro/pro_ui.m" -o "$work/pro_ui_pro.o"

xcrun clang -arch arm64 -fobjc-arc -DCLOT_PRO=0 -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -c "$pro/pro_ui.m" -o "$work/pro_ui_basic.o"

xcrun clang -arch arm64 -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -c "$pro/pro_services.m" -o "$work/pro_services.o"

xcrun clang -arch arm64 -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -c "$pro/pro_storage.m" -o "$work/pro_storage.o"

xcrun clang -arch arm64 -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -framework Foundation \
    "$work/pro_storage.o" "$tests/test_pro_storage.m" -o "$work/test_pro_storage"

"$work/test_pro_storage"

xcrun clang -arch arm64 -fobjc-arc -DCLOT_PRO=1 -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -framework AppKit -framework Foundation -framework ServiceManagement \
    -framework UserNotifications -framework UniformTypeIdentifiers -framework CoreText \
    "$work/pro_services.o" "$tests/test_pro_ui.m" -o "$work/test_pro_ui"

CLOT_PRO_FONTS="$pro/../fonts" "$work/test_pro_ui"

xcrun clang -arch arm64 -fobjc-arc -DCLOT_PRO=0 -Wall -Wextra -Werror -mmacosx-version-min=14.4 \
    -I "$pro" -framework AppKit -framework Foundation -framework ServiceManagement \
    -framework UserNotifications -framework UniformTypeIdentifiers -framework CoreText \
    "$work/pro_services.o" "$tests/test_pro_ui.m" -o "$work/test_pro_ui_basic"

CLOT_PRO_FONTS="$pro/../fonts" "$work/test_pro_ui_basic"

# Compile-time Basic object must contain zero Pro helper/SMC/LED UI strings or
# selectors, and zero Pro-only helper/SMC/LED symbols.
LC_ALL=C /usr/bin/strings -a "$work/pro_ui_basic.o" > "$work/strings-ui-basic"
if grep -Eiq 'helper|smc|goldengate|tahoe|magsafe|legacy|daemon' "$work/strings-ui-basic"; then
    echo "Forbidden Pro-only string in Basic pro_ui object" >&2
    grep -Ein 'helper|smc|goldengate|tahoe|magsafe|legacy|daemon' "$work/strings-ui-basic" >&2 || true
    exit 1
fi
nm "$work/pro_ui_basic.o" > "$work/symbols-ui-basic"
if grep -E 'helper|smc|goldengate|tahoe|magsafe|legacy|daemon' "$work/symbols-ui-basic" \
    | grep -Ev '___copy_helper_block_|___destroy_helper_block_' | grep -Eq .; then
    echo "Forbidden Pro-only symbol in Basic pro_ui object" >&2
    grep -E 'helper|smc|goldengate|tahoe|magsafe|legacy|daemon' "$work/symbols-ui-basic" \
        | grep -Ev '___copy_helper_block_|___destroy_helper_block_' >&2 || true
    exit 1
fi

nm -u "$work/pro_ui_pro.o" > "$work/imports-ui"
nm -u "$work/pro_ui_basic.o" > "$work/imports-ui-basic"
nm -u "$work/pro_services.o" > "$work/imports-services"
nm -u "$work/test_pro_ui" > "$work/imports-binary"
nm -u "$work/test_pro_ui_basic" > "$work/imports-binary-basic"
nm -u "$work/pro_storage.o" > "$work/imports-storage"
cat "$work/imports-ui" "$work/imports-ui-basic" "$work/imports-services" \
    "$work/imports-storage" "$work/imports-binary" "$work/imports-binary-basic" > "$work/imports-all"

# Zero network symbols, zero SMC/PowerUI symbols, zero privileged daemon APIs.
if grep -Eq '_(socket|socketpair|connect|bind|listen|accept|send|sendto|recv|recvfrom|getaddrinfo|gethostbyname|CFSocket|CFStream|NSURLSession|URLSession|NSURLConnection|nw_|IOService|IOConnect|IOServiceOpen|SMC|AppleSMC|PowerUI|SMJobBless|dlopen|dlsym|execv|execve|posix_spawn|system|setuid|seteuid|Authorization|IOPMAssertionCreateWithName|IOPSCopyPowerSourcesInfo|sysctlbyname)' "$work/imports-all"; then
    echo "Unexpected network or hardware symbol in Clot UI/services" >&2
    grep -En '_(socket|socketpair|connect|bind|listen|accept|send|sendto|recv|recvfrom|getaddrinfo|gethostbyname|CFSocket|CFStream|NSURLSession|URLSession|NSURLConnection|nw_|IOService|IOConnect|IOServiceOpen|SMC|AppleSMC|PowerUI|SMJobBless|dlopen|dlsym|execv|execve|posix_spawn|system|setuid|seteuid|Authorization|IOPMAssertionCreateWithName|IOPSCopyPowerSourcesInfo|sysctlbyname)' "$work/imports-all" >&2 || true
    exit 1
fi

# The presentation layer must remain independent of ServiceManagement entirely.
if grep -Eq 'SMAppService|ServiceManagement' "$work/imports-ui"; then
    echo "pro_ui must not reference SMAppService" >&2
    grep -En 'SMAppService|ServiceManagement' "$work/imports-ui" >&2 || true
    exit 1
fi

# The services layer may only use standard unprivileged mainAppService and must
# never reference privileged daemon/agent/login-item registration APIs.
if grep -Eq 'daemonServiceWithPlistName|agentServiceWithPlistName|loginItemServiceWithIdentifier|local\.clot\.pro\.helper|SMJobBless' "$work/imports-services"; then
    echo "Privileged helper API found in pro_services" >&2
    grep -En 'daemonServiceWithPlistName|agentServiceWithPlistName|loginItemServiceWithIdentifier|local\.clot\.pro\.helper|SMJobBless' "$work/imports-services" >&2 || true
    exit 1
fi

for object in "$work/pro_ui_pro.o" "$work/pro_ui_basic.o" "$work/pro_services.o" "$work/pro_storage.o" "$work/test_pro_ui" "$work/test_pro_ui_basic"; do
    LC_ALL=C /usr/bin/strings -a "$object" > "$work/strings-object"
    if grep -Eq 'local\.clot\.pro\.helper|daemonServiceWithPlistName|agentServiceWithPlistName|loginItemServiceWithIdentifier|AppleSMC|PowerUISmartChargeClient|NSURLSession|CFNetwork|getaddrinfo|IOService|IOConnect' "$work/strings-object"; then
        echo "Forbidden string in $object" >&2
        grep -En 'local\.clot\.pro\.helper|daemonServiceWithPlistName|agentServiceWithPlistName|loginItemServiceWithIdentifier|AppleSMC|PowerUISmartChargeClient|NSURLSession|CFNetwork|getaddrinfo|IOService|IOConnect' "$work/strings-object" >&2 || true
        exit 1
    fi
done

LC_ALL=C /usr/bin/strings -a "$work/pro_ui_pro.o" > "$work/strings-ui"
if grep -Eq 'SMAppService' "$work/strings-ui"; then
    echo "pro_ui must not reference SMAppService strings" >&2
    exit 1
fi

echo "Clot Pro UI boundary audit: 0 network, 0 SMC/PowerUI, 0 privileged daemon symbols"
echo "Clot Basic UI compile-time boundary audit: 0 helper/SMC/MagSafe-LED symbols or strings"
echo "Clot Pro UI offline suite: passed"
echo "Clot Basic UI offline suite: passed"
