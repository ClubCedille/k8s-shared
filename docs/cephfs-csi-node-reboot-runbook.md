# Runbook — redémarrage des nœuds affectés par le problème de montage CephFS CSI

## Contexte

Le cluster a connu une panne systémique des pods utilisant des PVC `cephfs` :

```
failed to generate container spec: failed to apply OCI options:
failed to stat "/var/lib/kubelet/pods/<uid>/volumes/kubernetes.io~csi/<pvc>/mount":
stat .../mount: permission denied
```

Le nodeplugin `rook-ceph.cephfs.csi.ceph.com` journalise massivement
`stat failed ... permission denied` sur la plupart des workers. Le redémarrage
d'un nœud a supprimé les erreurs sur ce nœud (passé de 76 à 0 erreurs / 24 h),
et un service adossé à un PVC CephFS redémarré sur ce nœud est repassé `Ready`
sans erreur. **La procédure ci-dessous est donc validée sur worker-3.**

> ⚠️ La cause de fond n'est pas encore identifiée. Ce runbook est un
> contournement, pas un correctif durable. À compléter quand la cause sera
> trouvée (probablement un état local des répertoires de montage kubelet).

## État avant intervention (28 nov 2026)

| Nœud | Erreurs / 5 min | Erreurs / 24 h | Action |
|---|---:|---:|---|
| worker-5 | 2846 | 6041 | **à traiter en priorité** |
| worker-0 | 8 | 207 | à traiter |
| worker-4 | 6 | 63 | à traiter |
| worker-2 | 0 | 53 | réévaluer après les 3 ci-dessus |
| worker-6 | 0 | 40 | réévaluer après les 3 ci-dessus |
| worker-7 | 0 | 22 | réévaluer après les 3 ci-dessus |
| worker-1 | 0 | 0 | sain — **ne pas toucher** |
| worker-3 | 0 | 0 | réparé par reboot — **ne pas toucher** |

worker-1 sert de « refuge » : les pods supprimés y sont reschedulés. Il faut
surveiller sa charge (165 pods, ~28 % CPU / 33 % RAM) et ne pas en abuser.

## Procédure — à répéter **un nœud à la fois**

Remplacer `<NODE>` par le nœud cible et `<IP>` par son InternalIP.

### 1. Cordonner

```sh
kubectl cordon <NODE>
```

### 2. Drainer (timeout 180 s)

```sh
kubectl drain <NODE> --ignore-daemonsets --delete-emptydir-data --timeout=180s
```

Le drain peut échouer sur des pods protégés par un PDB. C'est attendu.

### 3. Supprimer les restes non-DaemonSet

```sh
kubectl get pods -A \
  -o custom-columns='NS:.metadata.namespace,POD:.metadata.name,NODE:.spec.nodeName,OWNER:.metadata.ownerReferences[0].kind' \
  --no-headers | grep '<NODE>' | grep -v 'DaemonSet' | while read ns pod node owner; do
    kubectl delete pod -n "$ns" "$pod" --grace-period=0 --force
  done
```

Les pods DaemonSet restants sont normaux : ils seront tués par le reboot et
relancés sur les autres nœuds.

### 4. Redémarrer le nœud

```sh
IP=$(kubectl get node <NODE> -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
talosctl reboot -n "$IP" --talosconfig ~/.talos/config
```

La commande attend la fin de la séquence de boot (`post check passed`).

### 5. Vérifier

```sh
# Nœud Ready, toujours cordonné
kubectl get node <NODE> -o custom-columns='N:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,UNSCHED:.spec.unschedulable'

# Nodeplugins CephFS / RBD Running
kubectl get pods -n rook-ceph --no-headers | grep '<NODE>' | grep nodeplugin

# Erreurs CSI à zéro sur les 5 dernières minutes
NP=$(kubectl get pods -n rook-ceph --no-headers | grep 'cephfs.csi.ceph.com-nodeplugin' \
     | while read p r a rest; do
         [ "$(kubectl get pod -n rook-ceph "$p" -o jsonpath='{.spec.nodeName}')" = "<NODE>" ] && echo "$p"
       done | head -1)
kubectl logs -n rook-ceph "$NP" -c csi-cephfsplugin --since=5m 2>&1 \
  | grep -ciE 'permission denied|stat failed'
```

### 6. Test de fumée (optionnel mais recommandé)

Épingler brièvement un service adossé à un PVC `cephfs` sur le nœud, le
redémarrer, vérifier qu'il passe `1/1 Ready`, puis retirer l'épinglage :

```sh
kubectl patch deploy grafana -n comets-data --type=strategic \
  -p '{"spec":{"template":{"spec":{"nodeName":"<NODE>"}}}}'
kubectl delete pod -n comets-data -l app.kubernetes.io/name=grafana

kubectl get pods -n comets-data -l app.kubernetes.io/name=grafana -w   # attendre 1/1 Ready

kubectl patch deploy grafana -n comets-data --type=strategic \
  -p '{"spec":{"template":{"spec":{"nodeName":null}}}}'
```

### 7. Lever le cordon

```sh
kubectl uncordon <NODE>
```

### 8. Attendre la stabilité avant le nœud suivant

Vérifier que l'alerte `container-create-error` (PR #833) ne se déclenche pas et
que la charge de worker-1 reste raisonnable avant de passer au nœud suivant.

## Ordre d'exécution recommandé

1. **worker-5** (erreurs massives et actives)
2. **worker-0**
3. **worker-4**
4. Réévaluer worker-2, worker-6, worker-7 (0 erreur récente) — reboot seulement
   si les erreurs reprennent.

## Bilan d'exécution (28 nov 2026)

| Nœud | Action | Erreurs CSI après reboot | Statut |
|---|---|---:|---|
| worker-3 | rebooté (test initial) | 0 / 5 min | uncordonné |
| worker-5 | rebooté | 0 / 5 min | uncordonné |
| worker-0 | rebooté | 0 / 5 min | uncordonné |
| worker-4 | rebooté | 0 / 5 min | uncordonné |
| worker-2 / 6 / 7 | non rebootés | 0 / 5 min (historique 22-53 / 24 h) | laissés en service |
| worker-1 | intact (sain) | 0 | refuge des pods reschedulés |

Bilan cluster : 0 pod en `CreateContainerError` (85 au départ), 14 deployments
indisponibles (35 au départ), `auth.etsmtl.club` rétabli (les replicas
`authentik-server` étaient en `CreateContainerError` sur `authentik-branding-pvc`).

La PR #833 (alertes Grafana corrigées + nouvelle alerte `container-create-error`)
a été approuvée, mergée et syncée par ArgoCD.

## Points d'attention

- Ne jamais traiter deux nœuds en parallèle.
- Les DB CNPG sont souvent bloquées par leur PDB : la suppression forcée est
  sans danger car ce sont des réplicas, mais vérifier que chaque cluster
  `postgresql.cnpg.io` garde au moins un instance `Running`.
- Le cordon survit au reboot ; le lever explicitement à la fin.
- `talosctl` passe par l'endpoint Omni et peut être lent.
- Après chaque reboot, confirmer que le nodeplugin CephFS du nœud repasse bien
  à 0 erreur : c'est le critère de succès.
