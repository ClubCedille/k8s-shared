# Runbook — retirer les `subPath` du PVC CephFS partagé (`nextcloud-new`)

## Pourquoi

Le chart `nextcloud 9.4.5` monte le PVC `nextcloud-pvc` (**CephFS RWX**) 7 fois avec
`subPath` (`root`, `html`, `data`, `config`, `custom_apps`, `tmp`, `themes`) dans le
Deployment **et** le CronJob. Ces bind-mounts sont préparés par le kubelet au moment
où il crée le conteneur. Si la session CephFS d'un nœud devient invalide
(`lstat .../globalmount: permission denied`), le conteneur reste bloqué en
`CreateContainerConfigError` : le kubelet réessaie sur place, le scheduler ne
déplace pas le pod, et le ReplicaSet ne le remplace pas.

**État cible** : le PVC est monté **une seule fois**, sans `subPath`, sur
`/var/www/html`. Les seuls `subPath` restants portent sur des ConfigMaps
(`nextcloud-config`, `nextcloud-phpconfig`, `job-files`), qui sont des volumes
locaux au kubelet et n'ont pas ce mode de défaillance.

> ⚠️ Ce changement nécessite une **migration du contenu du PVC** : le code
> Nextcloud vit actuellement dans le sous-répertoire `html/`, alors qu'il devra
> être à la racine du volume. **Ne pas appliquer le patch Git sans la migration.**
> Prototype : branche `prototype/no-cephfs-subpath`.

---

## 0. Pré-requis et précautions

- Fenêtre de maintenance : l'application sera arrêtée quelques minutes.
- Vérifier qu'un backup récent existe (Velero `nextcloud-velero-schedule` et/ou
  miroir B2 `nextcloud-data-backup`). Le job de backup a eu des `OOMKilled` :
  s'assurer qu'un `Complete` récent est présent avant de continuer.
- Accès `kubectl` sur le contexte `cedille-k8s-shared`.
- Vérifier l'état de départ :

```bash
kubectl -n nextcloud-new get deploy,cronjob,pods -o wide
kubectl -n nextcloud-new get pvc nextcloud-pvc
kubectl -n argocd get application k8s-shared-nextcloud-new -o jsonpath='{.spec.syncPolicy}{"\n"}'
```

---

## 1. Suspendre ArgoCD (sinon il annule le scale-down)

Sauvegarder la valeur initiale (elle est réutilisée à l'étape 6) :

```bash
kubectl -n argocd get application k8s-shared-nextcloud-new \
  -o jsonpath='{.spec.syncPolicy.automated}{"\n"}'
# attendu: {"prune":true,"selfHeal":true}
```

Puis retirer l'auto-sync :

```bash
kubectl -n argocd patch application k8s-shared-nextcloud-new --type=json \
  -p='[{"op":"remove","path":"/spec/syncPolicy/automated"}]'
```

---

## 2. Arrêter l'application et les tâches de fond

```bash
kubectl -n nextcloud-new scale deploy/nextcloud --replicas=0
kubectl -n nextcloud-new patch cronjob nextcloud-cron \
  -p '{"spec":{"suspend":true}}'
kubectl -n nextcloud-new patch cronjob enable-maintenance \
  -p '{"spec":{"suspend":true}}'
kubectl -n nextcloud-new patch cronjob disable-maintenance \
  -p '{"spec":{"suspend":true}}'

# vérifier qu'il ne reste aucun pod nextcloud (hors completed)
kubectl -n nextcloud-new get pods | grep -E 'nextcloud-[0-9a-f]{10}-' || echo "OK: aucun pod"
```

---

## 3. Migrer le contenu du PVC

Créer un pod jetable qui monte le PVC **à la racine**, sans `subPath`, sur un
nœud sain. Il tourne en `www-data` (uid/gid 33), ce qui satisfait la PodSecurity
`restricted` et permet d'écrire dans le volume (`root:33`, `2775`).

```bash
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: nc-migrate-layout
  namespace: nextcloud-new
spec:
  nodeName: k8s-shared-worker-1
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 33
    runAsGroup: 33
    fsGroup: 33
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: migrate
      image: alpine:3.20
      command: ["sleep", "3600"]
      securityContext:
        allowPrivilegeEscalation: false
        capabilities:
          drop: ["ALL"]
      volumeMounts:
        - name: vol
          mountPath: /vol
  volumes:
    - name: vol
      persistentVolumeClaim:
        claimName: nextcloud-pvc
EOF
```

Puis exécuter la migration **dans le pod** :

```sh
cat > /tmp/migrate.sh <<'SCRIPT'
#!/bin/sh
set -eu
cd /vol

echo "=== Etat avant ==="
ls -ld /vol/html /vol/config /vol/data /vol/custom_apps /vol/themes /vol/tmp

# Les dossiers ci-dessous sont des points de montage subPath : ils doivent
# etre vides dans html/, sinon on risque d'ecraser des donnees reelles.
for d in config custom_apps data themes; do
  if [ -n "$(ls -A "/vol/html/$d" 2>/dev/null)" ]; then
    echo "ERREUR: /vol/html/$d n'est pas vide — abandon" >&2
    exit 1
  fi
  rmdir "/vol/html/$d"
done

# Déplacer tout le code (y compris .htaccess / .user.ini) vers la racine.
for f in /vol/html/* /vol/html/.[!.]* /vol/html/..?*; do
  [ -e "$f" ] || continue
  mv -- "$f" /vol/
done
rmdir /vol/html

echo "=== Verifications ==="
test -f /vol/version.php
test -f /vol/config/config.php
test -d /vol/data
test -d /vol/custom_apps
test ! -e /vol/html
ls -la /vol | head -40
SCRIPT
kubectl -n nextcloud-new cp /tmp/migrate.sh nc-migrate-layout:/tmp/migrate.sh
kubectl -n nextcloud-new exec nc-migrate-layout -- sh /tmp/migrate.sh
```

Nettoyage du pod jetable :

```bash
kubectl -n nextcloud-new delete pod nc-migrate-layout
```

---

## 4. Appliquer le prototype

Une fois la migration terminée, merger `prototype/no-cephfs-subpath` dans `main`
(PR). Le patch Kustomize retire les 7 mounts `nextcloud-main` du Deployment **et**
du CronJob, et ajoute le montage unique `/var/www/html`. Les valeurs Helm ajoutent
un `emptyDir` `nc-tmp` monté sur `/var/www/tmp` pour remplacer l'ancien `subPath`.

Si vous voulez forcer la main avant le merge :

```bash
# le patch est dans apps/nextcloud-new/patches/, reference par kustomization.yaml
kubectl -n argocd patch application k8s-shared-nextcloud-new \
  -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
```

---

## 5. Vérifications

```bash
# 3/3 disponible
kubectl -n nextcloud-new get deploy nextcloud

# plus aucun subPath sur nextcloud-main
kubectl -n nextcloud-new get deploy nextcloud -o json | \
  jq -r '.spec.template.spec.containers[0].volumeMounts[] | select(.name=="nextcloud-main")'
# attendu: {"mountPath":"/var/www/html","name":"nextcloud-main"}

kubectl -n nextcloud-new get cronjob nextcloud-cron -o json | \
  jq -r '.spec.jobTemplate.spec.template.spec.containers[0].volumeMounts[] | select(.name=="nextcloud-main")'

# réponse applicative
kubectl -n nextcloud-new run status-check --rm -it --image=curlimages/curl:8.10.1 -- \
  sh -c 'curl -sS -H "Host: nextcloud.etsmtl.club" http://nextcloud.nextcloud-new.svc.cluster.local:8080/status.php'
# attendu: "installed":true, "maintenance":false

# occ voit bien le code et la config
kubectl -n nextcloud-new exec deploy/nextcloud -- php /var/www/html/occ status
```

Réactiver ensuite les CronJobs suspendus à l'étape 2 :

```bash
for cj in nextcloud-cron enable-maintenance disable-maintenance; do
  kubectl -n nextcloud-new patch cronjob "$cj" -p '{"spec":{"suspend":false}}'
done
```

---

## 6. Rollback

1. Restaurer les manifestations Git précédentes (revert du commit / de la PR).
2. Arrêter à nouveau l'application (étapes 1 et 2).
3. Recréer l'arborescence dans le pod de migration :

```sh
set -eu
mkdir -p /vol/html
for f in /vol/* /vol/.[!.]* /vol/..?*; do
  b=$(basename "$f")
  case "$b" in
    html|config|data|custom_apps|themes|tmp|root) continue ;;
  esac
  [ -e "$f" ] || continue
  mv -- "$f" /vol/html/
done
mkdir -p /vol/html/config /vol/html/custom_apps /vol/html/data /vol/html/themes
ls -la /vol/html | head -20
```

4. Rétablir l'auto-sync ArgoCD et les CronJobs, puis vérifier le `status.php`.

---

## Points d'attention

- Après un **upgrade du chart Helm**, revérifier l'ordre des `volumeMounts` :
  les patchs JSON6902 retirent les indices `0..6`. Si le chart ajoute un mount
  avant ceux du PVC, ajuster les indices (ou remplacer par un patch strategic
  avec `$patch: delete`).
- Le dossier `/vol/root` n'est plus utilisé ; le conserver pour le rollback.
- Le lock de sync initial (`nextcloud-init-sync.lock`) est déplacé à la racine
  avec le code : le premier démarrage ne devrait pas relancer le rsync initial.
