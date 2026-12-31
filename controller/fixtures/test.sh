#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/clot-pref.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/pkg"
cp main.blood.in "$work/pkg/main.blood"
cp fake.c "$work/pkg/"
sed 's/"CFPreferencesCopyMultiple"/"fixture_snapshot"/' ../reader.blood > "$work/pkg/reader.blood"
sed -e '/^    unloaded:/d' \
    -e 's/"CFPreferencesCopyMultiple"/"fixture_snapshot", "fixture_select"/' \
    -e '/macos: Link {/a\
            c_sources: ["fake.c"]\
            c_flags: ["-UNDEBUG", "-Wall", "-Wextra", "-Werror"]
' ../package.blood > "$work/pkg/package.blood"
cd "$work/pkg"
export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1
for mode in dev release; do
    blood build "--$mode" -o "$work/check"
    nm -u "$work/check" > "$work/imports"
    if grep -Eq '_(CFPreferences|notify_|IOService|IOConnect|Authorization)' "$work/imports"; then
        echo 'Unexpected live import in preferences fixture' >&2
        exit 1
    fi
    "$work/check"
    echo "Offline preferences ($mode): 12 snapshots passed"
done
