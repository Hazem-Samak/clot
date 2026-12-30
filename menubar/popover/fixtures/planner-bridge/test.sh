#!/bin/sh
# Cross the real Blood-to-C planner boundary. No app, saved preferences,
# notification center or charging APIs are linked into this fixture.
set -eu
cd "$(dirname "$0")"
case ${1:-release} in dev|release) mode=${1:-release} ;; *) exit 2 ;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-planner.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/pkg"
cp ../../planner_model.blood main.blood package.blood fake.c "$work/pkg/"
{
    echo 'namespace clot'
    sed -n '/^priv fn null_obj()/p' ../../../platform.blood
    echo 'priv extern service PopSys {'
    sed -n -e '/^    fn alert_status(/p' -e '/^    fn plan_set(/p' ../../controls.blood
    echo '}'
    sed -n -e '/^priv fn planner_cancel_slot(/,/^}/p' \
        -e '/^priv fn planner_cancel_all(/,/^}/p' \
        -e '/^priv fn planner_startup_reconcile(/,/^}/p' \
        -e '/^priv fn sync_planner(/,/^}/p' ../../planner.blood
} > "$work/pkg/bridge.blood"
cd "$work/pkg"
export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1 MACOSX_DEPLOYMENT_TARGET=14.4
blood check
blood build "--$mode" -o "$work/check"
nm -u "$work/check" > "$work/imports"
otool -L "$work/check" > "$work/libs"
if grep -Eq 'UserNotifications|AppKit|IOKit|_CFPreferences|_IOPS|_IOConnect|_Authorization|_notify_' "$work/libs" "$work/imports"; then
    echo 'Unexpected live dependency in planner fixture' >&2
    exit 1
fi
"$work/check"
echo "Offline planner bridge ($mode): startup and 56 permission/slot combinations passed"
