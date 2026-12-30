"""Check local inline Markdown links, heading fragments and embedded images offline."""
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
LINK = re.compile(r'\]\(([^)\s]+)\)|(?:src|srcset|href)="([^"]+)"')
BLOB = "https://github.com/Hazem-Samak/clot/blob/main/"


def headings(text):
    for line in text.splitlines():
        if re.match(r"^#{1,6} ", line):
            title = re.sub(r"\[([^]]+)\]\([^)]+\)", r"\1", line.strip().lower())
            yield re.sub(r"[^\w -]", "", title).strip().replace(" ", "-")


def main():
    files = [*ROOT.glob("*.md"), ROOT / "site/index.html"]
    for folder in ("docs", "controller", "menubar", "policy", "smc", "packaging", "site"):
        files.extend((ROOT / folder).rglob("*.md"))
    pages = {p: p.read_text(encoding="utf-8") for p in files if ".blood" not in p.parts}
    anchors = {p: set(headings(text)) for p, text in pages.items()}
    errors = []
    checked = 0
    for page, text in pages.items():
        for number, line in enumerate(text.splitlines(), 1):
            for match in LINK.finditer(line):
                raw = match[1] or match[2]
                if page.suffix == ".html" and not raw.startswith(BLOB):
                    continue  # site/check.py handles website-local references
                repo_link = raw.startswith(BLOB)
                url = urlsplit(raw[len(BLOB):] if repo_link else raw)
                if url.scheme or url.netloc:
                    continue
                base = ROOT if repo_link else page.parent
                target = (base / unquote(url.path)).resolve() if url.path else page
                fragment = unquote(url.fragment)
                checked += 1
                if (ROOT not in target.parents and target != ROOT) or not target.exists():
                    errors.append(f"{page.relative_to(ROOT)}:{number}: missing {raw}")
                elif target.suffix == ".md" and fragment and fragment not in anchors.get(target, set()):
                    errors.append(f"{page.relative_to(ROOT)}:{number}: missing heading {raw}")
    if errors:
        raise SystemExit("\n".join(errors))
    print(f"Checked {checked} local documentation links")


if __name__ == "__main__":
    main()
