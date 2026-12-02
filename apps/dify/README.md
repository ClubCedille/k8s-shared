# Dify sur k8s-shared

Dify a ete migre depuis le cluster `k8s-cedille-sandbox`
(`ClubCedille/k8s-cedille-sandbox/apps/dify`) vers le cluster `k8s-shared`.
Le chart et le layout sont volontairement identiques pour faciliter les
comparaisons.

## Differences avec le sandbox

| Element | Sandbox | Shared |
|---|---|---|
| Namespace | `dify` | `dify` |
| Domaine | `dify.sandbox.cedille.club` | `dify.etsmtl.club` |
| TLS | secret wildcard `tls-delegation/sandbox-tls` | `Certificate` cert-manager (`letsencrypt-etsmtl`) |
| Ingress | HTTPProxy | HTTPProxy |
| CNPG / Redis | `cephfs` | `ceph-rbd` (volumes RWO) |
| Backend Dify | `cephfs` RWX | `cephfs` RWX |
| Secrets | Vault sandbox (`kv/data/dify/default/*`) | Vault shared (`kv/data/dify/default/*`) |

## Secrets Vault requis

Les objets `VaultStaticSecret` de `prod/vault.yaml` lisent les chemins
suivants dans le Vault du cluster shared (mount KV v2 `kv`) :

```text
kv/data/dify/default/dify-vault-app
  SECRET_KEY
  INNER_API_KEY
  SANDBOX_API_KEY
  PLUGIN_DAEMON_KEY
  PLUGIN_DIFY_INNER_API_KEY
  PLUGIN_ADMIN_API_KEY

kv/data/dify/default/dify-vault-db
  username   # dify
  password

kv/data/dify/default/dify-vault-redis
  REDIS_PASSWORD
```

Exemple de provisionnement (necessite un token Vault avec write sur `kv/data/dify/*`) :

```bash
vault kv put kv/dify/default/dify-vault-app \
  SECRET_KEY="$(openssl rand -hex 32)" \
  INNER_API_KEY="$(openssl rand -hex 24)" \
  SANDBOX_API_KEY="$(openssl rand -hex 24)" \
  PLUGIN_DAEMON_KEY="$(openssl rand -hex 24)" \
  PLUGIN_DIFY_INNER_API_KEY="$(openssl rand -hex 24)" \
  PLUGIN_ADMIN_API_KEY="$(openssl rand -hex 24)"

vault kv put kv/dify/default/dify-vault-db \
  username=dify password="$(openssl rand -hex 24)"

vault kv put kv/dify/default/dify-vault-redis \
  REDIS_PASSWORD="$(openssl rand -hex 24)"
```

Le role Kubernetes `secret-reader` et le service account `default` du
namespace `dify` sont deja couverts par la policy existante
(`kv/data/<namespace>/<sa>/*`).

## Cutover

L'application peut etre deployee en parallele du sandbox : elle utilise un
namespace, un domaine et des secrets distincts. Une fois `dify.etsmtl.club`
valide, l'ancienne Application `dify-shared` du depot
`k8s-cedille-sandbox` peut etre supprimee.
