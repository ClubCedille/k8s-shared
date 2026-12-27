# pkg-cache BasicAuth credentials

Every flavor in this app uses BasicAuth on its own dedicated sub-domain --
no mTLS anywhere (apt's GnuTLS client couldn't do client certs reliably,
see deployment.yaml; rather than split the fleet auth story across two
mechanisms, every other flavor uses the same BasicAuth pattern instead of
chasing mTLS support per package manager's TLS stack).

| Flavor  | Sub-domain                       | Secret                    |
|---------|-----------------------------------|----------------------------|
| apt     | `apt-cache.pkg.etsmtl.club`       | `apt-cache-htpasswd`       |
| dnf     | `dnf-cache.pkg.etsmtl.club`       | `dnf-cache-htpasswd`       |
| pacman  | `pacman-cache.pkg.etsmtl.club`    | `pacman-cache-htpasswd`    |
| pkg     | `freebsd-cache.pkg.etsmtl.club`   | `freebsd-cache-htpasswd`   |
| Nix     | `nix-cache.pkg.etsmtl.club`       | `nix-cache-htpasswd`       |

The `htpasswd` Kubernetes Secrets are synchronized from Vault by the
`VaultStaticSecret` resources in `resources/vault.yaml`; no credentials or
hashes belong in Git. Each flavor has its own independent password and Vault
entry. The readable client credential is kept separately from the verifier
mounted into Nginx:

| Flavor | Vault verifier (KV path) | Client credential (KV path) |
|--------|---------------------------|------------------------------|
| apt | `kv/pkg-cache/default/apt-cache-htpasswd` | `kv/pkg-cache/credentials/apt` |
| dnf | `kv/pkg-cache/default/dnf-cache-htpasswd` | `kv/pkg-cache/credentials/dnf` |
| pacman | `kv/pkg-cache/default/pacman-cache-htpasswd` | `kv/pkg-cache/credentials/pacman` |
| FreeBSD pkg | `kv/pkg-cache/default/freebsd-cache-htpasswd` | `kv/pkg-cache/credentials/freebsd-pkg` |
| Nix | `kv/pkg-cache/default/nix-cache-htpasswd` | `kv/pkg-cache/credentials/nix` |

The verifier entries each contain one field, `htpasswd`, with a value such as
`fleet:$apr1$...`. The client entries contain `username` and `password` and
are deliberately outside `pkg-cache/default/`, so the Kubernetes
`secret-reader` role cannot read plaintext passwords. Grant only the machine
provisioning identity the minimum read access it needs to the client paths.

## Creating or rotating credentials

Generate a different password for each flavor. This example keeps the
plaintext out of shell history and process arguments, stores it only in
Vault, and writes only the APR1 verifier into the path synchronized to
Kubernetes. Run it once per flavor, substituting the paths from the table:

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
vault kv put kv/pkg-cache/credentials/<flavor> @"$TMP"
vault kv put kv/pkg-cache/default/<secret-name> htpasswd="fleet:$HASH"
```

For example, `<flavor>` is `apt` and `<secret-name>` is
`apt-cache-htpasswd`. VaultStaticSecret reconciles the Kubernetes Secret
from the verifier path; do not create or edit that Kubernetes Secret by hand.
To retrieve a client credential for controlled provisioning, read only its
client path from Vault (for example,
`vault kv get kv/pkg-cache/credentials/apt`). Rotation updates both Vault
entries; the synced htpasswd file is projected into the existing Nginx
mount, so no password is committed to this repository.

## Fleet-side sources.list, not Acquire::http::Proxy

Confirmed live: `Acquire::http::Proxy "http://user:pass@apt-cache.pkg.etsmtl.club";`
always 401s against this nginx sidecar. apt's forward-proxy mode sends
credentials in a `Proxy-Authorization` header, which `ngx_http_auth_basic_module`
never looks at (it only checks `Authorization`, the origin-server header) --
nginx here isn't acting as an actual forward proxy, just a reverse
proxy/BasicAuth gate in front of apt-cacher-ng.

What works (confirmed live, `apt-get update` + `apt-get install`
end-to-end through Contour/TLS/nginx/apt-cacher-ng): point `sources.list`
directly at the cache with credentials in the URI, apt-cacher-ng's normal
direct-mirror addressing (`<cache-host>/<upstream-host>/<path>`):

```
Types: deb
URIs: https://fleet:PASSWORD@apt-cache.pkg.etsmtl.club/archive.ubuntu.com/ubuntu/
Suites: noble noble-updates noble-backports
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: https://fleet:PASSWORD@apt-cache.pkg.etsmtl.club/security.ubuntu.com/ubuntu/
Suites: noble-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
```

This is what the Ansible/CloudInit integration (issue: Mirror: intégration
Ansible) needs to template into fleet machines' `sources.list`, not a proxy
config.

## dnf (Fedora)

Confirmed live end-to-end (`dnf makecache` + `dnf install`) through
Contour/TLS/nginx BasicAuth/dl.fedoraproject.org. Unlike apt, dnf's
BasicAuth-in-URL works exactly as expected -- no proxy-vs-mirror
distinction to worry about, this is a plain reverse-proxy cache, not a
`http_proxy`-style forward proxy.

```
[fedora]
baseurl=https://fleet:PASSWORD@dnf-cache.pkg.etsmtl.club/pub/fedora/linux/releases/$releasever/Everything/$basearch/os/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-$releasever-$basearch
```

Note the `/pub/fedora` prefix -- this cache proxies `dl.fedoraproject.org`
verbatim (path-for-path), it doesn't rewrite Fedora's own layout.

## pacman (Arch)

Confirmed live end-to-end (`pacman -Sy` + `pacman -S`) through
Contour/TLS/nginx BasicAuth/pacoloco. pacoloco serves repos at its own
`/repo/<name>` path, matched directly by a dedicated HTTPProxy route:

```
Server = https://fleet:PASSWORD@pacman-cache.pkg.etsmtl.club/repo/archlinux/$repo/os/$arch
```

## pkg (FreeBSD)

**Not validated with the real `pkg` client** -- this Linux-only k8s
cluster has no FreeBSD container runtime available. Validated instead
with `curl` (real `meta.conf` and a real 9.6 MiB `packagesite.pkg` bundle,
both 200, clean TLS handshake) as an approximation. This carries the same
caveat that caught out the original apt+mTLS assumption: a client library
succeeding with `curl` doesn't guarantee identical behavior in the actual
package manager. The risk is lower here than it was for apt's client-cert
case though -- BasicAuth-in-URL is a much more uniformly-implemented
mechanism across HTTP client libraries than TLS client-cert auth is.
**Validate on a real FreeBSD box (or OPNsense, which is FreeBSD-based)
before relying on this for the fleet.**

```
FreeBSD: {
  url: "pkg+https://fleet:PASSWORD@freebsd-cache.pkg.etsmtl.club/${ABI}/latest",
  mirror_type: "srv",
  signature_type: "fingerprints",
  fingerprints: "/usr/share/keys/pkg",
  enabled: yes
}
```

## Nix

Confirmed live end-to-end: a real store path (`hello` from nixpkgs) copied
exclusively through this substituter, credentials embedded in the store
URL (Nix supports `user:pass@host` in substituter URLs natively, no
proxy-vs-mirror ambiguity like apt had):

```
substituters = https://fleet:PASSWORD@nix-cache.pkg.etsmtl.club
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
```

`trusted-public-keys` still needs to be `cache.nixos.org`'s key, not a
key of our own -- this cache is a transparent proxy in front of
cache.nixos.org, it doesn't re-sign anything.
