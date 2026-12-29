#!/usr/bin/env python3
"""Isolated offline ClotRegistration fixture tests. Never executes /usr/bin/pmset
or any real power/SMC/IOKit/authorization/network path; the fixture bundle's
transport is compiled to the fake command under the private temp log directory.
Only this harness's own fixture Clot parent/child processes are run and waited.
"""
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

BUNDLE = Path(sys.argv[1])
FAKELOG = Path(sys.argv[2])
WORK = Path(sys.argv[3])
PARENT = BUNDLE / "Contents/MacOS/Clot"
SIBLING = BUNDLE / "Contents/MacOS/ClotRegistration"

HOSTILE_ENV = dict(os.environ)
HOSTILE_ENV.update({
    "CLOT_REG_INJECT": "must-not-reach-child",
    "PMSET_ALT": "/nonexistent/evil",
    "LC_ALL": "C.UTF-8-hostile",
    "PATH": "/nonexistent/bin",
    "TMPDIR": str(WORK / "hostile-tmp"),
})
HOSTILE_ENV.pop("DYLD_INSERT_LIBRARIES", None)


def clear_case(scenario):
    for name in ("count", "hang.pid", "grandchild.pid", "invocations.log", "scenario"):
        p = FAKELOG / name
        if p.exists():
            p.unlink()
    (FAKELOG / "scenario").write_text(scenario + "\n")


def read_invocations():
    p = FAKELOG / "invocations.log"
    if not p.exists():
        return []
    rows = []
    for line in p.read_text().splitlines():
        fields = {}
        for token in line.split(" "):
            if "=" in token:
                k, v = token.split("=", 1)
                fields[k] = v
        rows.append(fields)
    return rows


def read_pids(name):
    p = FAKELOG / name
    if not p.exists():
        return []
    return [int(line) for line in p.read_text().splitlines() if line.strip()]


def pid_gone(pid, timeout=1.5):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        except PermissionError:
            return False
        time.sleep(0.01)
    return False


def check_invocations(scenario, expected_count):
    rows = read_invocations()
    assert len(rows) == expected_count, (scenario, expected_count, rows)
    for i, row in enumerate(rows):
        assert row.get("scenario") == scenario, row
        assert row.get("count") == str(i + 1), row
        assert row.get("argc") == "3", row
        assert row.get("args") == "pmset,-g,battlimit", row
        assert row.get("cwd") == "/", row
        assert row.get("stdin_read") == "0", row
        assert row.get("env_count") == "2", row
        assert row.get("env_inject") == "0", row
        assert row.get("env_path_ok") == "1", row
        assert row.get("env_lc_ok") == "1", row
        assert row.get("pgid_ok") == "1", row
        assert row.get("sigdefault_ok") == "1", row
        assert row.get("sigmask_ok") == "1", row
        pid = int(row["pid"])
        assert pid > 1
    return rows


def run_parent(args, timeout=8.0, stdin_data=b"SHOULD_NOT_ARRIVE_AT_PMSET\n"):
    t0 = time.monotonic()
    cp = subprocess.run([str(PARENT)] + args, input=stdin_data, stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE, env=HOSTILE_ENV, cwd=str(WORK),
                        timeout=timeout)
    elapsed = time.monotonic() - t0
    assert cp.stdout == b"", f"stdout must be empty: {cp.stdout!r}"
    assert cp.stderr == b"", f"stderr must be empty: {cp.stderr!r}"
    return cp.returncode, elapsed


def run_direct(argv, timeout=3.0):
    cp = subprocess.run(argv, input=b"SHOULD_NOT_ARRIVE_AT_PMSET\n", stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE, env=HOSTILE_ENV, cwd=str(WORK), timeout=timeout)
    assert cp.stdout == b"" and cp.stderr == b"", (cp.stdout, cp.stderr)
    return cp.returncode


def scenario_cases():
    # scenario, expected exit, expected fake invocations, min elapsed, max elapsed
    cases = [
        ("ok85", 205, 2, 0.0, 2.5),
        ("ok75", 195, 2, 0.0, 2.5),
        ("ok1", 121, 2, 0.0, 2.5),
        ("ok99", 219, 2, 0.0, 2.5),
        ("none", 4, 2, 0.0, 2.5),
        ("ownerbig", 205, 2, 0.0, 2.5),
        ("mismatch", 2, 2, 0.0, 2.5),
        ("none-manual", 2, 2, 0.0, 2.5),
        ("fail", 2, 1, 0.0, 2.5),
        ("fail-second", 2, 2, 0.0, 2.5),
        ("corrupt", 2, 1, 0.0, 2.5),
        ("corrupt-second", 2, 2, 0.0, 2.5),
        ("extra", 2, 1, 0.0, 2.5),
        ("ownerbad", 2, 1, 0.0, 2.5),
        ("ownerbad-second", 2, 2, 0.0, 2.5),
        ("rowflags", 2, 1, 0.0, 2.5),
        ("reason", 2, 1, 0.0, 2.5),
        ("empty", 2, 1, 0.0, 2.5),
        ("huge", 2, 1, 0.0, 2.5),
        ("stderr", 205, 2, 0.0, 2.5),
        ("timeout", 2, 1, 1.3, 2.6),
        ("timeout-second", 2, 2, 1.3, 2.6),
        ("close-hang", 2, 1, 1.3, 2.6),
        ("grandchild-close", 205, 2, 0.0, 2.5),
        ("grandchild-hold", 2, 1, 1.3, 2.2),
        ("slow1100", 205, 2, 2.0, 3.3),
    ]
    total = 0
    for scenario, want_rc, want_calls, min_elapsed, max_elapsed in cases:
        clear_case(scenario)
        rc, elapsed = run_parent(["--registration"])
        assert rc == want_rc, (scenario, rc, want_rc, elapsed)
        assert min_elapsed <= elapsed <= max_elapsed, (scenario, elapsed)
        rows = check_invocations(scenario, want_calls)
        if scenario in ("timeout", "timeout-second", "close-hang", "grandchild-hold"):
            hp = FAKELOG / "hang.pid"
            assert hp.exists(), scenario
            hung = int(hp.read_text().strip())
            assert pid_gone(hung), f"fake child {hung} not reaped/killed after {scenario}"
        if scenario in ("grandchild-close", "grandchild-hold"):
            grandchildren = read_pids("grandchild.pid")
            assert len(grandchildren) == want_calls, (scenario, grandchildren)
            for grandchild in grandchildren:
                assert pid_gone(grandchild), f"fake grandchild {grandchild} survived {scenario}"
            if scenario == "grandchild-close":
                for row in rows:
                    assert pid_gone(int(row["pid"])), f"direct child {row['pid']} survived {scenario}"
        total += 1
    print(f"PASS {total} isolated fake-transport cases: success/fail/corrupt/timeout/overflow/env/cwd/stdin/timing/two-snapshot matching")


def gating_cases():
    clear_case("ok85")
    for args in ([], ["--registration", "x"], ["-registration"], ["--help"], ["--registration", "--extra"], ["--registration", "registration"]):
        rc, elapsed = run_parent(args)
        assert rc == 2 and elapsed < 1.0, (args, rc, elapsed)
        assert read_invocations() == [], (args, read_invocations())
    # Direct launch: parent is not the sibling Clot executable.
    rc = run_direct([str(SIBLING), "--registration"])
    assert rc == 2 and read_invocations() == []
    # Wrong parent executable name in an otherwise shaped bundle.
    neg = WORK / "Neg.app" / "Contents" / "MacOS"
    neg.mkdir(parents=True, exist_ok=True)
    shutil.copy2(PARENT, neg / "NotClot")
    shutil.copy2(SIBLING, neg / "ClotRegistration")
    rc = run_direct([str(neg / "NotClot"), "--registration"])
    assert rc == 2 and read_invocations() == []
    # Parent/sibling pair outside .app/Contents/MacOS loses the exact bundle shape.
    outside = WORK / "outside"
    outside.mkdir(exist_ok=True)
    shutil.copy2(PARENT, outside / "Clot")
    shutil.copy2(SIBLING, outside / "ClotRegistration")
    rc = run_direct([str(outside / "Clot"), "--registration"])
    assert rc == 2 and read_invocations() == []
    print("PASS exact argv and same-bundle parent gates: all exit 2 with zero fake-command invocations and no output")


assert os.getuid() != 0, "must run as ordinary user"
assert PARENT.exists() and SIBLING.exists()
assert (FAKELOG / "pmset").exists()
scenario_cases()
gating_cases()
print("All isolated ClotRegistration fixture tests passed; no real pmset/power/SMC/IOKit/authorization/network call made")
