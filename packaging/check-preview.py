"""Check Preview metadata and require reviewed milestone records for advances."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]


def captures(path, pattern, expected):
    values = re.findall(pattern, (root / path).read_text(), re.MULTILINE)
    if len(values) != expected:
        raise SystemExit(f"{path}: expected {expected} Preview version field(s), got {len(values)}")
    return values


def check_milestones(want):
    # 0.14.0 was already on main before milestone tracking began.
    baseline = "0.14.0"
    rows = captures("docs/roadmap.md",
                    r"^\| (\d+\.\d+\.\d+) \| ([^|\n]+) \| [^|\n]+ \| ([^|\n]+) \|$", 7)
    targets = [row[0] for row in rows]
    if targets != [f"0.{minor}.0" for minor in range(13, 19)] + ["1.0.0"]:
        raise SystemExit("Missing, duplicate or out-of-order Preview milestones in docs/roadmap.md")
    if want not in targets or targets.index(want) < targets.index(baseline):
        raise SystemExit(f"Preview {want}: use the current version and increment the build for interim work")

    missing = []
    for target, name, evidence in rows:
        report = f"acceptance/{target}.md"
        if evidence == "Open":
            missing.append(f"{target} {name}")
        elif (evidence != f"[Verified]({report})" or not (root / "docs" / report).is_file()
              or not (root / "docs" / report).read_text().strip()):
            raise SystemExit(f"{target} {name}: expected Open or a Verified link to docs/{report}")
        if target == want and want != baseline and missing:
            raise SystemExit(f"Preview {want} blocked by open milestones: " + ", ".join(missing))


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
check_milestones(want)
print(f"Preview {want} ({number}): metadata consistent, roadmap version allowed")
