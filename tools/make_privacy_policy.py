#!/usr/bin/env python3
"""Render docs/privacy-policy.md to a self-contained docs/privacy-policy.html, and the same
page to site/privacy.html (the folder to host, e.g. on Cloudflare Pages).

The markdown is the one source (the app bundles it as is). Placeholders such as
{{HORA_PUBLISHER_NAME}} are filled from the build settings of the same name in project.yml,
so they are set in one place. The page records the SHA-256 of the markdown it was made from;
a unit test (PrivacyPolicyTests) fails if the two drift apart.

Usage: python3 tools/make_privacy_policy.py
"""
import hashlib
import html
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "docs" / "privacy-policy.md"
TARGET = ROOT / "docs" / "privacy-policy.html"
SITE = ROOT / "site" / "privacy.html"
PROJECT = ROOT / "project.yml"
TOKENS = ["HORA_PUBLISHER_NAME", "HORA_PRIVACY_CONTACT"]


def build_setting(name: str) -> str:
    """The first `NAME: value` in project.yml (quotes removed); "" if absent."""
    m = re.search(rf"^\s*{name}:\s*(.*?)\s*$", PROJECT.read_text(encoding="utf-8"), re.M)
    if not m:
        return ""
    value = m.group(1)
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        value = value[1:-1]
    return value.strip()


def substitute(text: str) -> str:
    for token in TOKENS:
        value = build_setting(token) or f"[{token}]"
        text = text.replace("{{%s}}" % token, value)
    return text


EMAIL = re.compile(r"\b[\w.+-]+@[\w-]+(\.[\w-]+)+\b")


def inline(text: str) -> str:
    out = html.escape(text, quote=False)
    out = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", out)
    out = re.sub(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", r'<a href="\2">\1</a>', out)
    out = EMAIL.sub(lambda m: f'<a href="mailto:{m.group(0)}">{m.group(0)}</a>', out)
    return out


def blocks(md: str):
    """Same subset as PrivacyPolicy.blocks(from:) in the app."""
    result, paragraph = [], []

    def flush():
        if paragraph:
            result.append(("p", " ".join(paragraph)))
            paragraph.clear()

    for raw in md.splitlines():
        line = raw.strip()
        if not line:
            flush()
        elif line.startswith("## "):
            flush(); result.append(("h2", line[3:]))
        elif line.startswith("# "):
            flush(); result.append(("h1", line[2:]))
        elif line.startswith("- "):
            flush(); result.append(("li", line[2:]))
        elif result and result[-1][0] == "li" and not paragraph and raw.startswith("  "):
            result[-1] = ("li", result[-1][1] + " " + line)
        else:
            paragraph.append(line)
    flush()
    return result


def body(md: str) -> str:
    parts, in_list = [], False
    for kind, text in blocks(md):
        if kind == "li" and not in_list:
            parts.append("<ul>"); in_list = True
        if kind != "li" and in_list:
            parts.append("</ul>"); in_list = False
        tag = {"h1": "h1", "h2": "h2", "p": "p", "li": "li"}[kind]
        parts.append(f"<{tag}>{inline(text)}</{tag}>")
    if in_list:
        parts.append("</ul>")
    return "\n".join(parts)


STYLE = """
:root { color-scheme: light dark; --bg: #ffffff; --fg: #1c1c1e; --muted: #6c6c70; --accent: #5b55d6; --rule: #e5e5ea; }
@media (prefers-color-scheme: dark) { :root { --bg: #000000; --fg: #f2f2f7; --muted: #a1a1a6; --accent: #9d98ff; --rule: #2c2c2e; } }
* { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body { margin: 0; background: var(--bg); color: var(--fg); font: 17px/1.55 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; }
main { max-width: 680px; margin: 0 auto; padding: 32px 16px 64px; }
h1 { font-size: 30px; line-height: 1.2; margin: 0 0 8px; }
h2 { font-size: 20px; margin: 32px 0 8px; padding-top: 16px; border-top: 1px solid var(--rule); }
p, ul { margin: 0 0 12px; }
ul { padding-left: 22px; }
li { margin: 0 0 8px; }
a { color: var(--accent); }
h1 + p { color: var(--muted); }
"""


def main() -> None:
    source = SOURCE.read_text(encoding="utf-8")
    digest = hashlib.sha256(source.encode("utf-8")).hexdigest()
    md = substitute(source)
    title = next((t for k, t in blocks(md) if k == "h1"), "Privacy Policy")
    page = f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="source-sha256" content="{digest}">
<title>{html.escape(title)}</title>
<style>{STYLE}</style>
</head>
<body>
<main>
{body(md)}
</main>
</body>
</html>
"""
    TARGET.write_text(page, encoding="utf-8")
    SITE.parent.mkdir(exist_ok=True)
    SITE.write_text(page, encoding="utf-8")
    missing = [t for t in TOKENS if not build_setting(t) or build_setting(t).startswith("[")]
    print(f"wrote {TARGET.relative_to(ROOT)} and {SITE.relative_to(ROOT)}")
    if missing:
        print("placeholders still to fill in project.yml: " + ", ".join(missing))


if __name__ == "__main__":
    main()
