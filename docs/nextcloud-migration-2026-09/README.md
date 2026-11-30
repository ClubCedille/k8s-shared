# Nextcloud 2026 — migration terminée, instance unique

**Mis à jour le 2026-11-30.** Ce fichier est la source de vérité pour l'état des
projets Nextcloud 2026. Les autres documents de ce dossier et d'ailleurs dans le
repo sont soit opérationnels, soit historiques : leurs dates ne doivent pas être
lues comme l'état actuel.

## État autoritatif

Depuis le 2026-11-29, une seule instance Nextcloud est déployée. La source de
vérité reste les manifests GitOps de `apps/nextcloud-new`
(`resources/httpproxy.yaml`, `resources/certificate.yaml`,
`helm/*-values.yaml`, `resources/nextcloud-setup.bash`).

| | Instance autoritative (`nextcloud-new`) |
|---|---|
| Application ArgoCD | `k8s-shared-nextcloud-new` |
| Namespace | `nextcloud-new` |
| Domaine Nextcloud | `nextcloud.etsmtl.club` |
| Domaine Collabora | `collabora-nextcloud.etsmtl.club` |
| Image Nextcloud | `35.0.3-apache` |
| Image Collabora | `26.04.6.2.1` (chart `1.3.9`) |
| Schedule Velero | **`nextcloud-new-velero-schedule`**, quotidien 06:35, TTL 7 j |
| Archive B2 (CNPG) | `s3://k8s-shared-bucket/postgresql-nextcloud-new` |
| Backup fichiers (Garage) | `nextcloud-data-backup` : rclone → B2, quotidien 06:30, rétention 7 j |

L'ancienne instance (`k8s-shared-nextcloud`, namespace `nextcloud`,
`old-nextcloud.etsmtl.club`) a été décommissionnée le 2026-11-29 : Application
ArgoCD, manifests, runbook, patch et schedule Velero supprimés du repo. Le
nettoyage live a suivi le 2026-11-30 (voir « Suivi post-merge »). Son archive B2
`postgresql-nextcloud` est conservée en attendant une décision de rétention.

> **À propos de l'« adoption » des backups :** les backups Velero de l'ancienne
> instance n'ont pas été transférés à la nouvelle — un schedule et ses backups
> restent liés à leur namespace d'origine. Ce qui a été adopté, c'est la
> **couverture** : un schedule dédié `nextcloud-new-velero-schedule`, une archive
> CNPG distincte et un CronJob `rclone` pour le bucket Garage (Velero ne sait pas
> sauvegarder un S3 externe). Restaurer l'ancien PVC dans `nextcloud-new` aurait
> été contre-productif (config.php 33.x, données CephFS alors que la nouvelle
> instance lit ses fichiers dans Garage).

Le basculement a été effectué dans #719 (2026-11-23) : l'ancienne instance a
pris `old-nextcloud.*` / `old-collabora-nextcloud.*`, la nouvelle a repris
`nextcloud.*` / `collabora-nextcloud.*`. La fenêtre de rollback a été close
par avance le 2026-11-29, sans rollback : `nextcloud-new` est le « new normal ».

> Les anciens noms `new-nextcloud.etsmtl.club` et
> `new-collabora-nextcloud.etsmtl.club` n'existent plus dans les manifests ; le
> commentaire `trustedDomains` de `apps/nextcloud-new/helm/nextcloud-values.yaml`
> qui les documentait a été retiré. La suppression de l'entrée résiduelle
> `new-nextcloud.etsmtl.club` du `config.php` sur le PVC reste à confirmer en
> live (voir « Actions live restantes »).

## Chronologie

- **Septembre 2026 (stockage).** Migration du contenu Nextcloud de CephFS vers
  Garage (bucket `nextcloud-data`). L'estimation d'alors était de ~8 To (PR #347
  parlait de 8–10 TiB) ; une mesure réelle du 2026-11-25 donne **15,69 To
  (14,27 Tio, 737 568 objets)**. Voir `analyse-tiering-ceph-garage.md`.
- **2026-09-04 → 09-12 (tiering).** Expérimentation d'un étage chaud Ceph RGW /
  froid Garage via la storage class `GARAGE_COLD`. Révoquée à la suite du bug
  Ceph [tracker#80309](https://tracker.ceph.com/issues/80309) ; l'ObjectBucketClaim
  et le Job de lifecycle ont été supprimés le 2026-09-19 (#493). **Aucun tiering
  n'est actif sur Nextcloud aujourd'hui** : `OBJECTSTORE_S3_*` pointe directement
  vers GarageHQ. `GARAGE_COLD` reste utilisé par d'autres apps (voir
  `apps/distro-mirror/docs/lifecycle-runbook.md`).
- **2026-11-22 (#708).** Instance `nextcloud-new` activée (retrait des patches de
  maintenance : redirect, replicas 0, crons suspendus, setup job no-op), montée
  en Nextcloud 35 et Collabora 26.
- **2026-11-23 (#719, #720, #721).** Switchover des domaines, avec passage
  intermédiaire par Nextcloud 34.0.4 (#720) avant la version finale 35.0.3 (#721)
  — Nextcloud refuse un saut direct 33 → 35.
- **2026-11-23 (backup).** Ajout d'un schedule Velero dédié à `nextcloud-new`
  (`system/backups/nextcloud-new.yaml`) et d'un runbook de restore pour
  l'instance autoritative. Les deux schedules ont coexisté pendant la fenêtre
  de rollback, puis celui de l'ancienne instance a été retiré le 2026-11-29.
- **2026-11-23 (bucket S3).** Velero ne pouvant pas couvrir un bucket externe,
  ajout d'un CronJob `rclone` quotidien répliquant `nextcloud-data` (Garage) vers
  B2, avec une rétention de 7 jours alignée sur Velero, et d'un Job de
  restauration manuel. Voir `apps/nextcloud-new/restore-runbook/`.
- **2026-11-24 (incident PVC).** Le PVC `nextcloud-pvc` de `nextcloud-new` était
  un clone de l'ancienne instance, dimensionné à 30 Ti alors que le manifeste
  demande 20 Gi — ArgoCD bouclait sur un patch de réduction interdit. Le volume
  a été sauvegardé puis supprimé/recréé à 20 Gi. Voir la section dédiée ci-dessous.
- **2026-11-29 (décommissionnement).** Fenêtre de rollback close sans
  bascule arrière : suppression de l'Application ArgoCD, des manifests et du
  runbook de l'ancienne instance, retrait de son schedule Velero, et mise à
  jour de ce document pour une instance unique. L'archive B2
  `postgresql-nextcloud` est conservée tant que sa rétention n'est pas décidée.

## Incident du 2026-11-24 — recréation du PVC `nextcloud-new`

**Contexte.** Le sync ArgoCD (bloqué depuis le 18/11 sur la santé CNPG) a
finalement échoué sur
`PersistentVolumeClaim "nextcloud-pvc" is invalid: spec.resources.requests.storage:
Forbidden: field can not be less than status.capacity` : le PVC live faisait
30 Ti (clone de l'ancienne instance, données de 2025 à la racine) alors que le
manifeste n'a jamais demandé que 20 Gi depuis #347. Le merge de #726 (30 Ti)
avait débloqué le sync, puis #727 a restauré 20 Gi avant l'opération.

**Piège rencontré.** Le chart Nextcloud monte le PVC avec des `subPath` :
dans un pod qui monte directement le PVC sur `/var/www`, le `config.php` actif
est dans `/var/www/config/` (monté à `/var/www/html/config` dans le pod
Nextcloud), **pas** dans `/var/www/html/config/` (qui est un répertoire vide
hérité du clone). La première archive ne contenait que `html/` et `tmp/` et a
donc manqué `config.php` et `custom_apps`. Ils ont été récupérés sur l'ancienne
instance (encore en service à ce moment-là) avant sa suppression :
`instanceid` identique (`ocxmn448j6gf`), donc les chemins S3 restent valides.

**Actions réalisées.**
1. Sync ArgoCD mis en manuel, `deploy/nextcloud` à 0 répliques, cron suspendu.
2. Archive de `/var/www` (hors caches `preview`, inaccessibles sur CephFS) vers
   `s3://k8s-shared-bucket/nextcloud-new-pvc-backup/2026-11-24-pre-recreate-final.tar.gz`.
3. Suppression des anciens pods de cron qui retenaient le PVC, puis du PVC
   (`reclaimPolicy: Delete`), recréation à **20 Gi** depuis le manifeste.
4. Restauration de `html/` et `tmp/` depuis l'archive, copie de `config.php` et
   `custom_apps/` depuis l'ancienne instance. `config.php` réécrit avec
   `dbhost` sur `nextcloud-new`, `trusted_domains` à jour, `version` forcé à
   `35.0.3.2` (le schéma DB était déjà en 35, l'upgrade 33 → 35 direct est refusé).
5. `occ upgrade`, régénération du `data-fingerprint`, correction du `wopi_url`
   resté sur `new-collabora-nextcloud` (le setup Job n'avait pas été rejoué au
   switchover), puis reprise du deploy (3/3 Ready) et du sync ArgoCD.

**État final :** ArgoCD `Synced / Healthy`, 3/3 pods Ready, CNPG 3/3 healthy et
`ContinuousArchiving=True`, `version=35.0.3.2`, `maintenance=false`,
`needsDbUpgrade=false`. Les 6 backups CNPG du 18→23/11 ont échoué (plugin
barman absent du pod jusqu'au rolling restart du 24/11) ; le premier backup
réussi est attendu le 24/11 à 06:40 UTC.

## Fenêtre de rollback — fermée le 2026-11-29

La fenêtre ouverte après le switchover du 2026-11-23 a été close de façon
anticipée le 2026-11-29, aucun rollback n'ayant été demandé. La procédure de
rollback (`git revert a5bdc4c`, réappropriation des domaines par l'ancienne
instance, vérification des `trusted_domains` et `wopi_url`) n'est plus
applicable : l'ancienne instance n'existe plus. Elle reste consultable dans
l'historique Git de ce fichier.

## Décommissionnement de l'ancienne instance — effectué le 2026-11-29

- [x] Supprimer l'Application ArgoCD `k8s-shared-nextcloud` et le répertoire
      `apps/nextcloud/` (y compris son runbook et son patch) du repo.
- [x] Supprimer `system/backups/nextcloud.yaml` et sa référence dans
      `system/backups/kustomization.yaml` — après vérification que
      `nextcloud-new-velero-schedule` a bien produit son backup du 2026-11-29
      à 06:35 UTC (schedule `Enabled`).
- [x] Mettre à jour ce fichier pour refléter une instance unique.
- [x] Supprimer en live le schedule Velero `nextcloud-velero-schedule` et ses
      8 objets `Backup` (2026-11-30).
- [x] Supprimer le namespace `nextcloud` et ses ressources orphanées, y compris
      les 8 PVC (dont `nextcloud-pvc`, 30 Ti) — 2026-11-30.
- [ ] Décider de la rétention de l'archive B2
      `s3://k8s-shared-bucket/postgresql-nextcloud` (ancienne instance). Elle
      est **conservée** pour l'instant ; aucun CR CNPG ne la référence plus.
- [ ] Nettoyer manuellement les enregistrements DNS
      `old-nextcloud.etsmtl.club` / `old-collabora-nextcloud.etsmtl.club` :
      external-dns est `upsert-only` et ne les supprimera pas.
- [ ] Retirer `new-nextcloud.etsmtl.club` du `config.php` de `nextcloud-new`
      (`occ config:system:get trusted_domains`, puis
      `occ config:system:delete trusted_domains <index>`). Le commentaire
      correspondant dans `helm/nextcloud-values.yaml` a déjà été retiré.
- [ ] Vérifier qu'aucune configuration externe ne pointe encore vers
      `old-nextcloud` (CSP `frame-ancestors`, clients de synchronisation).
      Le repo ne contient plus de référence.

### Suivi post-merge (2026-11-30)

Le merge (#854, commit `c7fa647`) a été suivi d'une réconciliation ArgoCD :
`k8s-shared-nextcloud` a disparu, `k8s-shared-velero-backup` est `Synced` sur
`c7fa647` et `k8s-shared-nextcloud-new` reste `Synced / Healthy` (3/3 pods).

ArgoCD a toutefois **orphané** les ressources live de l'ancienne Application
et du schedule Velero (aucun prune automatique) : nettoyage manuel effectué :

```bash
kubectl -n velero delete schedule.velero.io nextcloud-velero-schedule
kubectl -n velero delete backups.velero.io -l velero.io/schedule-name=nextcloud-velero-schedule
kubectl delete ns nextcloud
```

Vérification : plus de schedule ni de backup `nextcloud-velero-schedule-*`,
namespace `nextcloud` supprimé (donc PVC inclus), et les backups de
`nextcloud-new` (Velero 06:35, CNPG 06:40, rclone 06:30) toujours produits.

> **Actions encore externes à GitOps :** DNS `old-nextcloud.*` /
> `old-collabora-nextcloud.*` (external-dns `upsert-only`), retrait de
> l'entrée résiduelle `new-nextcloud.etsmtl.club` du `config.php` sur le PVC de
> `nextcloud-new`, et décision de rétention de l'archive B2
> `postgresql-nextcloud`.

## Index des documents

| Document | Portée | État |
|---|---|---|
| `docs/nextcloud-migration-2026-09/README.md` (ce fichier) | état courant, échéances, index | **courant** |
| `apps/nextcloud-new/restore-runbook/README.md` | restore de l'instance autoritative | **courant** |
| `docs/nextcloud-migration-2026-09/analyse-tiering-ceph-garage.md` | analyse de faisabilité du tiering (2026-09-04) | **historique**, solution non retenue |
| `apps/nextcloud-new/docs/rgw-tiering-runbook.md` | expérimentation de tiering RGW/Garage | **historique / clos** — ne pas appliquer |
| `apps/nextcloud/restore-runbook/README.md` | restore de l'ancienne instance | **supprimé** le 2026-11-29 avec l'ancienne app (consultable dans l'historique Git) |
| `docs/deployment-structure/README.md` | audit de structure des repos (2026-09-30) | instantané daté ; voir sa note de mise à jour |
| `apps/maintenance/README.md` | procédure de maintenance PHP | modèle ; patches actuellement retirés de `nextcloud-new` |
| `apps/distro-mirror/docs/lifecycle-runbook.md` | storage class `GARAGE_COLD` (partagée) | courant |

## Sauvegarde incrémentale des fichiers utilisateurs — validation

Le bucket Garage `nextcloud-data` (10.0.21.50:3900), hors Velero et hors CNPG,
est répliqué chaque nuit vers B2 par le CronJob `nextcloud-data-backup`
(`apps/nextcloud-new/resources/nextcloud-data-backup-cronjob.yaml`, 06:30,
rétention 7 j alignée sur Velero). Le miroir courant est dans
`s3://k8s-shared-bucket/nextcloud-data-backup/`, les versions supprimées ou
remplacées dans `.../nextcloud-data-backup-changes/<date>/`. La configuration
non secrète est dans `resources/nextcloud-data-backup-config.yaml` et les
credentials viennent des secrets déjà présents dans le namespace.

Validation du 2026-11-29 (instance déclarée « new normal ») :

- [x] CronJob actif : `30 6 * * *`, `concurrencyPolicy: Forbid`,
      `activeDeadlineSeconds: 86400`, `startingDeadlineSeconds: 3600` ;
      `ConfigMap nextcloud-data-backup-config` bien appliquée dans
      `nextcloud-new` (endpoint Garage/B2, préfixes, `RETENTION_DAYS=7`).
- [x] Dernier Job `nextcloud-data-backup-29932230` (2026-11-29 06:30 UTC)
      **Complete** en 86 min ; log : `rclone sync exit code: 0 (404 orphelins
      ignores)` puis purge des jeux de changements antérieurs au 2026-11-22.
- [x] Incrémentalité confirmée par le manifeste : `rclone sync` avec
      `--backup-dir .../nextcloud-data-backup-changes/<date>`, donc les objets
      supprimés ou remplacés restent récupérables 7 jours pendant que le miroir
      courant suit la source.
- [x] Velero `nextcloud-new-velero-schedule` (PVC config/apps) et le
      `ScheduledBackup` CNPG (base) ont tous deux produit leur backup du
      2026-11-29 06:35 / 06:40 UTC. Les 6 backups CNPG du 18→23/11 ont échoué
      (plugin barman absent) ; ceux du 24→29/11 sont `completed`.
- [x] Le Job de restauration manuel est
      `apps/nextcloud-new/restore-runbook/restore-job.yaml` (non appliqué par
      ArgoCD), avec un `rclone copy` non destructif.
- [ ] À confirmer en live : présence des préfixes B2 attendus
      (`rclone lsd b2:k8s-shared-bucket/nextcloud-data-backup`) et taille finale
      du miroir après la charge initiale de 15,69 To.

> Trois Jobs précédents ont échoué pendant la copie initiale (le deadline de
> 24 h était insuffisant pour ~50 h de transfert, d'où la PR #811). Le deadline
> reste à 24 h : #811 est fermée, la charge courante étant incrémentale
> (86 min pour le dernier Job).

### Volumes mesurés (2026-11-25, `rclone size --json`)

| Bucket / préfixe | Objets | Octets | Taille |
|---|---:|---:|---:|
| `garage:nextcloud-data` (source) | 737 568 | 15 693 541 384 748 | **15,69 To / 14,27 Tio** |
| `b2:k8s-shared-bucket/nextcloud-data-backup` (miroir) | 303 115 | 6 053 886 311 475 | **6,05 To / 5,51 Tio** |
| `b2:k8s-shared-bucket/nextcloud-data-backup-changes` | 0 | 0 | 0 |

Reste donc ~9,64 To (434 453 objets) à miroir lors de la mesure. Au tarif B2 de
6,95 $ US/To/mois, le stockage complet représente **~109 $ US/mois** (hors
préfixe `changes`, dépendant du churn quotidien) — le cap de 15 $/jour (~450 $/mois)
laisse une marge confortable. Les appels API et l'egress restent gratuits.

Ces chiffres datent de la copie initiale, encore en cours à ce moment-là. Le
Job du 2026-11-29 s'est terminé avec succès : le miroir est désormais censé
être complet ; un `rclone size --json` de contrôle reste à faire en live.
