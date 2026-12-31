#!/bin/sh
# Run only reviewed code. The disposable archive does not sandbox local scripts.
set -eu

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if [ "$#" -ne 1 ] || [ "${#1}" -ne 40 ]; then
    die "usage: $0 <full lowercase commit or tree ID>"
fi
case $1 in *[!0123456789abcdef]*) die "invalid object ID" ;; esac

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
cd "$HERE/.."
export GIT_NO_REPLACE_OBJECTS=1
case $(git cat-file -t "$1") in
    commit|tree) ;;
    *) die "expected a commit or tree in this repository" ;;
esac
tree=$(git rev-parse --verify "$1^{tree}")

export BLOOD_OFFLINE=1 BLOOD_TOOLCHAIN_AUTO=0 BLOOD_NO_VERDICT_CACHE=1
tmp=${TMPDIR:-/tmp}
case $tmp in /*) ;; *) die "TMPDIR must be absolute" ;; esac
work=$(mktemp -d "${tmp%/}/clot-verify-local.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
export BLOOD_CACHE_DIR="${BLOOD_CACHE_DIR:-$work/blood-cache}"
trap 'exit 143' TERM

# Separate commands so an archive failure cannot be hidden by a successful tar.
git archive --format=tar "$tree" > "$work/source.tar"
mkdir "$work/tree"
tar -xf "$work/source.tar" -C "$work/tree"
(
    cd "$work/tree"
    ./docs/fixtures/test-idle-wakeups.sh
    sh ./docs/fixtures/test-charge-registration.sh
    python3 packaging/sync-toolchain.py
    python3 packaging/check-preview.py
    python3 packaging/test-check-preview.py
    python3 docs/check-links.py
    python3 site/check.py
    ./packaging/test-build-local.sh
    ./packaging/build-local.sh --ci --offline
    sh menubar/popover/fixtures/layout/test.sh dev
    sh menubar/popover/fixtures/layout/test.sh release
)
rm -rf -- "$work"
trap - EXIT
printf 'Verified local macOS tree %s\n' "$tree"
