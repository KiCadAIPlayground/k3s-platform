#!/usr/bin/env python3
"""Replace diagram fences in a docs tree by pre-rendered SVG images (for the Zensical variant, which has no d2/likec4 plugins).

usage: prerender.py DOCS_DIR
  ```d2 ... ```                         -> d2 CLI
  ::block-kroki{type="X"} + ```kroki``` -> POST to $KROKI_URL/X/svg (self-hosted Kroki); type d2 falls back to the d2 CLI
  ```likec4-view <id>``` blocks         -> link to the pre-rendered view SVG assets/diagrams/architecture/<id>.svg (made by build.sh)
SVGs go to DOCS_DIR/assets/diagrams/auto/<sha1>.svg (content-addressed: unchanged sources keep their file).
"""
import hashlib, os, re, subprocess, sys, urllib.request

root = sys.argv[1]
kroki = os.environ.get("KROKI_URL", "").rstrip("/")
auto = os.path.join(root, "assets", "diagrams", "auto")
FENCE = re.compile(r"(?P<pre>^::block-kroki\{(?P<attrs>[^}\n]*)\}[ \t]*\n)?^(?P<f>`{3,})(?P<lang>d2|kroki|likec4-view)(?P<info>[^\n]*)\n(?P<body>.*?)^(?P=f)[ \t]*$", re.S | re.M)
ok = bad = 0


def render_d2(src):
    return subprocess.run(["d2", "--layout=elk", "-", "-"], input=src.encode(), capture_output=True, check=True, timeout=120).stdout


def render_kroki(typ, src):
    if typ == "d2" or not kroki:
        if typ != "d2":
            raise RuntimeError("no KROKI_URL for type " + typ)
        return render_d2(src)
    req = urllib.request.Request(f"{kroki}/{typ}/svg", data=src.encode(), headers={"Content-Type": "text/plain"})
    return urllib.request.urlopen(req, timeout=60).read()


for dirpath, _, files in os.walk(root):
    for name in files:
        if not name.endswith(".md"):
            continue
        path = os.path.join(dirpath, name)
        text = open(path, encoding="utf-8").read()

        def sub(m):
            global ok, bad
            lang, body = m.group("lang"), m.group("body")
            rel_root = os.path.relpath(root, dirpath)
            try:
                if lang == "likec4-view":
                    view = (body.strip().splitlines() or [""])[0].strip()
                    svg_rel = os.path.join(rel_root, "assets", "diagrams", "architecture", view + ".svg")
                    if not os.path.exists(os.path.join(root, "assets", "diagrams", "architecture", view + ".svg")):
                        raise RuntimeError("no pre-rendered view " + view)
                    ok += 1
                    return f"![{view}]({svg_rel})\n\n[Interactive view](https://architecture.gedicke.dev/#/view/{view})"
                if lang == "kroki":
                    typ = (re.search(r'type="([a-z0-9]+)"', m.group("attrs") or "") or [None, "graphviz"])[1]
                    svg = render_kroki(typ, body)
                else:
                    svg = render_d2(body)
                h = hashlib.sha1(body.encode()).hexdigest()[:16]
                os.makedirs(auto, exist_ok=True)
                open(os.path.join(auto, h + ".svg"), "wb").write(svg)
                ok += 1
                return f"![diagram]({os.path.join(rel_root, 'assets', 'diagrams', 'auto', h + '.svg')})"
            except Exception as e:  # keep the source visible rather than failing the site
                bad += 1
                print(f"warn: {path}: {lang} block not rendered: {e}", file=sys.stderr)
                return m.group(0)

        new = FENCE.sub(sub, text)
        if new != text:
            open(path, "w", encoding="utf-8").write(new)
print(f"prerender: {ok} rendered, {bad} left as source")
