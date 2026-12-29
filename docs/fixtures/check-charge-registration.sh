#!/bin/sh
# Optional one-shot observation. Never used as an authorization to write.
set -eu
export LC_ALL=C
usage() { printf '%s\n' 'usage: check-charge-registration.sh <observed manual percentage 1-99>' >&2; exit 2; }
[ "$#" -eq 1 ] || usage
case $1 in [1-9]|[1-9][0-9]) ;; *) usage ;; esac
here=$(CDPATH= cd -- "$(/usr/bin/dirname -- "$0")" && pwd -P) || exit 2
# A failed command may still have produced plausible partial output.
raw=$(/usr/bin/pmset -g battlimit 2>/dev/null) || {
    printf '%s\n' 'Charge registration unavailable.' >&2
    exit 2
}
status=0
printf '%s\n' "$raw" | /usr/bin/awk -v expected="$1" -f "$here/charge-registration.awk" || status=$?
case $status in
    0|1) exit "$status" ;;
    *) printf '%s\n' 'Charge registration unavailable or inconsistent.' >&2; exit 2 ;;
esac
