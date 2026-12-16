# Renommer un club (Authentik et Nextcloud)

`data/clubs.yaml` est la source de vérité pour les groupes `club-<nom>` et
`exec-<nom>` dans Authentik et Nextcloud, ainsi que pour le dossier de groupe
(`groupfolder`) Nextcloud portant `<nom>`.

Changer uniquement `data/clubs.yaml` ne renomme rien :

- dans Authentik, Terraform détruirait les groupes et le rôle `exec-<nom>`
  existants pour en créer des neufs, perdant les membres et les permissions
  objet ;
- dans Nextcloud, le job `nextcloud-setup` créerait des groupes vides et un
  nouveau groupfolder vide, laissant les données dans l'ancien groupfolder.

Il faut donc migrer les deux systèmes explicitement. Remplacer `<ancien>` et
`<nouveau>` par les noms des clubs.

> **Ordre important :** effectuer la migration Nextcloud (section 2) avant de
> pousser le changement de `data/clubs.yaml` et de laisser ArgoCD resynchroniser
> l'application `nextcloud-new`. Sinon le job `nextcloud-setup` crée un
> groupfolder vide pour `<nouveau>`.

## 1. Authentik : renommer les groupes et le rôle en place

Mettre à jour `data/clubs.yaml` (retirer l'entrée `<ancien>`, ajouter
`<nouveau>` avec le même quota et les mêmes `external_sites`).

Ajouter les blocs `moved` dans `terraform/authentik/groups.tf` pour conserver
l'état Terraform et les identifiants Authentik :

```hcl
moved {
  from = authentik_group.club["<ancien>"]
  to   = authentik_group.club["<nouveau>"]
}

moved {
  from = authentik_group.exec["<ancien>"]
  to   = authentik_group.exec["<nouveau>"]
}

moved {
  from = authentik_rbac_role.exec["<ancien>"]
  to   = authentik_rbac_role.exec["<nouveau>"]
}
```

Si le club avait une entrée dédiée dans `club_group_roles` (`locals.tf`), mettre
aussi à jour cette clé. Vérifier le plan :

```bash
cd terraform/authentik
tofu plan
```

Le plan doit être uniquement composé de mises à jour en place
(`~ update in-place`), avec les mentions `moved from ...`, et **aucun**
`destroy`/`create` :

- `authentik_group.club["<nouveau>"]` : `club-<ancien>` → `club-<nouveau>`
- `authentik_group.exec["<nouveau>"]` : `exec-<ancien>` → `exec-<nouveau>`
- `authentik_rbac_role.exec["<nouveau>"]` : `exec-<ancien>` → `exec-<nouveau>`

Appliquer :

```bash
tofu apply
```

Comme les objets sont renommés en place, leurs PK, leurs membres et les
permissions objet des rôles sont conservés. Vérifier que les permissions des
rôles `exec-*` sont toujours complètes :

```bash
cd ../..
TOKEN=$(awk -F'"' '/AUTHENTIK_API_TOKEN/{print $2}' terraform/authentik/terraform.tfvars)
AUTHENTIK_API_TOKEN="$TOKEN" scripts/reconcile-exec-perms.sh
```

Le script doit afficher `OK` pour `exec-<nouveau>` sur `exec-<nouveau>`,
`club-<nouveau>` et `(global)`. Si des grants manquent (par exemple après une
recréation accidentelle d'un groupe ou d'un rôle), relancer avec `--apply`.

Contrôles côté Authentik :

- les groupes `club-<nouveau>` et `exec-<nouveau>` existent, avec les mêmes
  membres que les anciens groupes ;
- le rôle `exec-<nouveau>` existe et est bien attaché au groupe
  `exec-<nouveau>` ;
- les noms `club-<ancien>` / `exec-<ancien>` / rôle `exec-<ancien>` n'existent
  plus.

## 2. Nextcloud : migrer les groupes et le groupfolder

Nextcloud n'a pas de commande `group:rename` : il faut créer les nouveaux
groupes, déplacer les membres, puis renommer le groupfolder existant afin de
conserver son `id`, son `rootId` et donc ses données.

Définir un helper pour appeler `occ` :

```bash
occ() { kubectl -n nextcloud-new exec deploy/nextcloud -c nextcloud -- php /var/www/html/occ "$@"; }
```

### 2.1 Relever l'état actuel

```bash
old_json=$(occ group:list --output=json)
jq '{club: .["club-<ancien>"], exec: .["exec-<ancien>"]}' <<<"$old_json"

folder_id=$(occ groupfolders:list --output=json \
  | jq -r '.[] | select(.mountPoint == "<ancien>") | .id')
echo "folder_id=$folder_id"

occ groupfolders:list --output=json \
  | jq --argjson id "$folder_id" \
    '.[] | select(.id == $id) | {id, mountPoint, rootId, storageId, quota, size, groups, manage}'
```

Noter le `rootId`, le `storageId`, la taille et les groupes/permissions avant
toute modification.

### 2.2 Créer les nouveaux groupes et copier les membres

```bash
occ group:add club-<nouveau>
occ group:add exec-<nouveau>

while IFS= read -r user; do
  occ group:adduser club-<nouveau> "$user"
done < <(jq -r '.["club-<ancien>"][]' <<<"$old_json")

while IFS= read -r user; do
  occ group:adduser exec-<nouveau> "$user"
done < <(jq -r '.["exec-<ancien>"][]' <<<"$old_json")
```

Cela inclut les comptes locaux présents dans `exec-<ancien>` (par exemple
`admin`) : `group:list` liste tous les membres du groupe.

### 2.3 Déplacer les permissions et renommer le groupfolder

Si le job `nextcloud-setup` a déjà créé un nouveau groupfolder vide
`<nouveau>`, le supprimer d'abord en vérifiant qu'il est vide :

```bash
occ groupfolders:list --output=json \
  | jq '.[] | select(.mountPoint == "<nouveau>") | {id, mountPoint, size}'
# occ groupfolders:delete <id-du-nouveau-dossier-vide>
```

Puis transférer l'accès à `$folder_id` et le renommer :

```bash
occ groupfolders:group "$folder_id" club-<nouveau> read write share delete
occ groupfolders:group "$folder_id" exec-<nouveau> read write share delete
occ groupfolders:permissions "$folder_id" --enable
occ groupfolders:permissions "$folder_id" -m -g exec-<nouveau>
occ groupfolders:rename "$folder_id" <nouveau>
```

Vérifier que le `mountPoint` vaut maintenant `<nouveau>`, avec le même `id`,
`rootId`, `storageId` et une taille non nulle.

### 2.4 Retirer les anciens groupes

Vérifier que le groupfolder n'a plus besoin des anciens groupes, puis retirer
leur accès et leur droit de gestion :

```bash
occ groupfolders:permissions "$folder_id" -r -g exec-<ancien>
occ groupfolders:group "$folder_id" -d club-<ancien>
occ groupfolders:group "$folder_id" -d exec-<ancien>
```

Contrôler le résultat avant de supprimer les groupes :

```bash
occ groupfolders:list --output=json \
  | jq --argjson id "$folder_id" \
    '.[] | select(.id == $id) | {id, mountPoint, rootId, storageId, quota, size, groups, manage}'
```

Les clés de `groups` et `manage` doivent uniquement référencer
`club-<nouveau>` et `exec-<nouveau>`. Supprimer ensuite les anciens groupes :

```bash
occ group:delete club-<ancien>
occ group:delete exec-<ancien>
```

### 2.5 Vérifier et resynchroniser

```bash
occ group:list --output=json \
  | jq '{club_nouveau: .["club-<nouveau>"], exec_nouveau: .["exec-<nouveau>"],
         club_ancien: .["club-<ancien>"], exec_ancien: .["exec-<ancien>"]}'

occ groupfolders:list --output=json \
  | jq --argjson id "$folder_id" \
    '.[] | select(.id == $id) | {id, mountPoint, rootId, quota, size, groups, manage}'
```

Les nouveaux groupes doivent contenir les mêmes membres, le groupfolder doit
avoir gardé le même `rootId`/`storageId` et sa taille, et les groupes
`*-<ancien>` doivent avoir disparu.

Ensuite seulement, pousser le changement de `data/clubs.yaml` et laisser
ArgoCD synchroniser `nextcloud-new`. Le job `nextcloud-setup` doit être
idempotent : il trouve les groupes et le `mountPoint` `<nouveau>`, et met
éventuellement à jour le quota. Vérifier ses logs pour confirmer qu'il
n'affiche pas `Creating groups` ni `Creating groupfolder`.

## 3. Effets visibles

- Les prochaines connexions OIDC vers Nextcloud portent les groupes
  `club-<nouveau>` et `exec-<nouveau>` (le regex d'autorisation
  `^(admin|club-.+|exec-.+)$` les accepte déjà).
- Le chemin du groupfolder dans Nextcloud passe de `/<ancien>` à `/<nouveau>`.
- Les sites externes configurés via `external_sites` dans `data/clubs.yaml`
  sont recalculés vers `club-<nouveau>` lors de la prochaine exécution de
  `nextcloud-setup`.
