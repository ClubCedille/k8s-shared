#!/usr/bin/env bash
# Remove Helm chart versions under */charts/ that are no longer referenced by
# the sibling kustomization's helmCharts block.
#
# charts/ is a local, ignored Helm build cache (see .gitignore) -- it is not
# committed. This script only removes versions that are clearly stale. It
# skips:
#   - nested charts/ directories (chart dependencies);
#   - charts/ directories whose parent has no kustomization;
#   - charts/ directories whose parent kustomization has no helmCharts
#     (e.g. rendered snapshots such as apps/patchets/base/charts).
#
# Usage:
#   scripts/prune-stale-charts.sh                 # dry-run, current directory
#   scripts/prune-stale-charts.sh --apply         # delete stale versions
#   scripts/prune-stale-charts.sh --include-orphans --apply
#   scripts/prune-stale-charts.sh --root /path/to/k8s-shared
#
# --include-orphans also removes charts/ directories whose parent has no
# kustomization at all (only do this after confirming the directory is not
# referenced by an Application).

set -euo pipefail

apply=false
include_orphans=false
root="."

while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply)
      apply=true
      shift
      ;;
    --include-orphans)
      include_orphans=true
      shift
      ;;
    --root)
      root="${2:?--root needs a directory}"
      shift 2
      ;;
    -h|--help)
      sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ ! -d "$root" ]; then
  echo "not a directory: $root" >&2
  exit 2
fi

apply="$apply" include_orphans="$include_orphans" python3 - "$root" <<'PY'
import os
import pathlib
import re
import shutil
import sys

root = pathlib.Path(sys.argv[1]).resolve()
apply = os.environ["apply"] == "true"
include_orphans = os.environ["include_orphans"] == "true"


def helm_entries(kustomization: pathlib.Path) -> set[str]:
    """Return the expected `charts/<name>-<version>` directory names."""
    expected: set[str] = set()
    in_helm_charts = False
    name: str | None = None
    for line in kustomization.read_text(errors="ignore").splitlines():
        if re.match(r"^\s*helmCharts:\s*$", line):
            in_helm_charts = True
            name = None
            continue
        if not in_helm_charts:
            continue
        # A top-level key ends the helmCharts block.
        if re.match(r"^\S", line):
            in_helm_charts = False
            name = None
            continue
        match = re.match(r'^\s*-\s*name:\s*"?([^"\s]+)"?', line)
        if match:
            name = match.group(1)
        match = re.match(r'^\s*name:\s*"?([^"\s]+)"?', line)
        if match:
            name = match.group(1)
        match = re.match(r'^\s*version:\s*"?([^"\s]+)"?', line)
        if match and name:
            expected.add(f"{name}-{match.group(1)}")
    return expected


def size(path: pathlib.Path) -> int:
    total = 0
    for dirpath, _dirnames, filenames in os.walk(path):
        for filename in filenames:
            try:
                total += (pathlib.Path(dirpath) / filename).stat().st_size
            except OSError:
                pass
    return total


def human(n: int) -> str:
    for unit in ("B", "KiB", "MiB", "GiB"):
        if n < 1024 or unit == "GiB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} GiB"


stale: list[pathlib.Path] = []
orphans: list[pathlib.Path] = []
skipped: list[pathlib.Path] = []

for charts in sorted(root.rglob("charts")):
    if not charts.is_dir():
        continue
    # Ignore nested chart dependencies (e.g. a chart bundling postgresql).
    if "charts" in charts.parent.parts:
        continue

    kustomization = charts.parent / "kustomization.yaml"
    if not kustomization.exists():
        kustomization = charts.parent / "kustomization.yml"
    if not kustomization.exists():
        orphans.append(charts)
        continue

    expected = helm_entries(kustomization)
    if not expected:
        skipped.append(charts)
        continue

    for child in sorted(charts.iterdir()):
        if child.is_dir() and child.name not in expected:
            stale.append(child)

if not stale and not orphans:
    print("No stale chart directories found.")
    sys.exit(0)

if skipped:
    print("Skipped (no helmCharts in the sibling kustomization):")
    for path in skipped:
        print(f"  {path.relative_to(root)}")
    print()

for label, paths in (("stale", stale), ("orphan", orphans)):
    for path in paths:
        print(f"{label}: {path.relative_to(root)} ({human(size(path))})")

if orphans and not include_orphans:
    print()
    print("Orphan charts/ directories were not removed (pass --include-orphans).")

targets = stale + (orphans if include_orphans else [])
if not apply:
    print()
    print(f"Dry run: {len(targets)} director{'y' if len(targets) == 1 else 'ies'} would be removed. Use --apply to delete.")
    sys.exit(0)

for path in targets:
    shutil.rmtree(path)
print()
print(f"Removed {len(targets)} director{'y' if len(targets) == 1 else 'ies'}.")
PY
