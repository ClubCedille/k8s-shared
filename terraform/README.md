# Automatisation Terraform

Chaque dossier sous `terraform/` est un **root Terraform indépendant**
(`tofu init`/`plan`/`apply` depuis son propre dossier), avec un backend
Kubernetes partagé via `~/.kube/config`:

- `authentik/` — groupes, rôles et config de marque Authentik (`state-authentik`);
- `outline/authentik-vault/`, `nodered/authentik-vault/`, `coder/authentik-vault/`,
  `coroot/authentik-vault/`, `matomo/authentik-vault/`, `penpot/authentik-vault/`,
  `hi-events/authentik-vault/`, `policy-reporter/authentik-vault/` — applications OIDC + secrets Vault.
- `grandmaster/authentik/`, `dci-remboursements/authentik/` — fournisseurs proxy
  + outpost embarqué (application derrière Authentik, sans code OIDC dans l'app).

Sur une PR, `.github/workflows/apply-tf.yml` vérifie le format et valide
les configurations sans backend, sans identifiants de production et sans
générer de plan. Les changements de droits doivent être revus avant fusion.

Après une modification de `terraform/` ou de `data/` sur `main`, les 13 plans
doivent tous réussir avant la première application. Chaque job d'application
recalcule son plan localement. Aucun plan n'est publié. Les jobs de production
utilisent l'environnement GitHub `opentofu-production`, à limiter à la branche
`main`. Y configurer `KUBECONFIG`, `AUTHENTIK_TOKEN`, `OUTLINE_DB_USER` et
`OUTLINE_DB_PASSWORD`. Ne pas conserver de copies accessibles aux PR.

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
- est limité à ce dépôt, à `main`, à ce workflow et à son environnement de production;
- ne peut gérer que les chemins Vault utilisés par les modules.

Pour une vérification manuelle sur `main`, laisser `apply` décoché. Cocher cette
option applique tous les changements en attente après les 13 vérifications.
