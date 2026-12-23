# VyOS mirror image runbook

Use this runbook to add/replace images in the VyOS mirror or remove an exact
object. The source URLs belong in a temporary YAML file outside the repository;
they are passed to a short-lived Kubernetes Job and are not stored in Git.

## Layout

Objects are organized by version, use, then platform:

```text
<version>/install/<platform>/<filename>   # QCOW2 installation images
<version>/update/<platform>/<filename>    # ISO update images
```

The Job refreshes checksums and generates a styled `index.html` at the bucket
root and every directory level, like `mirror.etsmtl.club`.

## Prepare the input YAML

Create a file outside the repository, for example `/tmp/vyos-images.yaml`:

```yaml
downloads:
  - url: "https://downloads.example.invalid/vyos-1.6.0-S1-proxmox-amd64.qcow2"
    path: 1.6.0-S1/install/proxmox/vyos-1.6.0-S1-proxmox-amd64.qcow2
  - url: "https://downloads.example.invalid/vyos-1.6.0-S1-proxmox-amd64.iso"
    path: 1.6.0-S1/update/proxmox/vyos-1.6.0-S1-proxmox-amd64.iso

deletes:
  - path: 1.4.5-S2/update/proxmox/vyos-1.4.5-S2-proxmox-amd64.iso
```

- `downloads` is optional; each entry requires an HTTPS `url` and a bucket-relative
  `path`. Existing objects at that path are replaced.
- `deletes` is optional; each entry names one exact object path (a plain string
  is also accepted). It does not recursively delete a folder.
- A path cannot be absolute, contain `..`, or target generated `index.html` or
  `.checksums.json` metadata. The same path cannot be both downloaded and deleted
  in one run.
- A missing delete target is skipped with a warning. A deleted object is not
  recoverable from this runbook; verify the exact path first. The launcher lists
  all delete paths and asks you to type `DELETE` before starting the Job; use
  `--yes` only for an intentional non-interactive run.
- At least one download or delete is required. Empty lists may be omitted.

## Run the one-off sync

Check the active cluster context and the bucket claim before running:

```bash
kubectl config current-context
kubectl get objectbucketclaim vyos-mirror -n vyos-mirror
```

Run from the repository root. The local launcher requires Python 3 and PyYAML
(`python3 -m pip install --user PyYAML` if the `yaml` module is unavailable):

```bash
python3 scripts/vyos-mirror-sync.py /tmp/vyos-images.yaml
```

The launcher validates the YAML and creates temporary input/tool ConfigMaps.
It applies the one-off Job and egress NetworkPolicy from the Kustomize manifests
in `apps/vyos-mirror/runbook/`, waits for completion, prints logs, then deletes
the temporary resources. That nested Kustomization is linted independently and
is intentionally not referenced by the app's production Kustomization, so the
runbook Job is never deployed by ArgoCD. The Job downloads one
file at a time, uploads it using the ObjectBucketClaim credentials, applies
requested deletions, updates checksums, and regenerates the directory indexes.
The manifest is rejected if it is inside the Git working tree.

The scratch volume is limited to 8 GiB because files are processed one at a
time. Increase `emptyDir.sizeLimit` and the Job's ephemeral-storage limit in
`scripts/vyos-mirror-sync.py` before syncing an individual image larger than
that. A failed run can leave already uploaded objects in the bucket; rerunning
the same manifest is safe, and indexes are refreshed when the run succeeds.

## Verify

After a successful run, use an authenticated browser session to visit
`https://vyos.mirror.etsmtl.club/`. The public URL redirects unauthenticated
requests to Authentik. Browse the version, `install`/`update`, and platform
folders; individual pages include file sizes and SHA256/SHA1/MD5 checksums.

The Job logs report each uploaded/deleted object and the number of generated
indexes. If the launcher is interrupted abruptly and cannot clean up, find and
remove its temporary resources with:

```bash
kubectl get jobs,configmaps,networkpolicies -n vyos-mirror \
  -l app.kubernetes.io/managed-by=vyos-mirror-runbook
```

Use the resource names returned by that command with `kubectl delete`. Do not
remove the OBC-generated `vyos-mirror` ConfigMap or Secret.
