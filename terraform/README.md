# Automatisation Terraform

Chaque dossier sous `terraform/` est un **root Terraform indépendant**
(`tofu init`/`plan`/`apply` depuis son propre dossier), avec un backend
Kubernetes partagé via `~/.kube/config`:

- `authentik/` — root central Authentik (`state-authentik`) : groupes, rôles,
  mappings de scopes, config de marque, ainsi que toutes les applications
  OIDC/proxy et leurs secrets Vault. Chaque application est définie dans un
  module enfant sous `authentik/apps/<application>/`, monté par un fichier
  `app_<application>.tf`.
- `grafana/access/`, `monitoring/push-auth-vault/` — autres roots
  indépendants (non concernés par la matrice `apply-tf.yml`).

Les anciens roots `terraform/<application>/authentik-vault/` et
`terraform/{grandmaster,dci-remboursements}/authentik/` ont été fusionnés dans
`terraform/authentik` ; leurs états Terraform ont été migrés vers
`state-authentik`.

Le workflow `.github/workflows/apply-tf.yml` détecte les changements et
applique les modules concernés lorsqu'un changement est intégré à `main`.
Sur `pull_request`, il ne fait que planifier.

## Authentification à Vault

Le workflow utilise GitHub Actions OIDC pour s'authentifier à
`https://vault.etsmtl.club`. Il n'utilise aucun `VAULT_TOKEN` stocké.

Le rôle JWT et la politique Vault sont gérés dans :

```text
ClubCedille/k8s-base/common/vault/overlays/k8s-shared/github-actions-oidc.yaml
```

Cette configuration doit être fusionnée et synchronisée par Argo CD avant le
changement du workflow. Le Token Vault créé :

- est valide pendant au plus 30 minutes;
- est limité à ce dépôt, à `main` et à ce workflow;
- ne peut gérer que les chemins Vault utilisés par les modules.

`workflow_dispatch` permet de choisir manuellement un ou tous les modules
(`auth-only` ne fait que vérifier l'authentification).
