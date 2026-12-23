#!/usr/bin/env python3
"""Run a temporary Kubernetes Job to add/remove VyOS mirror objects."""
import argparse
import importlib.util
import json
import subprocess
import sys
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMESPACE = "vyos-mirror"
TOOL_DIR = ROOT / "apps/vyos-mirror" / "tooling"


def load_worker():
    path = TOOL_DIR / "sync_from_manifest.py"
    spec = importlib.util.spec_from_file_location("vyos_sync_worker", path)
    worker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(worker)
    return worker


def kubectl(args, *, input_text=None, capture=False, check=True):
    return subprocess.run(
        ["kubectl", *args],
        input=input_text,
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


def configmap(name, files):
    args = ["create", "configmap", name, "-n", NAMESPACE]
    args.extend(f"--from-file={key}={path}" for key, path in files)
    args.extend(["--labels=app.kubernetes.io/managed-by=vyos-mirror-runbook"])
    kubectl(args)


def resources(suffix):
    job_name = f"vyos-mirror-sync-{suffix}"
    input_name = f"vyos-mirror-input-{suffix}"
    tools_name = f"vyos-mirror-tools-{suffix}"
    policy_name = f"vyos-mirror-egress-{suffix}"
    pod_labels = {"app": "vyos-mirror-runbook", "runbook-id": suffix}

    policy = {
        "apiVersion": "networking.k8s.io/v1",
        "kind": "NetworkPolicy",
        "metadata": {
            "name": policy_name,
            "namespace": NAMESPACE,
            "labels": {"app.kubernetes.io/managed-by": "vyos-mirror-runbook"},
        },
        "spec": {
            "podSelector": {"matchLabels": pod_labels},
            "policyTypes": ["Egress"],
            "egress": [{}],
        },
    }
    job = {
        "apiVersion": "batch/v1",
        "kind": "Job",
        "metadata": {
            "name": job_name,
            "namespace": NAMESPACE,
            "labels": {"app.kubernetes.io/managed-by": "vyos-mirror-runbook"},
        },
        "spec": {
            "backoffLimit": 0,
            "activeDeadlineSeconds": 21600,
            "template": {
                "metadata": {"labels": pod_labels},
                "spec": {
                    "restartPolicy": "Never",
                    "securityContext": {"seccompProfile": {"type": "RuntimeDefault"}},
                    "containers": [{
                        "name": "sync",
                        "image": "rclone/rclone:1.68.2",
                        "imagePullPolicy": "Always",
                        "command": [
                            "sh", "-c",
                            "apk add --no-cache curl python3 py3-yaml >/dev/null && "
                            "exec python3 /opt/tooling/sync_from_manifest.py /input/manifest.yaml",
                        ],
                        "envFrom": [
                            {"configMapRef": {"name": "vyos-mirror"}},
                            {"secretRef": {"name": "vyos-mirror"}},
                        ],
                        "securityContext": {
                            "allowPrivilegeEscalation": False,
                            "capabilities": {"drop": ["ALL"]},
                        },
                        "volumeMounts": [
                            {"name": "input", "mountPath": "/input", "readOnly": True},
                            {"name": "tools", "mountPath": "/opt/tooling", "readOnly": True},
                            {"name": "scratch", "mountPath": "/scratch"},
                        ],
                        "resources": {
                            "requests": {"cpu": "100m", "memory": "256Mi", "ephemeral-storage": "512Mi"},
                            "limits": {"cpu": "1", "memory": "1Gi", "ephemeral-storage": "10Gi"},
                        },
                    }],
                    "volumes": [
                        {"name": "input", "configMap": {"name": input_name}},
                        {"name": "tools", "configMap": {"name": tools_name}},
                        {"name": "scratch", "emptyDir": {"sizeLimit": "8Gi"}},
                    ],
                },
            },
        },
    }
    return job_name, input_name, tools_name, policy_name, {"apiVersion": "v1", "kind": "List", "items": [policy, job]}


def job_state(name):
    result = kubectl(["get", "job", name, "-n", NAMESPACE, "-o", "json"], capture=True)
    status = json.loads(result.stdout).get("status", {})
    conditions = {condition["type"]: condition.get("status") for condition in status.get("conditions", [])}
    if conditions.get("Complete") == "True":
        return "complete"
    if conditions.get("Failed") == "True":
        return "failed"
    return "running"


def print_job_logs(name):
    kubectl(["logs", f"job/{name}", "-n", NAMESPACE, "--all-containers=true"], check=False)


def cleanup(names):
    for kind, name in names:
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
    context = kubectl(["config", "current-context"], capture=True).stdout.strip()
    suffix = uuid.uuid4().hex[:8]
    job_name, input_name, tools_name, policy_name, manifest = resources(suffix)
    temp_resources = [
        ("job", job_name),
        ("networkpolicy", policy_name),
        ("configmap", input_name),
        ("configmap", tools_name),
    ]

    print(f"Target context: {context}; namespace: {NAMESPACE}")
    try:
        configmap(input_name, [("manifest.yaml", manifest_path)])
        configmap(tools_name, [
            ("sync_from_manifest.py", TOOL_DIR / "sync_from_manifest.py"),
            ("generate_index.py", TOOL_DIR / "generate_index.py"),
            ("style.css", TOOL_DIR / "style.css"),
        ])
        kubectl(["apply", "-f", "-"], input_text=json.dumps(manifest))

        deadline = time.monotonic() + args.timeout
        while time.monotonic() < deadline:
            state = job_state(job_name)
            if state != "running":
                print_job_logs(job_name)
                if state == "failed":
                    raise RuntimeError(f"one-off Job {job_name} failed")
                print("VyOS mirror update completed successfully")
                return
            time.sleep(10)
        print_job_logs(job_name)
        raise TimeoutError(f"one-off Job {job_name} exceeded {args.timeout} seconds")
    finally:
        cleanup(temp_resources)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        raise SystemExit("interrupted; temporary Kubernetes resources were cleaned up")
