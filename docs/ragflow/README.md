# RAGFlow sur k8s-shared

Moteur RAG open-source (v1.0.0, backend Go) déployé dans le namespace `ragflow`
et exposé publiquement sur `https://rag.etsmtl.club` via le Contour public
(LoadBalancer MetalLB partagé `142.137.247.75`).

RAGFlow joue deux rôles :

1. il ingère les documents (PDF, DOCX, HTML, …) avec DeepDoc et construit un
   index vectoriel dans **Infinity** ;
2. il utilise **Qwen4 35B A3B** servi localement par hipfire comme LLM, et
   expose un endpoint **MCP** permettant aux outils IA des membres de récupérer
   du contexte avant d'envoyer leur requête à OmniRoute.

```
Outils IA (Claude Code / OpenCode / Codex / Cline)
   ├── LLM  ──► https://omniroute.etsmtl.club/v1 ──► hipfire / Qwen4 (namespace omniroute)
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
`Qwen/Qwen3-Embedding-0.6B` (multilingue, bon français, 1024 dimensions).
`--max-batch-tokens 2048` réduit le warmup CPU (Xeon sans AVX-512) à ~2 min au
lieu de ~25 min avec le défaut `16384`, et évite le dépassement du budget du
startup probe ; c'est suffisant pour du RAG (chunks < 512). Le pod demande
**28 Go** et doit être placé sur un worker avec au moins 32 Go de mémoire
allouable.

> Le connection-check du provider (`GET …/instances/:id/connection`) renvoie
> **404/500** « failed to list models » : c'est **attendu** — TEI n'expose pas
> `GET /models` (pas de catalogue OpenAI-compatible). Les embeddings fonctionnent
> via `POST /v1/embeddings` ; vérifier avec
> `curl http://ragflow-tei:80/health` (200) plutôt que par le check de
> connection.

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

## Configuration initiale

> ⚠️ En v1.0.0 le compte superuser (`admin@ragflow.io`) **ne peut pas** conduire
> la configuration tenant (fournisseurs, modèles, datasets) par l'UI ni par
> l'API : c'est une contrainte de conception. On crée donc un compte **opérateur**
> (propriétaire d'un tenant) qui fait tout.

### 1. Créer l'opérateur (SQL)

Le mot de passe en clair est dans Vault (`ADMIN_DEFAULT_PASSWORD`) ; le hash
stocké est `scrypt(base64(mot_de_passe))`. Les ids de l'opérateur, de son
tenant et du lien `user_tenant` (role `owner`) sont des identifiants hexa de
32 caractères — en générer de nouveaux, uniques, et les réutiliser tels
quels dans les 3 INSERT. L'UI chiffre ensuite le mot de passe avec la clé
publique RSA dure-codée dans son JS et le double-encode en base64 avant
l'envoi — d'où la forme `scrypt(base64(plain))`.

```sql
-- dans la base rag_flow (MySQL, via ragflow-mysql-0)
INSERT INTO user (id, access_token, email, nickname, password, status,
  language, color_schema, timezone, is_active, is_authenticated, is_anonymous,
  login_channel, is_superuser, create_time, create_date, update_time, update_date)
VALUES ('<uid>','<access_token>','operator@etsmtl.club','Operator',
  'scrypt:32768:8:1$<salt>$<hash>','1','English','Bright','America/Toronto',
  '1','1','0','password',0,<ts>,'<date>',<ts>,'<date>');
-- puis tenant (même id que l'opérateur) + user_tenant (role 'owner') + dossier racine
```

### 2. Se connecter dans l'UI

Ouvrir `https://rag.etsmtl.club` et se connecter avec
`operator@etsmtl.club` / le mot de passe Vault. L'inscription publique est
désactivée (`REGISTER_ENABLED=0`).

### 3. Fournisseurs + modèles (API publique)

La configuration des providers se fait via l'API publique, plus fiable que
l'UI pour le typage. L'id d'un modèle est `<model>@<instance>@<provider>`.

- Provider `hipfire` (LLM local) → instance `http://hipfire.omniroute.svc.cluster.local:11435/v1`.
- Provider `tei` (embedding) → instance `http://ragflow-tei:80`.
- Typage via `PATCH …/providers/OpenAI-API-Compatible/instances/<name>/models/<model>`
  (ModelType est un **bitmask** : `1`=chat, `2`=embedding) :
  - `qwen4:35b-a3b-mq4-xts` @hipfire → `model_type=1` ;
  - `Qwen/Qwen3-Embedding-0.6B` @tei → `model_type=2`, **et** `extra.max_dimension=1024`
    (sinon la validation échoue : « input embedding max dimension is nil »).

> Le connection-check du provider `tei` renvoie **404** « failed to list
> models » : c'est **attendu** — TEI n'expose pas `GET /models`. Vérifier
> plutôt avec `curl http://ragflow-tei:80/health` (200).

### 4. Défauts tenant

`PATCH /api/v1/models` avec `llm_id=qwen4:35b-a3b-mq4-xts@hipfire@OpenAI-API-Compatible`
et `embd_id=Qwen/Qwen3-Embedding-0.6B@tei@OpenAI-API-Compatible`.

Lors du passage de Qwen3.8 27B à Qwen4 35B A3B, mettre à jour l'instance
`hipfire` pour typer `qwen4:35b-a3b-mq4-xts` (`model_type=1`), puis changer le
défaut tenant ci-dessus. En cas de rollback, revenir à
`qwen3.8:27b-mq4-xts@hipfire@OpenAI-API-Compatible`.

### 5. Dataset + clé API

Créer un dataset, choisir le chunking (template `General` pour commencer),
importer les documents. Le rerank est volontairement différé. Puis
**Avatar → API** : générer une clé API par membre, qui sert à la fois à
l'API HTTP et au serveur MCP.

> Les modèles de la famille Qwen peuvent raisonner par défaut. Pour une sortie
> JSON fiable lors de l'ingestion, prévoir
> `chat_template_kwargs: {"enable_thinking": false}` ou un `max_tokens` plus
> large (le budget inclut le span ` thinking`).

## Configuration des agents

RAGFlow v1.0 expose un serveur MCP **Streamable HTTP** sur
`POST https://rag.etsmtl.club/api/v1/mcp` (le nginx route `/api/v1` vers l'API
Go sur 9380). Chaque requête doit porter
`Authorization: Bearer <clé-API-RAGFlow>`. Les outils disponibles sont
`ragflow_retrieval`, `ragflow_list_datasets` et `ragflow_list_chats`.

> L'accès externe passe par un bloc nginx dédié au chemin MCP
> (ConfigMap `ragflow-nginx-conf`, monté en subPath sur
> `/etc/nginx/conf.d/ragflow.conf`). Ce bloc force `Host: localhost` pour
> satisfaire la garde « localhost » du SDK go-mcp, et ne **pas** `include
> proxy.conf` (qui ré-apporterait un second en-tête `Host` → 400 net/http).
> Voir le commentaire dans `apps/ragflow/base/ragflow-nginx-confmap.yaml`.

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

# Poignée de main MCP (Streamable HTTP) : doit répondre avec serverInfo
# ragflow-mcp-server v1.0.0, puis tools/list renvoie ragflow_retrieval,
# ragflow_list_datasets, ragflow_list_chats
curl -H "Authorization: Bearer <clé>" -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"probe","version":"0"}}}' \
  https://rag.etsmtl.club/api/v1/mcp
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
