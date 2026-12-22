#!/usr/bin/env python3
"""Shows the website at http://localhost:8127, and keeps two things in site/index.html up to date.

- The version and date of the latest release, from this repository's tags.
- The addresses of the page's files. Browsers keep files, and run.js is fetched so late that even a full reload can miss
  a change to it. So each address ends in a few letters that depend on what's in the file.

Usage: scripts/site.py [port]
       scripts/site.py stamp   Only brings index.html up to date. Publishing the site does this too.
"""
import datetime, hashlib, http.server, pathlib, re, subprocess, sys

root = pathlib.Path(__file__).resolve().parent.parent
site = root / "site"
files = ["app.js", "scene.js", "run.js", "sound.js", "assets/music.mp3", "style.css", "scene.bin.gz", "inside.bin.gz"]


def git(*words):
    return subprocess.run(["git", "-C", root, *words], capture_output=True, text=True, check=True).stdout.split()


def replace(pattern, new, page):
    page, count = re.subn(pattern, new, page)
    if not count:
        sys.exit(f"index.html has nothing like {pattern}")
    return page


def stamp():
    page = site / "index.html"
    old = new = page.read_text()
    for name in files:
        mark = hashlib.sha256((site / name).read_bytes()).hexdigest()[:10]
        new = replace(rf'((?:href=|src=|": )"(?:\./)?{re.escape(name)})(?:\?v=\w+)?"', rf'\1?v={mark}"', new)
    if tags := git("tag", "--list", "v*", "--sort=-v:refname"):
        day = datetime.date.fromisoformat(git("log", "-1", "--format=%cs", tags[0])[0])
        new = replace(r'(<span id="version">)[^<]*', rf"\g<1>{tags[0][1:]}", new)
        new = replace(r"<time[^>]*>[^<]*", f'<time datetime="{day}">{day:%B} {day.day}, {day.year}', new)
    if new != old:
        page.write_text(new)


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a):
        super().__init__(*a, directory=str(site))

    def do_GET(self):
        if self.path.split("?")[0] in ("/", "/index.html"):
            stamp()
        super().do_GET()

    def end_headers(self):
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()


if __name__ == "__main__":
    stamp()
    if sys.argv[1:] != ["stamp"]:
        http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if sys.argv[1:] else 8127), Handler).serve_forever()
