#!/usr/bin/env python3
"""Render styled index.html files for every directory in the VyOS bucket."""
import html
import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import PurePosixPath

BUCKET = os.environ["BUCKET_NAME"]
LOCAL_OUT = os.environ.get("INDEX_OUT_DIR", "/tmp/rendered-index")
STYLE_PATH = os.environ.get("STYLE_PATH", "/opt/tooling/style.css")
MIRROR_TITLE = os.environ.get("MIRROR_TITLE", "Cedille VyOS mirror")
CHECKSUM_ALGOS = ("sha256", "sha1", "md5")
SKIP_NAMES = {"index.html", ".checksums.json"}


def human_size(n):
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if n < 1024 or unit == "TiB":
            return f"{n:.1f} {unit}" if unit != "B" else f"{n} B"
        n /= 1024


def list_objects():
    out = subprocess.run(
        ["rclone", "lsjson", "--recursive", f"s3:{BUCKET}", "--s3-no-check-bucket"],
        capture_output=True, check=True, text=True,
    ).stdout
    return json.loads(out)


def build_tree(objects):
    dirs = {"": {"dirs": {}, "files": [], "checksums_path": None}}

    def ensure_dir(path):
        if path not in dirs:
            dirs[path] = {"dirs": {}, "files": [], "checksums_path": None}
            parent = str(PurePosixPath(path).parent)
            parent = "" if parent == "." else parent
            ensure_dir(parent)
            dirs[parent]["dirs"][PurePosixPath(path).name] = path
        return dirs[path]

    for obj in objects:
        if obj.get("IsDir"):
            continue
        path = PurePosixPath(obj["Path"])
        if path.name == "index.html":
            continue
        parent = str(path.parent)
        parent = "" if parent == "." else parent
        ensure_dir(parent)
        if path.name == ".checksums.json":
            dirs[parent]["checksums_path"] = obj["Path"]
        elif path.name not in SKIP_NAMES:
            dirs[parent]["files"].append((path.name, obj["Size"], obj.get("ModTime", "")))

    return dirs


def load_checksums(path):
    if path is None:
        return {}
    endpoint = f"http://{os.environ['BUCKET_HOST']}:{os.environ['BUCKET_PORT']}"
    url = f"{endpoint}/{urllib.parse.quote(BUCKET)}/{urllib.parse.quote(path, safe='/')}"
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            return json.loads(response.read().decode("utf-8"))
    except Exception as exc:  # noqa: BLE001 - a missing checksum must not fail index generation
        print(f"warning: could not load checksums for {path}: {exc}", file=sys.stderr)
        return {}


def render(dir_path, entry, style_css):
    breadcrumb_parts = [p for p in dir_path.split("/") if p]
    crumbs = ['<a href="/">root</a>']
    acc = ""
    for part in breadcrumb_parts:
        acc += part + "/"
        crumbs.append(f'<a href="/{html.escape(acc)}">{html.escape(part)}</a>')
    breadcrumb = ' <span class="sep">/</span> '.join(crumbs)
    checksums = load_checksums(entry["checksums_path"])
    empty_checksum_cells = '<td class="checksum">-</td>' * len(CHECKSUM_ALGOS)
    rows = []

    if dir_path:
        parent = str(PurePosixPath(dir_path).parent)
        parent_href = "/" if parent in (".", "") else f"/{parent}/"
        rows.append(
            f'<tr><td><a class="icon-dir" href="{html.escape(parent_href)}">..</a></td>'
            f'<td class="size">-</td><td>-</td>{empty_checksum_cells}</tr>'
        )

    for name in sorted(entry["dirs"]):
        href = f"/{dir_path}/{name}/" if dir_path else f"/{name}/"
        rows.append(
            f'<tr><td><a class="icon-dir" href="{html.escape(href)}">{html.escape(name)}/</a></td>'
            f'<td class="size">-</td><td>-</td>{empty_checksum_cells}</tr>'
        )

    for name, size, modtime in sorted(entry["files"]):
        href = f"/{dir_path}/{name}" if dir_path else f"/{name}"
        modtime_short = modtime[:19].replace("T", " ")
        checksum = checksums.get(name)
        checksum_cells = "".join(
            f'<td class="checksum">{html.escape(checksum[algo])}</td>' if checksum else '<td class="checksum">-</td>'
            for algo in CHECKSUM_ALGOS
        )
        rows.append(
            f'<tr><td><a class="icon-file" href="{html.escape(href)}">{html.escape(name)}</a></td>'
            f'<td class="size">{human_size(size)}</td><td>{html.escape(modtime_short)}</td>'
            f'{checksum_cells}</tr>'
        )

    title = f"/{dir_path}/" if dir_path else "/"
    checksum_headers = "".join(f'<th class="checksum">{algo.upper()}</th>' for algo in CHECKSUM_ALGOS)
    empty_row = f'<tr><td colspan="{3 + len(CHECKSUM_ALGOS)}" class="muted">Empty</td></tr>'
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)} — {html.escape(MIRROR_TITLE)}</title>
<style>{style_css}</style>
</head>
<body>
<div class="wrap">
<h1>{html.escape(MIRROR_TITLE)}</h1>
<p class="subtitle">VyOS installation and update images</p>
<div class="breadcrumb">{breadcrumb}</div>
<div class="toolbar"><button type="button" onclick="document.getElementById('listing').classList.toggle('show-checksums')">Toggle checksums</button></div>
<div class="table-scroll">
<table id="listing">
<thead><tr><th>Name</th><th class="size">Size</th><th>Last modified</th>{checksum_headers}</tr></thead>
<tbody>
{''.join(rows) if rows else empty_row}
</tbody>
</table>
</div>
<footer>Mirrored from VyOS. ISO files are listed under update; QCOW2 files under install.</footer>
</div>
</body>
</html>
"""


def main():
    with open(STYLE_PATH, encoding="utf-8") as style_file:
        style_css = style_file.read()
    objects = list_objects()
    dirs = build_tree(objects)

    for dir_path, entry in dirs.items():
        out_path = os.path.join(LOCAL_OUT, dir_path, "index.html") if dir_path else os.path.join(LOCAL_OUT, "index.html")
        os.makedirs(os.path.dirname(out_path), exist_ok=True)
        with open(out_path, "w", encoding="utf-8") as index_file:
            index_file.write(render(dir_path, entry, style_css))

    generated = {
        str(PurePosixPath(dir_path) / "index.html") if dir_path else "index.html"
        for dir_path in dirs
    }
    existing = {
        obj["Path"] for obj in objects
        if not obj.get("IsDir") and PurePosixPath(obj["Path"]).name == "index.html"
    }
    for stale_path in sorted(existing - generated):
        subprocess.run(
            ["rclone", "deletefile", f"s3:{BUCKET}/{stale_path}", "--s3-no-check-bucket"],
            check=True,
        )

    subprocess.run(
        ["rclone", "copy", LOCAL_OUT, f"s3:{BUCKET}", "--s3-no-check-bucket"],
        check=True,
    )
    print(f"Rendered and uploaded {len(dirs)} index.html file(s)", file=sys.stderr)


if __name__ == "__main__":
    main()
