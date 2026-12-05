# RAGFlow sur k8s-shared

Moteur RAG open-source (v1.0.0, backend Go) déployé dans le namespace `ragflow`
et exposé publiquement sur `https://rag.etsmtl.club` via le Contour public
(LoadBalancer MetalLB partagé `142.137.247.75`).

RAGFlow joue deux rôles :

1. il ingère les documents (PDF, DOCX, HTML, …) avec DeepDoc et construit un
   index vectoriel dans **Infinity** ;
2. il utilise **Qwen3.8 27B** servi localement par hipfire comme LLM, et expose
   un endpoint **MCP** permettant aux outils IA des membres de récupérer du
   contexte avant d'envoyer leur requête à OmniRoute.

```
Outils IA (Claude Code / OpenCode / Codex / Cline)
   ├── LLM  ──► https://omniroute.etsmtl.club/v1 ──► hipfire / Qwen3.8 (namespace omniroute)
   └── RAG  ──► https://rag.etsmtl.club/api/v1/mcp ──► RAGFlow ──► Infinity + MySQL + MinIO
                                                          ├── TEI CPU (Qwen3-Embedding-0.6B)
                                                          └── hipfire (LLM local, pour l'ingestion)
```

> OmniRoute 3.8 est un **serveur** MCP, pas un client MCP : il ne sait pas
> consommer le serveur MCP de RAGFlow. Les agents doivent donc configurer les
> deux endpoints (voir [Configuration des agents](#configuration-des-agents)).

## Composants

| Composant | Image | Rôle | Stockage |
|---|---|---|---|
| `ragflow` | `infiniflow/ragflow:v1.0.0` | UI + API (9380) + admin (9381), nginx en frontal sur le port 80 | logs en `emptyDir` |
| `ragflow-mysql` | `mysql:8.0.40` | Métadonnées (`rag_flow`) | PVC ceph-rbd 20 Gi |
| `ragflow-infinity` | `infiniflow/infinity:v0.7.5-x64-v3` | Moteur de documents / recherche vectorielle | PVC ceph-rbd 50 Gi |
| `ragflow-minio` | `pgsty/silo:RELEASE.2026-08-06T00-00-00Z` | Stockage objet des fichiers sources | PVC ceph-rbd 50 Gi |
| `ragflow-nats` | `nats:2.14.2` | File de tâches (JetStream) | PVC ceph-rbd 10 Gi |
| `ragflow-kvrocks` | `apache/kvrocks:2.16.0` | Cache/queue Redis-compatible | PVC ceph-rbd 10 Gi |
| `ragflow-tei` | `infiniflow/text-embeddings-inference:cpu-1.8` | Embedding `Qwen/Qwen3-Embedding-0.6B` | — |

Toutes les PVC sont en **ceph-rbd** (RWO, `strategy: Recreate`) : les bases de
données ne doivent pas utiliser CephFS.

### Pourquoi MySQL et pas PostgreSQL / CNPG

RAGFlow v1.0.0 est écrit en Go ; `internal/server/config/database_config.go`
n'accepte comme `DB_TYPE` que `mysql`, `oceanbase` et `vastbase` (la section
`postgres:` du template est commentée). `DB_TYPE=postgres` fait échouer le
démarrage. Le déploiement utilise donc un MySQL 8.0 dédié.

### Pourquoi l'embedding est séparé

Qwen3.8 est un modèle de génération : hipfire n'expose `/v1/embeddings` que pour
des checkpoints dédiés (`embeddinggemma-2`, non `pull`-able, à quantifier à la
main). L'embedding est donc assuré par TEI sur CPU avec
`Qwen/Qwen3-Embedding-0.6B` (multilingue, bon français). TEI alloue ~25 Go de
RAM avec `max-batch-tokens=16384` : le pod demande **28 Go** et doit être placé
sur un worker avec au moins 32 Go de mémoire allouable.

### Nœud dédié à l'embedding

Un nœud TalOS dédié a été ajouté au cluster sur `pve07` (VM `1009018`,
`k8s-shared-embedding-worker-0`, 32 cœurs `host`, 128 Go de RAM, disque RBD
250 Go, une seule NIC en VLAN 1009 / `10.5.9.0/24`, IP DHCP `10.5.9.34`). Il est
enregistré dans Omni avec les labels `role=worker` et
`cluster-candidate=k8s-shared`, via le preset d'image `k8s-shared-embedding`
(Talos 1.13.11).

Le nœud porte le label `cedille.club/ragflow-embedding=dedicated` et le taint
`cedille.club/ragflow-embedding=dedicated:NoSchedule` : seul le pod TEI, qui a le
`nodeSelector` et la `toleration` correspondants, peut y être schedulé.

> Le nom Kubernetes du nœud reste `talos-vii-4j4` (nom attribué par Talos au
> premier démarrage). Le compte utilisé n'avait pas les droits d'écriture sur les
> patches de configuration Omni pour changer l'hostname. Le placement ne dépend
> pas du nom mais du label dédié. Si un compte admin renomme le nœud, mettre à
> jour cette documentation et le `nodeSelector` si nécessaire.

Les variables `COMPOSE_PROFILES`, `TEI_MODEL` et `TEI_BASE_URL` sont aussi
positionnées sur le conteneur RAGFlow : sans cela, le raccourci Builtin/TEI ne
se déclenche pas et `PATCH /models/default` échoue silencieusement.

## Prérequis administrateur (une fois)

```bash
# Secrets dans Vault, jamais dans Git.
export RAG_MYSQL="$(openssl rand -hex 32)"
export RAG_MINIO="$(openssl rand -hex 32)"
export RAG_REDIS="$(openssl rand -hex 32)"
export RAG_ADMIN="$(openssl rand -base64 24)"
vault kv put kv/ragflow/default/config \
  MYSQL_PASSWORD="$RAG_MYSQL" \
  MINIO_PASSWORD="$RAG_MINIO" \
  REDIS_PASSWORD="$RAG_REDIS" \
  ADMIN_DEFAULT_PASSWORD="$RAG_ADMIN"

# Vérifier que le DNS public n'a pas déjà un record rag.etsmtl.club conflictuel.
dig +short rag.etsmtl.club
```

L'Application ArgoCD `ragflow` (sync-wave 4, après `omniroute` en wave 3) crée
le namespace et déploie `apps/ragflow/prod`. Le HTTPProxy sans
`ingressClassName` est pris en charge par `contour-external` ; external-dns
publie l'enregistrement A `rag.etsmtl.club → 142.137.247.75` via le cluster
secret Argocd annoté `etsmtl.club/external-ip`.

⚠️ `apps/omniroute/base/networkpolicy.yaml` a été étendu pour autoriser les pods
`app: ragflow` du namespace `ragflow` à joindre hipfire sur le port 11435. Sans
cette règle, RAGFlow ne peut pas utiliser le LLM local.

## Configuration initiale dans l'UI

1. Ouvrir `https://rag.etsmtl.club` et se connecter avec
   `admin@ragflow.io` / le mot de passe `ADMIN_DEFAULT_PASSWORD` de Vault.
   L'inscription publique est désactivée (`REGISTER_ENABLED=0`).
2. **Paramètres utilisateur → Fournisseurs de modèles** :
   - ajouter `OpenAI-API-Compatible`, Base URL
     `http://hipfire.omniroute.svc.cluster.local:11435/v1`, clé API vide ;
   - ajouter le modèle `qwen3.8:27b-mq4-xts` de type *Chat*, vérifier, enregistrer,
     puis le définir comme modèle par défaut.
3. **Embedding** : le modèle `Qwen/Qwen3-Embedding-0.6B` du provider *Builtin*
   est déjà sélectionné via les variables d'environnement ; le vérifier dans
   l'UI et l'enregistrer comme embedding par défaut.
4. Créer un dataset, choisir le chunking (template `General` pour commencer),
   puis importer les documents. Le rerank est volontairement différé.
5. **Avatar → API** : générer une clé API par membre. Elle sert à la fois à
   l'API HTTP et au serveur MCP.

> Qwen3.8 raisonne par défaut (`medium`). Pour une sortie JSON fiable lors de
> l'ingestion, prévoir `chat_template_kwargs: {"enable_thinking": false}` ou un
> `max_tokens` plus large (le budget inclut le span `<think>`).

## Configuration des agents

RAGFlow v1.0 expose un serveur MCP **Streamable HTTP** sur
`POST https://rag.etsmtl.club/api/v1/mcp` (le nginx de l'image route `/api/v1`
vers l'API Go sur 9380). Chaque requête doit porter
`Authorization: Bearer <clé-API-RAGFlow>`. Les outils disponibles sont
`ragflow_retrieval`, `ragflow_list_datasets` et `ragflow_list_chats`.

```bash
# Claude Code
claude mcp add --transport http ragflow https://rag.etsmtl.club/api/v1/mcp \
  --header "Authorization: Bearer $RAGFLOW_API_KEY" --scope user
```

```jsonc
// .mcp.json (Claude Code)
{
  "mcpServers": {
    "ragflow": {
      "type": "http",
      "url": "https://rag.etsmtl.club/api/v1/mcp",
      "headers": { "Authorization": "Bearer ${RAGFLOW_API_KEY}" }
    }
  }
}
```

```jsonc
// opencode.jsonc (OpenCode V2)
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "ragflow": {
        "type": "remote",
        "url": "https://rag.etsmtl.club/api/v1/mcp",
        "oauth": false,
        "headers": { "Authorization": "Bearer {env:RAGFLOW_API_KEY}" },
        "codemode": false
      }
    }
  }
}
```

```toml
# ~/.codex/config.toml (Codex CLI)
[mcp_servers.ragflow]
url = "https://rag.etsmtl.club/api/v1/mcp"
bearer_token_env_var = "RAGFLOW_API_KEY"
tool_timeout_sec = 60
```

Cline : ajouter la même URL et le même header dans ses réglages MCP.

L'endpoint OmniRoute reste inchangé (`OPENAI_BASE_URL=https://omniroute.etsmtl.club/v1`) :
les agents utilisent RAGFlow comme outil de récupération et OmniRoute comme
gateway LLM.

## Validation

```bash
curl -f https://rag.etsmtl.club/api/v1/system/healthz
curl -H "Authorization: Bearer <clé>" https://rag.etsmtl.club/api/v1/datasets

# Retrieval direct (utile pour vérifier un dataset)
curl -H "Authorization: Bearer <clé>" -H 'Content-Type: application/json' \
  -d '{"question":"Quelle est la politique de congés ?","dataset_ids":["<id>"],"page_size":5}' \
  https://rag.etsmtl.club/api/v1/retrieval
```

## Exploitation

- **Sauvegardes Velero** : PVC `data` de `ragflow-mysql`, `ragflow-infinity`,
  `ragflow-minio`, `ragflow-nats` et `ragflow-kvrocks`. La configuration des
  providers/modèles étant dans MySQL, elle est couverte par la sauvegarde de
  cette PVC.
- **Rotation des secrets** : `vault kv patch kv/ragflow/default/config …`, puis
  redémarrage des pods concernés (le contrôleur `VaultSecret` rafraîchit toutes
  les heures, mais MySQL/MinIO/Kvrocks ne relisent pas leur mot de passe à chaud).
- **Montée en version** : images épinglées dans `apps/ragflow/base/kustomization.yaml`
  (`images:`). RAGFlow 1.x ayant changé de backend (Go), ne pas appliquer de
  changement de version sans rejouer la configuration des providers.
- **Exposition publique** : l'UI et l'API sont accessibles sur Internet.
  L'inscription est désactivée ; utiliser des mots de passe forts et des clés
  API individuelles. Ne pas activer le listener MCP sur 9382 sans restreindre
  son accès réseau.
