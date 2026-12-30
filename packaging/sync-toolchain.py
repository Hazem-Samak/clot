"""Check Clot's Blood pins, or synchronize them after reviewing toolchain.conf."""
import argparse
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--write", action="store_true", help="update version references")
args = parser.parse_args()
config = (root / "packaging/toolchain.conf").read_text()
version = re.search(r"^BLOOD_VERSION=(\d+\.\d+\.\d+)$", config, re.M)
if not version or not re.search(r"^BLOOD_SHA=[a-f0-9]{64}$", config, re.M):
    parser.error("expected a Blood version and macOS arm64 SHA-256")
pin = version[1]
pending = {}


def sync(path, pattern):
    if path.is_symlink() or root not in path.resolve().parents:
        parser.error(f"refusing linked path: {path}")
    source = path.read_text()
    updated, count = re.subn(pattern, lambda m: m[1] + pin, source)
    if not count or (path.suffix == ".blood" and count != 1):
        parser.error(f"missing or ambiguous version in {path.relative_to(root)}")
    if updated != source:
        pending[path] = updated


manifests = [root / "package.blood"]
for directory in ("menubar", "policy", "controller", "smc"):
    manifests.extend((root / directory).rglob("*package.blood"))
for manifest in manifests:
    sync(manifest, r'(?m)^([ \t]*toolchain:\s*")\d+\.\d+\.\d+(?=")')
for doc in (
    "AGENTS.md", "README.md", "CONTRIBUTING.md", "THIRD_PARTY_NOTICES.md",
    "docs/compatibility-security.md", "docs/getting-started.md", "docs/testing.md",
    "menubar/popover/fixtures/layout/README.md", "packaging/README.md",
    "policy/README.md", "site/index.html",
):
    sync(root / doc, r"(Blood |anomalyco/blood/releases/tag/v)\d+\.\d+\.\d+")

for path, content in pending.items():
    print(f"{path.relative_to(root)}: expected Blood {pin}")
    if args.write:
        path.write_text(content)
if pending and not args.write:
    raise SystemExit("Run python3 packaging/sync-toolchain.py --write")
print(f"Blood {pin}: {len(manifests)} manifests and current guidance synchronized")
