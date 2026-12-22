# DCI Remboursements (summercamp-remboursements) sur k8s-shared

Déploiement de [`dciets/summercamp-remboursements`](https://github.com/dciets/summercamp-remboursements)
(FastAPI + Angular + PostgreSQL + Redis) sur le domaine
`remboursements.dciets.com` (namespace `dci-remboursements`).

## Composants

| Composant | Image | Service |
|---|---|---|
| Frontend (nginx/Angular) | `ghcr.io/dciets/summercamp-remboursements-frontend:latest` | `frontend:80` |
| Backend (FastAPI + bot Discord) | `ghcr.io/dciets/summercamp-remboursements-backend:latest` | `backend:8000` |
| Redis (cache) | `redis:7.0` | `redis:6379` |
| PostgreSQL (CNPG) | `ghcr.io/cloudnative-pg/postgresql:17.2` | `dci-remboursements-postgresql-rw:5432` |

L'accès public passe par Authentik : le HTTPProxy de `remboursements.dciets.com`
vit dans le namespace `authentik` (`apps/authentik/resources/dci-remboursements.yaml`)
et envoie le trafic à l'outpost embarqué, qui forwarde vers le service `frontend`.
Seuls les membres du groupe Authentik `summercamp-chal-designers` (rôle du même
nom, gérés dans `terraform/authentik/apps/dci_remboursements/`) peuvent entrer.
L'application conserve son login Microsoft Entra pour ses intégrations
Sharepoint/Graph : l'usager peut
donc avoir deux connexions à faire. Les timeouts 600s sur `/api` sont conservés
via `prod/nginx-configmap.yaml` (nginx fait maintenant le proxy vers `backend`).

Comme le flux de login Authentik tourne sur l'hôte proxifié, la source OAuth
`ets-azuread` envoie à Microsoft le callback
`https://remboursements.dciets.com/source/oauth/callback/ets-azuread/`. Cette URI
doit être ajoutée (plateforme **Web**) à l'app registration Entra utilisée par la
source, en plus de `https://auth.etsmtl.club/source/oauth/callback/ets-azuread/`,
sinon Microsoft renvoie `AADSTS50011`.

Les noms de services `backend` et `redis` sont hardcodés dans l'application
(`nginx.conf` et `cache.py`) : ils ne doivent pas être renommés.

`argocd-image-updater` pince les deux images GHCR sur leur digest
(stratégie `digest`, pull secret `argocd/ghcr-clubcedille-secret`).

## Secrets Vault requis

Les objets `VaultStaticSecret` de `prod/vault.yaml` lisent les chemins suivants
dans le Vault du cluster shared (https://vault.etsmtl.club/, mount KV v2 `kv`) :

```text
kv/data/dci-remboursements/default/remboursements-secret
  ENTRA_PRIVATE_KEY               # CONTENU PEM de la clé privée Entra (pas un chemin)
  ENTRA_PRIVATE_KEY_PASSPHRASE    # vide si la clé n'est pas chiffrée
  ENTRA_CERT_THUMBPRINT
  ENTRA_CLIENT_ID
  ENTRA_TENANT_ID
  SESSION_SECRET
  SITE_ID
  SC_FOLDER_PATH
  DRIVE_ID
  WORKBOOK_ITEM_ID
  WORKSHEET_NAME
  TABLE_ID
  DISCORD_BOT_TOKEN

kv/data/dci-remboursements/default/remboursements-postgresql
  username   # sc-remboursements (doit correspondre a bootstrap.initdb.owner)
  password
```

Le pull secret `ghcr-clubcedille-secret` (redhatcop `VaultSecret`, même path et
même nom que les autres services du cluster) est créé depuis
`kv-system/default_passwords/docker` : rien à provisionner pour lui.

La policy Kubernetes `secret-reader` scope déjà
`kv/data/dci-remboursements/default/*` pour le service account `default` du
namespace (convention `kv/data/<namespace>/<sa>/*`), aucune policy Vault à créer.

## Provisionnement (à exécuter une fois)

```bash
export VAULT_ADDR=https://vault.etsmtl.club
vault login -method=oidc -path=oidc/authentik role=exec

# Identifiants PostgreSQL (utilisés par CNPG et le backend)
vault kv put kv/data/dci-remboursements/default/remboursements-postgresql \
  username=sc-remboursements \
  password="$(openssl rand -hex 16)"

# Configuration du backend
vault kv put kv/data/dci-remboursements/default/remboursements-secret \
  ENTRA_PRIVATE_KEY="$(cat /chemin/vers/entra-private-key.pem)" \
  ENTRA_PRIVATE_KEY_PASSPHRASE="" \
  ENTRA_CERT_THUMBPRINT="<thumbprint>" \
  ENTRA_CLIENT_ID="<client-id>" \
  ENTRA_TENANT_ID="<tenant-id>" \
  SESSION_SECRET="$(openssl rand -hex 32)" \
  SITE_ID="<sharepoint-site-id>" \
  SC_FOLDER_PATH="<folder>" \
  DRIVE_ID="<drive-id>" \
  WORKBOOK_ITEM_ID="<workbook-item-id>" \
  WORKSHEET_NAME="<feuille>" \
  TABLE_ID="<table-id>" \
  DISCORD_BOT_TOKEN="<token-bot>"
```

Notes :

- `ENTRA_PRIVATE_KEY` doit contenir le **contenu PEM** de la clé privée (c'est
  ce que le code attend en production, voir `config.py`) ; le certificat public
  est déjà embarqué dans l'image (`entra-app-public-cert.crt`).
- `FRONTEND_URL` et `REDIRECT_URI` ne sont pas dans Vault : ce sont des valeurs
  non sensibles posées dans `base/backend.yaml`
  (`https://remboursements.dciets.com` et
  `https://remboursements.dciets.com/api/auth/callback`).
- Le `DATABASE_URL` est construit dans le manifeste avec le scheme
  `postgresql+psycopg://` (le driver installé est `psycopg` 3, pas `psycopg2` ;
  le `postgresql://` de `compose.yaml` ne fonctionnerait pas tel quel).
