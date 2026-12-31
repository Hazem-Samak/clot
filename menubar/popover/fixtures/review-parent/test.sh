#!/bin/sh
# Offline parent review fixture: stages production collect_review/surface_result
# and charge_control_model verbatim, with fake C services for tasks, marker,
# clock and delayed callbacks only. No app, hardware, preferences, files or
# child processes are linked or launched.
set -eu
cd "$(dirname "$0")"
fixtures=$(pwd -P)
popover=$(CDPATH= cd -- "$fixtures/../.." && pwd -P)
case ${1:-release} in dev|release) mode=${1:-release} ;; *) exit 2 ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-review-parent.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
stage="$work/pkg"
mkdir "$stage"

# Full production state machine/model plus selected real helpers.
cp "$popover/charge_control_model.blood" "$stage/model.blood"
cp "$popover/selection.blood" "$stage/selection.blood"
cp main.blood support.blood package.blood fake.c "$stage/"

extract_fn() {
    file=$1
    name=$2
    out=$3
    start=$(grep -c "^priv fn $name(" "$file" || true)
    if [ "$start" -ne 1 ]; then
        echo "Missing or ambiguous production symbol $name in $file" >&2
        exit 1
    fi
    sed -n "/^priv fn $name(/,/^}/p" "$file" >> "$out"
    count=$(grep -c "^priv fn $name(" "$out" || true)
    if [ "$count" -ne 1 ]; then
        echo "Extraction check failed for $name" >&2
        exit 1
    fi
}

{
    echo 'namespace clot'
    extract_fn "$popover/surface.blood" fail_save_check "$stage/.extract"
    extract_fn "$popover/surface.blood" schedule_result "$stage/.extract"
    extract_fn "$popover/surface.blood" surface_result "$stage/.extract"
    extract_fn "$popover/surface.blood" surface_recovery_result "$stage/.extract"
    extract_fn "$popover/surface.blood" collect_review "$stage/.extract"
    extract_fn "$popover/alerts.blood" release_recovery "$stage/.extract"
    extract_fn "$popover/alerts.blood" invalidate_recovery "$stage/.extract"
    extract_fn "$popover/alerts.blood" invalidate_limit "$stage/.extract"
    extract_fn "$popover/guide.blood" battery_current "$stage/.extract"
    extract_fn "$popover/charge_time.blood" limit_context_current "$stage/.extract"
    cat "$stage/.extract"
} > "$stage/extracted.blood"
rm -f "$stage/.extract"

# Source/symbol safety check before building: every declared extern binding in
# the fixture must target a local fixture_* stub, and required production logic
# must be present verbatim.
if grep -nE '= "[^"]*"' "$stage/support.blood" | grep -vE '= "fixture_[a-z0-9_]+"'; then
    echo 'Unexpected non-fixture FFI binding in review-parent support' >&2
    exit 1
fi
for symbol in collect_review surface_result surface_recovery_result fail_save_check invalidate_limit invalidate_recovery release_recovery review_outcome save_check_start save_check_result save_check_can_publish save_check_source_current arm_save_check review_marker_blocks recovery_advance recovery_eligible recovery_saved_percent recovery_expired recovery_timed recovery_reading; do
    if ! grep -q "priv fn $symbol(" "$stage/model.blood" "$stage/extracted.blood"; then
        echo "Required production symbol missing: $symbol" >&2
        exit 1
    fi
done
if grep -Eq 'IOKit|PowerUI|AppKit|UserNotifications|ServiceManagement|CFPreferences|IOPS|NSTask|NSBundle|dlopen|posix_spawn|execv|Authorization' "$stage/fake.c" "$stage/support.blood" "$stage/main.blood"; then
    echo 'Forbidden live dependency text in review-parent fixture source' >&2
    exit 1
fi

(
    cd "$stage"
    export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=14.4
    blood check
    blood build "--$mode" -o "$work/fixture"
)

# Import and linked-library safety gate before exercising any fixture call.
nm -u "$work/fixture" > "$work/imports"
strings -a "$work/fixture" > "$work/strings"
otool -L "$work/fixture" > "$work/libs"
if grep -Eq ' _(IO|dlopen|posix_spawn|execv|system$|fork$|popen$|setuid|seteuid|Authorization|notify_|proc_|sysctlbyname)' "$work/imports"; then
    echo 'Unexpected live import in review-parent fixture' >&2
    cat "$work/imports" >&2
    exit 1
fi
if ! awk '/\.(dylib|framework)/ && !/libSystem\.B\.dylib|libobjc\.A\.dylib|CoreFoundation\.framework|Foundation\.framework/ { bad = 1 } END { exit bad }' "$work/libs"; then
    echo 'Unexpected linked library in review-parent fixture' >&2
    cat "$work/libs" >&2
    exit 1
fi
if grep -Eq 'IOKit|PowerUI|AppKit|UserNotifications|ServiceManagement|Security|NSTask|NSBundle|NSWindow|NSPopover|NSUserDefaults|NSApplication|IOPSCopyPowerSourcesInfo|clot_review_' "$work/libs" "$work/imports" "$work/strings"; then
    echo 'Forbidden live symbol or string in review-parent fixture' >&2
    exit 1
fi

"$work/fixture"
echo "Offline review parent callbacks ($mode): success chain and fail-closed scenarios passed"
