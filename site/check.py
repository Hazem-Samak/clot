#!/usr/bin/env python3
"""Offline structural checks for the static Clot site (stdlib only, no network).

Checks IDs, fragments, labels/ARIA references, image alt/dimensions, local and
CSS resources, blocked active/external content, repository doc link paths, and
canonical/sitemap agreement. Copy, versions, counts and CSS values are left to
review and browser QA.
"""

from __future__ import annotations

import re
import sys
import xml.etree.ElementTree as ET
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

SITE = Path(__file__).resolve().parent
REPO = SITE.parent
REPO_BLOB = "https://github.com/Hazem-Samak/clot/blob/main/"
BLOCKED_TAGS = {"script", "iframe", "frame", "frameset", "object", "embed", "applet",
                "form", "base", "style"}
ASSET_RELS = {"stylesheet", "icon", "apple-touch-icon"}
META_RELS = {"canonical", "sitemap"}
LABELABLE = {"button", "input", "meter", "output", "progress", "select", "textarea"}
URL_ATTRS = ("href", "src", "srcset", "poster", "data", "action", "formaction", "xlink:href")
UNSAFE_URL = re.compile(r"^\s*(?:javascript|vbscript|data)\s*:", re.I)
EVENT_ATTR = re.compile(r"^on[a-z]+$")
CSS_URL = re.compile(r"""url\(\s*(['"]?)([^'")]+)\1\s*\)""", re.I)
SITEMAP_NS = "{http://www.sitemaps.org/schemas/sitemap/0.9}"


class Audit(HTMLParser):
    def __init__(self, errors):
        super().__init__(convert_charrefs=True)
        self.errors = errors
        self.ids = {}
        self.fragments = []
        self.labels = []
        self.controls = []
        self.aria_refs = []
        self.canonical = []
        self.sitemap_links = []

    def fail(self, message, line=None):
        self.errors.append(f"{message} (line {line})" if line else message)

    def handle_starttag(self, tag, attrs):
        tag = tag.lower()
        line = self.getpos()[0]
        attr = {key.lower(): (value or "") for key, value in attrs}
        if tag in BLOCKED_TAGS:
            self.fail(f"blocked element <{tag}>", line)
        for name, value in attr.items():
            if EVENT_ATTR.match(name):
                self.fail(f"inline event handler {name} on <{tag}>", line)
            if name in URL_ATTRS and UNSAFE_URL.match(value):
                self.fail(f"unsafe URL scheme in {name} on <{tag}>", line)
        if "style" in attr:
            self.fail(f"inline style attribute on <{tag}>", line)
        if "id" in attr:
            value = attr["id"].strip()
            if not value or value in self.ids:
                self.fail(f"duplicate or empty id {attr['id']!r}", line)
            self.ids.setdefault(value, (tag, line))
        if tag == "meta" and attr.get("http-equiv", "").strip().lower() == "refresh":
            self.fail("meta refresh is not allowed", line)
        for name in ("aria-labelledby", "aria-describedby"):
            if name in attr:
                self.aria_refs.append((name, attr[name].split(), line))
        if tag == "a" and "href" in attr:
            self.anchor(attr["href"], line)
        elif tag == "link":
            self.link(attr, line)
        elif tag == "img":
            self.image(attr, line)
        elif "src" in attr:
            self.local_resource(attr["src"], f"<{tag}> src", line)
        if tag != "link" and "srcset" in attr:
            for candidate in attr["srcset"].split(","):
                if candidate.strip():
                    self.local_resource(candidate.strip().split()[0], f"<{tag}> srcset", line)
        if tag == "label" and "for" in attr:
            self.labels.append((attr["for"], line))
        if tag in ("input", "select", "textarea"):
            self.controls.append((tag, attr, line))

    def local_resource(self, raw, context, line):
        raw = raw.strip()
        parts = urlsplit(raw)
        if not raw or parts.scheme or parts.netloc or parts.query or raw.startswith(("/", "//", "\\")):
            self.fail(f"external or non-local resource {raw!r} in {context}", line)
            return
        target = (SITE / unquote(parts.path)).resolve()
        try:
            target.relative_to(SITE.resolve())
        except ValueError:
            self.fail(f"resource escapes site directory: {raw!r} in {context}", line)
        else:
            if not target.is_file() or target.stat().st_size == 0:
                self.fail(f"missing local resource {raw!r} in {context}", line)

    def link(self, attr, line):
        rels = set(attr.get("rel", "").lower().split())
        if not rels or not rels <= ASSET_RELS | META_RELS:
            self.fail(f"disallowed <link rel={attr.get('rel')!r}>", line)
            return
        href = attr.get("href", "").strip()
        if rels & ASSET_RELS:
            self.local_resource(href, "<link> asset", line)
        if "canonical" in rels:
            self.canonical.append((href, line))
        if "sitemap" in rels:
            self.sitemap_links.append((href, line))

    def anchor(self, href, line):
        href = href.strip()
        if href.startswith("#"):
            self.fragments.append((href, line))
        elif href.startswith(REPO_BLOB):
            path = unquote(href[len(REPO_BLOB):].split("#", 1)[0].split("?", 1)[0])
            target = (REPO / path).resolve()
            try:
                target.relative_to(REPO.resolve())
                inside = bool(path)
            except ValueError:
                inside = False
            if not inside or not target.is_file():
                self.fail(f"repository link target does not exist: {href}", line)

    def image(self, attr, line):
        if "src" not in attr:
            self.fail("<img> is missing src", line)
        else:
            self.local_resource(attr["src"], "<img> src", line)
        if "alt" not in attr:
            self.fail(f"<img> is missing alt ({attr.get('src', '?')})", line)
        width, height = attr.get("width", ""), attr.get("height", "")
        if not (width.isdigit() and height.isdigit() and int(width) > 0 and int(height) > 0):
            self.fail(f"<img> needs positive integer width and height ({attr.get('src', '?')})", line)

    def finish(self):
        ids = set(self.ids)
        for href, line in self.fragments:
            target = unquote(href[1:])
            if not target or target not in ids:
                self.fail(f"fragment {href!r} has no matching id", line)
        label_targets = set()
        for target, line in self.labels:
            if target not in ids:
                self.fail(f"label for={target!r} has no matching id", line)
            elif self.ids[target][0] not in LABELABLE:
                self.fail(f"label for={target!r} is not a labelable control", line)
            else:
                label_targets.add(target)
        for name, tokens, line in self.aria_refs:
            if not tokens:
                self.fail(f"empty {name}", line)
            for token in tokens:
                if token not in ids:
                    self.fail(f"{name} references missing id {token!r}", line)
        for tag, attr, line in self.controls:
            if tag == "input" and attr.get("type", "").strip().lower() == "hidden":
                continue
            control_id = attr.get("id", "")
            named = (
                control_id in label_targets
                or bool(attr.get("aria-label", "").strip())
                or bool(attr.get("aria-labelledby", "").strip())
            )
            if not named:
                self.fail(f"<{tag}> needs a label, aria-label or aria-labelledby", line)


def audit_sitemap(errors):
    try:
        raw = (SITE / "sitemap.xml").read_text(encoding="utf-8")
        if "<!doctype" in raw.lower() or "<!entity" in raw.lower():
            raise ValueError("DTD and entity declarations are not allowed")
        root = ET.fromstring(raw)
    except (OSError, UnicodeDecodeError, ET.ParseError, ValueError) as exc:
        errors.append(f"invalid sitemap.xml: {exc}")
        return None
    return [(node.text or "").strip() for node in root.findall(f".//{SITEMAP_NS}loc")]


def main():
    errors = []
    for name in ("index.html", "styles.css", "sitemap.xml"):
        path = SITE / name
        if not path.is_file() or path.stat().st_size == 0:
            errors.append(f"missing required file: site/{name}")
    if errors:
        return report(errors)

    audit = Audit(errors)
    audit.feed((SITE / "index.html").read_text(encoding="utf-8"))
    audit.close()
    audit.finish()

    css = re.sub(r"/\*.*?\*/", "", (SITE / "styles.css").read_text(encoding="utf-8"), flags=re.S)
    if "@import" in css.lower():
        errors.append("CSS @import is not allowed")
    for match in CSS_URL.finditer(css):
        audit.local_resource(match.group(2), "styles.css url()", None)

    locations = audit_sitemap(errors)
    if len(audit.canonical) != 1:
        errors.append(f"expected exactly one canonical link, found {len(audit.canonical)}")
    else:
        canonical, line = audit.canonical[0]
        parts = urlsplit(canonical)
        if parts.scheme != "https" or not parts.netloc:
            errors.append(f"canonical link must be an absolute https URL (line {line})")
        else:
            if locations is not None and locations != [canonical]:
                errors.append(f"sitemap.xml locations {locations!r} do not match canonical {canonical!r}")
            expected = urljoin(canonical, "sitemap.xml")
            if len(audit.sitemap_links) != 1:
                errors.append("expected exactly one sitemap link")
            for href, sitemap_line in audit.sitemap_links:
                if href != expected:
                    errors.append(f"sitemap link {href!r} does not match {expected!r} (line {sitemap_line})")
    return report(errors)


def report(errors):
    if errors:
        for error in errors:
            print(f"FAIL: {error}")
        print(f"site check failed: {len(errors)} problem(s)")
        return 1
    print("OK: site check passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
