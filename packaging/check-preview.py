"""Check Preview metadata against the version built by menubar/build.sh."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]


def captures(path, pattern, expected):
    values = re.findall(pattern, (root / path).read_text(), re.MULTILINE)
    if len(values) != expected:
        raise SystemExit(f"{path}: expected {expected} Preview version field(s), got {len(values)}")
    return values


version = r"(\d+\.\d+\.\d+)"
build = r"(\d+)"
want, number = captures("menubar/build.sh", rf"^ +VERSION={version} BUILD={build}$", 1)[0]
for path, pattern, count in (
    ("menubar/popover/package.blood", rf'^ +version: "{version}"$', 1),
    ("menubar/experimental/panel/popover_package.blood", rf'^ +version: "{version}"$', 1),
    ("menubar/popover/preferences_view.blood", rf'PREFS_VERSION_(?:LABEL|HELP): str = "(?:Version|Clot version) {version}"', 2),
    ("README.md", rf"\*\*Preview {version}\*\*", 1),
    ("README.md", rf"--popover` → {version},", 1),
    ("site/index.html", rf'mini-status">{version} preview', 1),
    ("site/index.html", rf"opt-in · {version}</span>", 1),
    ("site/index.html", rf'cell-out">{version} → build/Phase-10/', 1),
    ("packaging/build-local.sh", rf"want_id=local\.clot\.menubar\.preview10; want_version={version}; want_build={build}\b", 1),
    ("packaging/test-build-local.sh", rf"id=local\.clot\.menubar\.preview10 ver={version} bld={build}\b", 1),
    ("packaging/test-build-local.sh", rf"local\.clot\.menubar\.preview10 {version}/{build},", 2),
):
    for value in captures(path, pattern, count):
        expected = (want, number) if isinstance(value, tuple) else want
        if value != expected:
            raise SystemExit(f"{path}: found {value}, expected {expected}")
print(f"Preview {want} ({number}): packaging, app and documentation agree")
