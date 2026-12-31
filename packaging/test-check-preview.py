"""Exercise the Preview release check with internally consistent, synthetic versions."""
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
checker = root / "packaging/check-preview.py"
files = ("menubar/build.sh", "menubar/popover/package.blood",
         "menubar/experimental/panel/popover_package.blood",
         "menubar/popover/preferences_view.blood", "packaging/build-local.sh",
         "packaging/test-build-local.sh", "README.md", "site/index.html")
current = re.search(r"^ +VERSION=(\d+\.\d+\.\d+) BUILD=", (root / files[0]).read_text(), re.M)[1]
roadmap = (root / "docs/roadmap.md").read_text()
rows = re.findall(r"^\| (\d+\.\d+\.\d+) \| ([^|\n]+) \| ([^|\n]+) \| [^|\n]+ \|$", roadmap, re.M)


def check(version, verified=(), error=None, omit=None):
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        for path in files:
            (work / path).parent.mkdir(parents=True, exist_ok=True)
            (work / path).write_text((root / path).read_text().replace(current, version))
        (work / "packaging/check-preview.py").write_bytes(checker.read_bytes())
        (work / "docs/acceptance").mkdir(parents=True)
        lines = []
        for target, name, condition in rows:
            status = "Open"
            if target in verified:
                report = f"acceptance/{target}.md"
                status = f"[Verified]({report})"
                if target != omit:
                    (work / "docs" / report).write_text("Synthetic verification record\n")
            lines.append(f"| {target} | {name} | {condition} | {status} |")
        (work / "docs/roadmap.md").write_text("\n".join(lines))
        result = subprocess.run([sys.executable, "packaging/check-preview.py"],
                                cwd=work, text=True, capture_output=True)
        if error is None:
            result.check_returncode()
        elif not result.returncode or error not in result.stderr:
            raise SystemExit(f"Unexpected result for {version}: {result.stdout} {result.stderr}")


prior = ("0.13.0", "0.14.0")
check("0.14.0")
check("0.15.0", prior, error="0.15.0 Heat Protection")
check("0.17.0", error="0.17.0 Smart Scheduling")
check("0.17.0", prior + ("0.15.0", "0.17.0"), error="0.16.0 Top Up & Discharge")
check("0.15.0", prior + ("0.15.0",), omit="0.15.0", error="docs/acceptance/0.15.0.md")
check("0.15.0", prior + ("0.15.0",))
check("0.19.0", error="increment the build")
print("Preview milestone checks passed")
