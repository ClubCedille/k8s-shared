# OmniRoute sur k8s-shared

Gateway LLM compatible OpenAI exposé sur le VLAN 2206 à
`http://10.194.24.51:20128/v1`. Les membres du club pointent leurs outils IA
(Claude Code, Codex, OpenCode, Hermes, Cline…) vers cette URL avec une clé
individuelle ; MarkETS utilise le même endpoint depuis son backend.

## Architecture

```
Outils IA des membres ── clé API ──► 10.194.24.51:20128/v1
                                        │  Service LoadBalancer (MetalLB)
                                        ▼
                                    OmniRoute ──► providers externes
                                        │          └─► hipfire / Qwen3.8 27B (gfx1201, 32 Go VRAM)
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

## Configuration des outils membres

Clé obtenue dans le dashboard OmniRoute (Settings → API Keys), jamais partagée.

```bash
# Claude Code / Codex / OpenCode / Cline — variables standards
export OPENAI_BASE_URL=http://10.194.24.51:20128/v1
export OPENAI_API_KEY=<clé-personnelle>
```

Hermes Agent (`~/.hermes/config.yaml`) :

```yaml
model:
  provider: custom
  base_url: http://10.194.24.51:20128/v1
  default: <model-id>
```

Le plugin communautaire `omniroute` peut remplacer le endpoint custom pour la
découverte dynamique du catalogue. Limite connue : les modèles « combo »
d'OmniRoute peuvent faire bloquer Hermes (issue
`NousResearch/hermes-agent#89348`).

## Modèles

Le moteur local est **hipfire** (Rust/HIP natif AMD, kernels précompilés pour
gfx1201), pas Ollama : le format `mq4-xts` de Qwen3.8 n'est pas un GGUF. Il est
enregistré dans OmniRoute comme provider OpenAI-compatible
`http://hipfire:11435/v1` avec le préfixe `hipfire`. Le modèle initial est
`qwen3.8:27b-mq4-xts` (~17,4 Go avec sidecars), téléchargé par l'initContainer
dans `/var/lib/hipfire` sur le GPU worker, puis préchargé par `serve`.

Le dashboard d'OmniRoute doit enregistrer ce provider avec un coût de 0 et la
stratégie `costPriority` pour privilégier le local ; les providers externes
servent de fallback. Le modèle exposé aux clients est
`hipfire/qwen3.8:27b-mq4-xts`.

⚠️ Qwen3.8 raisonne par défaut (`medium`). Pour une sortie JSON fiable, le
client doit envoyer `chat_template_kwargs: {"enable_thinking": false}` ou
prévoir un `max_tokens` plus large : le budget inclut le span `<think>`.

## Validation

```bash
kubectl get svc -n omniroute                         # EXTERNAL-IP = 10.194.24.51
curl http://10.194.24.51:20128/healthz
curl -H "Authorization: Bearer <clé>" http://10.194.24.51:20128/v1/models
curl -H "Authorization: Bearer <clé>" \
     -H 'Content-Type: application/json' \
     -d '{"model":"hipfire/qwen3.8:27b-mq4-xts","messages":[{"role":"user","content":"bonjour"}],"chat_template_kwargs":{"enable_thinking":false}}' \
     http://10.194.24.51:20128/v1/chat/completions
```

## Exploitation

- Sauvegarde Velero de la PVC `data` du StatefulSet `omniroute` (contient la DB
  SQLite, les clés et la configuration des providers).
- Rotation des clés membre : dashboard OmniRoute → Settings → API Keys.
- Les secrets Vault sont rafraîchis toutes les heures par le contrôleur
  `VaultSecret`.
