#!/usr/bin/env python3
"""Apply a temporary YAML manifest of VyOS object downloads and deletions."""
import hashlib
import json
import os
import subprocess
import sys
import urllib.parse
from pathlib import PurePosixPath

import yaml

RESERVED_NAMES = {"index.html", ".checksums.json"}
CHUNK_SIZE = 8 * 1024 * 1024


def object_path(value, field):
    if not isinstance(value, str) or not value or len(value) > 1024:
        raise ValueError(f"{field} must be a non-empty relative object path")
    if value.startswith("/") or "\\" in value or "\x00" in value:
        raise ValueError(f"{field} must be a relative POSIX object path: {value!r}")
    parts = value.split("/")
    if any(part in ("", ".", "..") or part.startswith(".") for part in parts):
        raise ValueError(f"{field} contains an empty, dot, or hidden path component: {value!r}")
    if parts[-1] in RESERVED_NAMES:
        raise ValueError(f"{field} targets reserved generated metadata: {value!r}")
    return value


def validate_manifest(document):
    if not isinstance(document, dict):
        raise ValueError("manifest root must be a YAML mapping")
    unknown = set(document) - {"downloads", "deletes"}
    if unknown:
        raise ValueError(f"unsupported top-level key(s): {', '.join(sorted(unknown))}")

    downloads = document.get("downloads", [])
    deletes = document.get("deletes", [])
    if not isinstance(downloads, list) or not isinstance(deletes, list):
        raise ValueError("downloads and deletes must be YAML lists")

    normalized_downloads = []
    download_paths = set()
    for index, item in enumerate(downloads):
        if not isinstance(item, dict) or set(item) != {"url", "path"}:
            raise ValueError(f"downloads[{index}] must contain exactly url and path")
        url = item["url"]
        parsed = urllib.parse.urlparse(url) if isinstance(url, str) else None
        if not parsed or parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
            raise ValueError(f"downloads[{index}].url must be an HTTPS URL")
        path = object_path(item["path"], f"downloads[{index}].path")
        if path in download_paths:
            raise ValueError(f"duplicate download path: {path}")
        download_paths.add(path)
        normalized_downloads.append({"url": url, "path": path})

    normalized_deletes = []
    delete_paths = set()
    for index, item in enumerate(deletes):
        if isinstance(item, str):
            raw_path = item
        elif isinstance(item, dict) and set(item) == {"path"}:
            raw_path = item["path"]
        else:
            raise ValueError(f"deletes[{index}] must be a path string or a mapping containing only path")
        path = object_path(raw_path, f"deletes[{index}].path")
        if path in delete_paths:
            raise ValueError(f"duplicate delete path: {path}")
        delete_paths.add(path)
        normalized_deletes.append(path)

    conflict = download_paths & delete_paths
    if conflict:
        raise ValueError(f"same path cannot be downloaded and deleted: {', '.join(sorted(conflict))}")
    if not normalized_downloads and not normalized_deletes:
        raise ValueError("manifest contains no downloads or deletes")
    return normalized_downloads, normalized_deletes


def rclone_env():
    env = os.environ.copy()
    required = ("BUCKET_NAME", "BUCKET_HOST", "BUCKET_PORT", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY")
    missing = [key for key in required if not env.get(key)]
    if missing:
        raise RuntimeError(f"missing bucket environment variable(s): {', '.join(missing)}")
    env.update({
        "RCLONE_CONFIG_S3_TYPE": "s3",
        "RCLONE_CONFIG_S3_PROVIDER": "Ceph",
        "RCLONE_CONFIG_S3_ENV_AUTH": "false",
        "RCLONE_CONFIG_S3_ACCESS_KEY_ID": env["AWS_ACCESS_KEY_ID"],
        "RCLONE_CONFIG_S3_SECRET_ACCESS_KEY": env["AWS_SECRET_ACCESS_KEY"],
        "RCLONE_CONFIG_S3_ENDPOINT": f"http://{env['BUCKET_HOST']}:{env['BUCKET_PORT']}",
    })
    return env


def run(command, env, *, capture=False, check=True):
    return subprocess.run(
        command,
        env=env,
        check=check,
        text=True,
        capture_output=capture,
    )


def list_objects(env):
    result = run(
        ["rclone", "lsjson", "--recursive", f"s3:{env['BUCKET_NAME']}", "--s3-no-check-bucket"],
        env,
        capture=True,
    )
    return json.loads(result.stdout)


def digest_file(path):
    hashes = {"sha256": hashlib.sha256(), "sha1": hashlib.sha1(), "md5": hashlib.md5()}
    with open(path, "rb") as image:
        while chunk := image.read(CHUNK_SIZE):
            for digest in hashes.values():
                digest.update(chunk)
    return {name: digest.hexdigest() for name, digest in hashes.items()}


def remote_path(bucket, path):
    return f"s3:{bucket}/{path}"


def changed_parent(path):
    parent = str(PurePosixPath(path).parent)
    return "" if parent == "." else parent


def update_checksums(changed_dirs, new_hashes, env):
    bucket = env["BUCKET_NAME"]
    objects = list_objects(env)
    current_files = {}
    sidecars = set()
    for obj in objects:
        if obj.get("IsDir"):
            continue
        path = PurePosixPath(obj["Path"])
        parent = changed_parent(obj["Path"])
        if path.name == ".checksums.json":
            sidecars.add(obj["Path"])
        elif path.name != "index.html":
            current_files.setdefault(parent, set()).add(path.name)

    for directory in sorted(changed_dirs):
        sidecar = f"{directory}/.checksums.json" if directory else ".checksums.json"
        existing = {}
        if sidecar in sidecars:
            result = run(["rclone", "cat", remote_path(bucket, sidecar), "--s3-no-check-bucket"], env, capture=True, check=False)
            if result.returncode == 0:
                try:
                    existing = json.loads(result.stdout)
                    if not isinstance(existing, dict):
                        existing = {}
                except json.JSONDecodeError:
                    print(f"warning: ignoring malformed checksum metadata for {directory or '.'}", file=sys.stderr)

        names = current_files.get(directory, set())
        checksums = {name: value for name, value in existing.items() if name in names}
        checksums.update(new_hashes.get(directory, {}))
        if names and checksums:
            directory_id = hashlib.sha256(directory.encode("utf-8")).hexdigest()[:12]
            local_sidecar = f"/tmp/vyos-checksums-{directory_id}.json"
            with open(local_sidecar, "w", encoding="utf-8") as output:
                json.dump(checksums, output, sort_keys=True)
            run(["rclone", "copyto", local_sidecar, remote_path(bucket, sidecar), "--s3-no-check-bucket"], env)
            os.remove(local_sidecar)
        elif sidecar in sidecars:
            run(["rclone", "deletefile", remote_path(bucket, sidecar), "--s3-no-check-bucket"], env)


def apply_manifest(manifest_path):
    with open(manifest_path, encoding="utf-8") as source:
        downloads, deletes = validate_manifest(yaml.safe_load(source))
    env = rclone_env()
    bucket = env["BUCKET_NAME"]
    before = list_objects(env)
    existing_paths = {obj["Path"] for obj in before if not obj.get("IsDir")}

    for path in deletes:
        if path not in existing_paths:
            print(f"warning: delete target does not exist; skipping {path}", file=sys.stderr)

    new_hashes = {}
    changed_dirs = {changed_parent(path) for path in deletes}
    scratch = "/scratch"
    os.makedirs(scratch, exist_ok=True)

    for item in downloads:
        path = item["path"]
        local_file = os.path.join(scratch, *PurePosixPath(path).parts)
        os.makedirs(os.path.dirname(local_file), exist_ok=True)
        result = subprocess.run(
            [
                "curl", "--fail", "--location", "--silent", "--show-error",
                "--retry", "5", "--retry-all-errors", "--retry-delay", "5",
                "--connect-timeout", "30", "--output", local_file, item["url"],
            ],
            text=True,
            capture_output=True,
        )
        if result.returncode != 0 or not os.path.isfile(local_file) or os.path.getsize(local_file) == 0:
            raise RuntimeError(f"download failed for {path}; source URL omitted from logs")
        size = os.path.getsize(local_file)
        hashes = digest_file(local_file)
        run(["rclone", "copyto", local_file, remote_path(bucket, path), "--s3-no-check-bucket"], env)
        directory = changed_parent(path)
        changed_dirs.add(directory)
        new_hashes.setdefault(directory, {})[PurePosixPath(path).name] = hashes
        os.remove(local_file)
        print(f"uploaded {path} ({size} bytes)")

    for path in deletes:
        if path in existing_paths:
            run(["rclone", "deletefile", remote_path(bucket, path), "--s3-no-check-bucket"], env)
            print(f"deleted {path}")

    if changed_dirs:
        update_checksums(changed_dirs, new_hashes, env)

    run(["python3", "/opt/tooling/generate_index.py"], env)
    print("VyOS mirror index and checksum metadata refreshed")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: sync_from_manifest.py /input/manifest.yaml")
    try:
        apply_manifest(sys.argv[1])
    except Exception as exc:  # noqa: BLE001 - keep signed URLs out of pod logs
        print(f"sync failed: {exc}", file=sys.stderr)
        raise SystemExit(1) from None


if __name__ == "__main__":
    main()
