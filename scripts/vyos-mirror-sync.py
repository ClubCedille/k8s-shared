#!/usr/bin/env python3
"""Run a temporary Kubernetes Job to add/remove VyOS mirror objects."""
import argparse
import importlib.util
import json
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMESPACE = "vyos-mirror"
TOOL_DIR = ROOT / "apps/vyos-mirror" / "tooling"
TEMPLATE_DIR = ROOT / "apps/vyos-mirror" / "runbook"
JOB_NAME = "vyos-mirror-sync-runbook"
POLICY_NAME = "vyos-mirror-runbook-egress"
INPUT_CONFIGMAP = "vyos-mirror-runbook-input"
TOOLS_CONFIGMAP = "vyos-mirror-runbook-tools"
TEMP_RESOURCES = [
    ("job", JOB_NAME),
    ("networkpolicy", POLICY_NAME),
    ("configmap", INPUT_CONFIGMAP),
    ("configmap", TOOLS_CONFIGMAP),
]


def load_worker():
    path = TOOL_DIR / "sync_from_manifest.py"
    spec = importlib.util.spec_from_file_location("vyos_sync_worker", path)
    worker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(worker)
    return worker


def kubectl(args, *, capture=False, check=True):
    return subprocess.run(
        ["kubectl", *args],
        text=True,
        capture_output=capture,
        check=check,
    )


def validate_target():
    for resource, name in (
        ("configmap", "vyos-mirror"),
        ("secret", "vyos-mirror"),
        ("objectbucketclaim", "vyos-mirror"),
    ):
        kubectl(["get", resource, name, "-n", NAMESPACE], capture=True)


def ensure_no_stale_run():
    existing = []
    for resource, name in TEMP_RESOURCES:
        result = kubectl(["get", resource, name, "-n", NAMESPACE], capture=True, check=False)
        if result.returncode == 0:
            existing.append(f"{resource}/{name}")
    if existing:
        raise RuntimeError(
            "temporary runbook resources already exist; inspect and clean them before retrying: "
            + ", ".join(existing)
        )


def create_configmap(name, files):
    args = ["create", "configmap", name, "-n", NAMESPACE]
    args.extend(f"--from-file={key}={path}" for key, path in files)
    args.append("--labels=app.kubernetes.io/managed-by=vyos-mirror-runbook")
    kubectl(args)


def job_state():
    result = kubectl(["get", "job", JOB_NAME, "-n", NAMESPACE, "-o", "json"], capture=True)
    status = json.loads(result.stdout).get("status", {})
    conditions = {condition["type"]: condition.get("status") for condition in status.get("conditions", [])}
    if conditions.get("Complete") == "True":
        return "complete"
    if conditions.get("Failed") == "True":
        return "failed"
    return "running"


def print_job_logs():
    kubectl(["logs", f"job/{JOB_NAME}", "-n", NAMESPACE, "--all-containers=true"], check=False)


def cleanup():
    for kind, name in TEMP_RESOURCES:
        kubectl(["delete", kind, name, "-n", NAMESPACE, "--ignore-not-found", "--wait=true"], check=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="YAML input file (must be outside the Git repository)")
    parser.add_argument("--timeout", type=int, default=21600, help="Job timeout in seconds (default: 6 hours)")
    parser.add_argument("--yes", action="store_true", help="skip the confirmation prompt for deletes")
    args = parser.parse_args()

    manifest_path = args.manifest.expanduser().resolve(strict=True)
    if ROOT == manifest_path or ROOT in manifest_path.parents:
        parser.error("keep temporary source URLs out of Git; store the manifest outside the repository, e.g. /tmp")
    worker = load_worker()
    try:
        with manifest_path.open(encoding="utf-8") as source:
            _downloads, deletes = worker.validate_manifest(worker.yaml.safe_load(source))
    except Exception as exc:  # noqa: BLE001 - validation errors do not include URL values
        parser.error(str(exc))

    if deletes and not args.yes:
        print("The following exact bucket objects will be permanently deleted:")
        for path in deletes:
            print(f"  - {path}")
        if not sys.stdin.isatty():
            parser.error("deletes require an interactive confirmation, or pass --yes")
        if input('Type DELETE to continue: ') != "DELETE":
            raise SystemExit("delete confirmation did not match; no Job was started")

    validate_target()
    ensure_no_stale_run()
    context = kubectl(["config", "current-context"], capture=True).stdout.strip()
    print(f"Target context: {context}; namespace: {NAMESPACE}")

    try:
        create_configmap(INPUT_CONFIGMAP, [("manifest.yaml", manifest_path)])
        create_configmap(TOOLS_CONFIGMAP, [
            ("sync_from_manifest.py", TOOL_DIR / "sync_from_manifest.py"),
            ("generate_index.py", TOOL_DIR / "generate_index.py"),
            ("style.css", TOOL_DIR / "style.css"),
        ])
        kubectl(["apply", "-k", str(TEMPLATE_DIR)])

        deadline = time.monotonic() + args.timeout
        while time.monotonic() < deadline:
            state = job_state()
            if state != "running":
                print_job_logs()
                if state == "failed":
                    raise RuntimeError(f"one-off Job {JOB_NAME} failed")
                print("VyOS mirror update completed successfully")
                return
            time.sleep(10)
        print_job_logs()
        raise TimeoutError(f"one-off Job {JOB_NAME} exceeded {args.timeout} seconds")
    finally:
        cleanup()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        raise SystemExit("interrupted; temporary Kubernetes resources were cleaned up")
