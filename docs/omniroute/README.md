# OmniRoute sur k8s-shared

Gateway LLM compatible OpenAI exposé sur le VLAN 2206 à
`https://omniroute.etsmtl.club/v1`. Les membres du club pointent leurs outils IA
(Claude Code, Codex, OpenCode, Hermes, Cline…) vers cette URL avec une clé
individuelle ; MarkETS utilise le même endpoint depuis son backend.

## Architecture

```
Outils IA des membres ── clé API ──► https://omniroute.etsmtl.club/v1
                                        │  Service LoadBalancer (MetalLB)
                                        ▼
                                    OmniRoute ──► providers externes
                                        │          └─► hipfire / Qwen4 35B A3B (gfx1201, 32 Go VRAM)
                                        └── Redis
```

OmniRoute est **1 replica** (`strategy: Recreate`) : son état est dans SQLite
sur une PVC CephFS, il ne faut jamais monter `replicas > 1` sur la même PVC.

## Prérequis administrateur (à exécuter une fois)

Le compte GitOps courant ne peut pas lire/modifier les `IPAddressPool` ni poser
de taint sur les nœuds. Ces commandes sont à exécuter avec un compte admin :

```bash
# 1. Réserver le nœud GPU pour les services internes.
kubectl label node k8s-shared-gpu-worker-0 cedille.club/internal-service=omniroute --overwrite
kubectl taint node k8s-shared-gpu-worker-0 cedille.club/internal-service=omniroute:NoSchedule --overwrite

# 2. Vérifier que l'IP est libre sur le VLAN 2206 avant le déploiement.
ping -c 2 10.194.24.51 || echo "IP libre"

# 3. Secrets OmniRoute (à stocker dans Vault, jamais dans Git).
export OMNI_JWT="$(openssl rand -base64 48)"
export OMNI_API_KEY_SECRET="$(openssl rand -hex 32)"
export OMNI_WS="$(openssl rand -base64 32)"
export OMNI_PASSWORD="$(openssl rand -base64 16)"
vault kv put kv/omniroute/default/config \
  JWT_SECRET="$OMNI_JWT" \
  API_KEY_SECRET="$OMNI_API_KEY_SECRET" \
  OMNIROUTE_WS_BRIDGE_SECRET="$OMNI_WS" \
  INITIAL_PASSWORD="$OMNI_PASSWORD"

# 4. Clé utilisée par le backend MarkETS (à générer dans le dashboard après
#    le premier accès, puis mettre dans Vault).
vault kv patch kv/markets/default/config OMNIROUTE_API_KEY="<clé-du-dashboard>"
vault kv patch kv/markets-dev/default/config OMNIROUTE_API_KEY="<clé-du-dashboard-dev>"
```

Les manifestes `system/metallb-extra/ip-pools.yaml` (pool `10.194.24.51/32` +
`L2Advertisement` ciblant le label du nœud) sont appliqués par ArgoCD. Si
ArgoCD n'a pas les droits sur les CRD MetalLB :

```bash
kubectl apply -f system/metallb-extra/ip-pools.yaml
```

## HTTPS

Le gateway est exposé en TLS via le pattern standard de `k8s-shared` :

- `Certificate` cert-manager `omniroute-tls` pour `omniroute.etsmtl.club`, émis par le `ClusterIssuer letsencrypt-etsmtl` (DNS-01 Cloudflare — aucune exposition publique requise pour le challenge) ;
- `HTTPProxy` `omniroute` (`ingressClassName: contour-internal`) qui termine le TLS sur le secret `omniroute-tls` (TLS 1.3 minimum) et route vers le Service `omniroute:20128` ;
- annotation `external-dns.alpha.kubernetes.io/target: "10.194.24.51"` sur le HTTPProxy **et** sur le Service `omniroute-dns` : les instances external-dns sont lancées avec `--ingress-class=contour-external`, donc le HTTPProxy `contour-internal` est ignoré. Le Service (source `service`, non filtrée par ingress-class) porte l'enregistrement A `omniroute.etsmtl.club → 10.194.24.51` et écrase le wildcard `*.etsmtl.club` qui pointe sinon vers le Contour public ;
- Service `contour-omniroute` (LoadBalancer `10.194.24.51`) qui sélectionne les Envoy de `contour-internal`, afin que le port 443 soit le point d'entrée sur le VLAN. Il **doit** être déployé dans le namespace `contour-internal` : un Service ne sélectionne que des pods de son propre namespace (sinon `ENDPOINTS <none>` et `connection refused`). Il est géré par l'Application ArgoCD dédiée `omniroute-contour-lb` (`apps/omniroute-contour-lb/`), car l'Application `omniroute` cible le namespace `omniroute`. kube-proxy route ensuite vers les pods, qui n'ont pas besoin d'être sur le même nœud.

Le pool MetalLB `gpu-2206-ip` (`10.194.24.70-79`) est en `autoAssign: false` : seuls les Services qui demandent explicitement `metallb.io/address-pool: gpu-2206-ip` en bénéficient. Les Services internes préexistants (`contour-internal-envoy`, `chatwoot`) sont assignés au pool dédié `internal-lb-ip` (`10.194.24.80-89`, limité à leurs namespaces par `serviceAllocation`) afin de libérer `.70-79` pour les GPU.

`NEXT_PUBLIC_BASE_URL` d'OmniRoute est positionné à `https://omniroute.etsmtl.club` pour que les liens générés par le dashboard soient corrects.

## Configuration des outils membres

Clé obtenue dans le dashboard OmniRoute (Settings → API Keys), jamais partagée.

```bash
# Claude Code / Codex / OpenCode / Cline — variables standards
export OPENAI_BASE_URL=https://omniroute.etsmtl.club/v1
export OPENAI_API_KEY=<clé-personnelle>
```

Hermes Agent (`~/.hermes/config.yaml`) :

```yaml
model:
  provider: custom
  base_url: https://omniroute.etsmtl.club/v1
  default: <model-id>
```

Le plugin communautaire `omniroute` peut remplacer le endpoint custom pour la
découverte dynamique du catalogue. Limite connue : les modèles « combo »
d'OmniRoute peuvent faire bloquer Hermes (issue
`NousResearch/hermes-agent#89348`).

## Modèles

Le moteur local est **hipfire** (Rust/HIP natif AMD, kernels précompilés pour
gfx1201), pas Ollama : le format `mq4-xts` de Qwen4 n'est pas un GGUF. Il est
enregistré dans OmniRoute comme provider OpenAI-compatible
`http://hipfire:11435/v1` avec le préfixe `hipfire`. Le modèle actuel est
`qwen4:35b-a3b-mq4-xts` (~42,4 Go, experts calibrés GPTQ), téléchargé par
l'initContainer dans `/var/lib/hipfire` sur le GPU worker, puis préchargé par
`serve`. Les fichiers de l'ancien `qwen3.8:27b-mq4-xts` (~17,4 Go) restent sur
le disque pour permettre un retour arrière.

Le dashboard d'OmniRoute doit enregistrer ce provider avec un coût de 0 et la
stratégie `costPriority` pour privilégier le local ; les providers externes
servent de fallback. Le modèle exposé aux clients est
`hipfire/qwen4:35b-a3b-mq4-xts`.

⚠️ Les modèles de la famille Qwen peuvent raisonner par défaut. Pour une
sortie JSON fiable, le client doit envoyer
`chat_template_kwargs: {"enable_thinking": false}` ou prévoir un `max_tokens`
plus large : le budget inclut le span ` thinking`.

## Contexte RAG (RAGFlow)

Un déploiement RAGFlow complémentaire est disponible dans le namespace
`ragflow` et exposé sur `https://rag.etsmtl.club`. Il ingère des documents,
utilise lui aussi le Qwen4 35B A3B local (hipfire) comme LLM et expose un
serveur MCP sur `https://rag.etsmtl.club/api/v1/mcp`.

OmniRoute 3.8 étant un serveur MCP (et non un client), il ne consomme pas ce
serveur : les agents configurent les deux endpoints côté client — OmniRoute
pour le LLM, RAGFlow pour la récupération de contexte. Voir
[`docs/ragflow/README.md`](../ragflow/README.md) pour le déploiement, les clés
API et les configurations Claude Code / OpenCode / Codex / Cline.

## Validation

```bash
kubectl get svc -n contour-internal contour-omniroute  # EXTERNAL-IP = 10.194.24.51
curl https://omniroute.etsmtl.club/healthz
curl -H "Authorization: Bearer <clé>" https://omniroute.etsmtl.club/v1/models
curl -H "Authorization: Bearer <clé>" \
     -H 'Content-Type: application/json' \
     -d '{"model":"hipfire/qwen4:35b-a3b-mq4-xts","messages":[{"role":"user","content":"bonjour"}],"chat_template_kwargs":{"enable_thinking":false}}' \
     https://omniroute.etsmtl.club/v1/chat/completions
```

## Migration Qwen4 35B A3B (beta)

Le commit beta `c2d2e143512b984a86a5a89358d7a6726e2377a2` de hipfire n'est pas
encore publié comme release : l'image doit être construite et poussée vers
GHCR avant de synchroniser Argo CD.

```bash
git clone --branch beta https://github.com/warpfront/hipfire && cd hipfire
git checkout c2d2e143512b984a86a5a89358d7a6726e2377a2
docker build -f Containerfile --target full \
  --build-arg HIPFIRE_GPU_ARCHES=gfx1201 \
  --build-arg HIPFIRE_REVISION="$(git rev-parse HEAD)" \
  -t ghcr.io/clubcedille/hipfire:beta-c2d2e14 .
docker push ghcr.io/clubcedille/hipfire:beta-c2d2e14
```

1. **Accès à l'image** : rendre le package GHCR
   `ghcr.io/clubcedille/hipfire` public ou s'assurer que le secret
   `ghcr-clubcedille-secret` (distribué par Kyverno dans `omniroute`) est à jour.
   Le StatefulSet le déclare explicitement dans `imagePullSecrets`.
2. **Espace disque** : vérifier qu'il reste au moins **45 Go** libres dans
   `/var/lib/hipfire` (le nouveau modèle fait 42,4 Go et l'ancien 27B reste sur
   disque pour le rollback) :
   ```bash
   kubectl exec -n omniroute hipfire-0 -- df -BG /home/hipfire/.hipfire/models
   ```
3. **Baseline 27B** : avant d'appliquer, vérifier que le modèle courant répond
   et conserver le résultat :
   ```bash
   curl -s http://hipfire.omniroute.svc.cluster.local:11435/v1/models
   curl -s http://hipfire.omniroute.svc.cluster.local:11435/v1/chat/completions \
     -H 'Content-Type: application/json' \
     -d '{"model":"qwen3.8:27b-mq4-xts","messages":[{"role":"user","content":"bonjour"}],"max_tokens":32}'
   ```
4. **Déploiement de test** : appliquer la branche de migration (ou `git apply`
   du patch) puis pointer temporairement l'Application Argo CD `omniroute` vers
   cette branche via `spec.source.targetRevision`. Vérifier le pod `hipfire`
   (init `pull` puis `serve` prêt), `/v1/models` et une génération avec
   `qwen4:35b-a3b-mq4-xts`. Ne fusionner qu'après validation.
5. **Providers** : mettre à jour le modèle dans les deux consommateurs :
   - **OmniRoute** : dashboard → provider `hipfire`
     (`http://hipfire:11435/v1`) → remplacer/ajouter le modèle
     `qwen4:35b-a3b-mq4-xts` et l'utiliser dans les routes/combos exposés sous
     `hipfire/qwen4:35b-a3b-mq4-xts`.
   - **RAGFlow** : mettre à jour l'instance `hipfire` et le défaut tenant
     (`llm_id=qwen4:35b-a3b-mq4-xts@hipfire@OpenAI-API-Compatible`), voir
     [`docs/ragflow/README.md`](../ragflow/README.md).
6. **Rollback** : repointe Argo CD vers `HEAD` (ou annule le commit) et remet
   les providers sur `qwen3.8:27b-mq4-xts` ; les fichiers du 27B restent dans
   `/var/lib/hipfire`.

## Exploitation

- Sauvegarde Velero de la PVC `data` du StatefulSet `omniroute` (contient la DB
  SQLite, les clés et la configuration des providers).
- Rotation des clés membre : dashboard OmniRoute → Settings → API Keys.
- Les secrets Vault sont rafraîchis toutes les heures par le contrôleur
  `VaultSecret`.
