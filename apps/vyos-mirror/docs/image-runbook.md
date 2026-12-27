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

## Download credentials

Browser users continue to access the SSO-protected
`https://vyos.mirror.etsmtl.club/`. Automation uses
`https://vyos-pull.mirror.etsmtl.club/` with Basic Auth. Its client credential
is stored at `kv/vyos-mirror/credentials/download` (fields `username` and
`password`). The APR1 verifier is stored separately at
`kv/vyos-mirror/default/vyos-mirror-htpasswd`; the `VaultStaticSecret` in this
app syncs only that verifier into Kubernetes. To create or rotate the
credential, run this from an authorized Vault CLI session:

```bash
export VAULT_ADDR=https://vault.etsmtl.club
vault login -method=oidc -path=oidc/authentik role=exec

set -eu
umask 077
PASSWORD=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 24)
HASH=$(printf '%s' "$PASSWORD" | openssl passwd -apr1 -stdin)
TMP=$(mktemp)
trap 'rm -f "$TMP"; unset PASSWORD HASH' EXIT
printf '%s' "$PASSWORD" | jq -Rs --arg username fleet \
  '{username:$username,password:.}' > "$TMP"
vault kv put kv/vyos-mirror/credentials/download @"$TMP"
vault kv put kv/vyos-mirror/default/vyos-mirror-htpasswd \
  htpasswd="fleet:$HASH"
```

Keep the client path available only to authorized provisioning identities;
never put the password or verifier in Git.

## Verify

After a successful run, verify the HTTPS endpoint with the mirror's Basic Auth
credential. Store the client credential from Vault at
`kv/vyos-mirror/credentials/download` in a mode-`0600` `.netrc` file:

```text
machine vyos-pull.mirror.etsmtl.club
login fleet
password <password-from-vault>
```

The browser hostname remains SSO-protected; browser auth is unchanged. For a
non-interactive download from the pull hostname, check a known image with:

```bash
URL="https://vyos-pull.mirror.etsmtl.club/<version>/<install-or-update>/<platform>/<image>"
curl --netrc --fail --location --output /tmp/vyos-image "$URL"
wget --netrc --output-document=/tmp/vyos-image "$URL"
```

The pull hostname enforces Basic Auth; Contour terminates HTTPS with TLS 1.3.
The existing browser hostname continues to require Authentik SSO. The RGW bucket
policy allows anonymous `GetObject` only on the internal storage endpoint, so
do not expose that endpoint directly or bypass either frontend.

The Job logs report each uploaded/deleted object and the number of generated
indexes. If the launcher is interrupted abruptly and cannot clean up, find and
remove its temporary resources with:

```bash
kubectl get jobs,configmaps,networkpolicies -n vyos-mirror \
  -l app.kubernetes.io/managed-by=vyos-mirror-runbook
```

Use the resource names returned by that command with `kubectl delete`. Do not
remove the OBC-generated `vyos-mirror` ConfigMap or Secret.
