# Deployment structure report

Audit of how applications are laid out across the Cedille GitOps repositories,
with the outliers called out and a target layout to converge on.

- **Date:** initial audit 2026-09-30; updated 2026-12-16
- **Scope:** `k8s-shared` (application manifests). `k8s-base` / `k8s-foundation`
  (cluster platform) mentioned only where they interact.
- **Method:** every `*.argoapp.yaml` in the repo parsed for its source path,
  destination namespace and project; every `kustomization.yaml` classified by
  shape; results cross-checked against the 129 `Application` objects actually
  registered in the k8s-shared ArgoCD.

> **Mise à jour du 2026-12-16 :** les clusters `k8s-cedille-production-v2` et
> `k8s-cedille-sandbox` ont été entièrement retirés, ainsi que leurs dépôts et
> Applications. Les constats résolus depuis l'audit initial (divergences de
> chemins entre clusters, manifestes `.argoapp.yaml` manquants, suffixe
> `-shared`, renommage des `ingress.yaml`, conversion de `data_acq`, migration
> Ingress → HTTPProxy, question Nextcloud) ont été retirés de ce document.

---

## 1. The cluster and its repos

| Repo | Cluster | Applications |
|---|---|---|
| `k8s-shared` | `k8s-shared` (dev/shared) | 96 `*.argoapp.yaml` manifests; 129 Applications registered in ArgoCD |
| `k8s-base` / `k8s-foundation` | all (cluster platform) | ApplicationSets and platform components |

`k8s-cedille-production-v2` and `k8s-cedille-sandbox` no longer exist; the
cross-cluster path comparisons from the initial audit are therefore obsolete.

---

## 2. Regular (non-Helm) deployments

The dominant shape, and a good one:

```
apps/clubs/<club>/<app>/base/      shared, environment-agnostic manifests
apps/clubs/<club>/<app>/prod/     overlay: resources: ../base + env deltas
```

`base/` is never an ArgoCD target; it is pulled in by the overlay via
`resources: - ../base`.

Env dirs in use: `base`, `prod`, `dev`, `staging`. Consistent, no
`development`/`production` variants.

Conventions that are already solid and worth keeping:

- Each app carries its own `<app>.argoapp.yaml` in the repo.
- Most Applications use `CreateNamespace=true`, `automated.selfHeal: true`
  and `automated.prune: true`; a few are intentionally manual (for example
  `lanets-matchzy`) or disable pruning (`comets-inventree`).
- Ingress is uniformly `Contour` + cert-manager via HTTPProxy; no
  `networking.k8s.io/v1` `Ingress` manifests remain outside vendored charts.

---

## 3. Helm deployments

Helm apps follow **three different shapes**, which is the main source of
incoherence in this repo.

### Shape A — vendored chart + `helm/values.yaml`, inflated by kustomize
```
apps/<app>/charts/<chart>-<version>/     vendored chart
apps/<app>/helm/values.yaml              values
apps/<app>/kustomization.yaml            helmCharts: {...}
```
`authentik`, `matomo`, `scm-manager`, `penpot`, `exutoire/supabase`.
**This is the best-defined shape and should be the target.**

### Shape B — remote chart, values in `helm/values.yaml`
```
apps/<app>/helm/values.yaml
apps/<app>/kustomization.yaml            helmCharts: {repoURL, ...}
```
`grafana`, `loki`, `mimir`, `netbox`, `alloy-logs`, `nextcloud-new`,
`crd-schema-publisher`, `system/argocd`, `forgejo`.
Identical to A minus the vendored chart — a legitimate variant, but it means
"where is the chart version pinned?" has two different answers.

### Shape C — multi-source ArgoCD Helm chart + sibling resources
Applications using an ArgoCD `sources:` list with a remote chart, a `$values`
ref to `helm/values.yaml`, and a sibling `resources/` path for extra manifests.
`coder` (whose `resources/` has a `kustomization.yaml`) and `planka` (whose
`resources/` is still a raw directory) use this shape.

**Additionally inconsistent:** `capra`, `sonia` and `synapsets` wiki charts
vendored under `charts/wiki-2.2.24/` but with their values inlined in the
kustomization via `valuesInline:` instead of `helm/values.yaml` — Shape A with
the values half moved.

---

## 4. Outliers

Ranked by how much they cost you.

### 4.1 ArgoCD projects are fragmented
7 populated projects for 129 Applications: `k8s-shared` (104), `lanets` (9),
`applets` (6), `dci` (5), `algoets` (3), `common` (1), `conjure` (1). The
`default` and `k8s-foundation` projects exist but have no Applications in this
cluster. Most apps should be in the repo's own project; the single-app projects
add no value.

### 4.2 Naming oddities and stale directories
- `apps/clubs/veloom/wordpress/prod/httpproxy-etsmtl.yaml` sert
  `evovelo.etsmtl.ca` malgré la différence entre le nom du dossier et celui du
  site.
- `apps/dify/prod/ingress.yaml` is a Contour `HTTPProxy` despite its filename.
- `apps/kubero-ui` and `apps/kubero-operator` are unreferenced leftovers
  (legacy `argo.txt` manifests, not registered in ArgoCD).

### 4.3 `etsmtl.ca` is not covered by any external-dns instance
`k8s-base/common/external-dns` is scoped to `etsmtl.club` and
`external-dns-cedille` to `cedille.club`. Hosts on `etsmtl.ca`
(`wiki.capra`, `conjure`, `synapsets`, `saveursdegenie`, `cedille`, plus apexes
like `habitek.ca`) get no record management. Adding a hostname there is a manual
Cloudflare step that no manifest can express. Both instances are
`policy: upsert-only`, so nothing is ever deleted — the gap is creation only.

---

## 5. Target layout

Two shapes, and only two.

**Regular:**
```
apps/clubs/<club>/<app>/base/       shared manifests
apps/clubs/<club>/<app>/prod/      overlay + <app>.argoapp.yaml
```

**Helm — one shape, Shape A:**
```
apps/<app>/charts/<chart>-<version>/   vendored, version pinned
apps/<app>/helm/values.yaml            values
apps/<app>/kustomization.yaml          helmCharts:
apps/<app>/prod/<app>.argoapp.yaml     (if multi-env)
```

Rules to make it hold:

1. **Every** app is `base/` + at least one env overlay. No env-less app dirs
   (`grafana`, `loki`, `netbox`, `scm-manager`, `pkg-cache`, `etsmtl-club`,
   `vault-gh-roles`, `distro-mirror` are single-instance and can use `prod/`).
2. **Every** app is reached through a `kustomization.yaml`. No raw directory
   sources.
3. **Every** Application lives in the repo as a `<app>.argoapp.yaml`, in the
   repo's own ArgoCD project.
4. Helm values always in `helm/values.yaml`; never `valuesInline`, never
   rendered snapshots.
5. Files named after what they contain: `httpproxy.yaml`, `certificate.yaml`.

---

## 6. Suggested order of work

1. **Collapse the Helm shapes** (§3) onto Shape A. Largest change; do it app by
   app.
2. **Normalise ArgoCD projects** (§4.1).
3. **Clean up naming oddities and stale directories** (§4.2): rename
   `apps/dify/prod/ingress.yaml`, retire `apps/kubero-*`, align veloom naming if
   desired.
4. **Decide `etsmtl.ca`** (§4.3): add an external-dns instance for the zone, or
   document the manual step in the app README.
