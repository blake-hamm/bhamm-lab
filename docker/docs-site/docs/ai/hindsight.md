# Hindsight Memory

[Hindsight](https://hindsight.vectorize.io) (Vectorize) is the agent memory service backing Hermes' `memory.provider: hindsight`. It retains/recalls/reflects over long-term memory: fact + entity extraction on every retained turn, knowledge graph, temporal + semantic + keyword retrieval (RRF-fused + cross-encoder rerank), consolidated observations.

- **Hostname:** `hindsight.bhamm-lab.com` (Control Plane UI, behind Authelia)
- **Namespace:** `hindsight`
- **Manifests:** `kubernetes/manifests/apps/ai/hindsight/`
- **API:** `http://hindsight-api.hindsight.svc.cluster.local:8888` (ClusterIP only, tenant-key auth)
- **Tracking:** [issue #338](https://codeberg.org/blake-hamm/bhamm-lab/issues/338)

## Architecture

```mermaid
graph TD
    subgraph "hermes namespace"
        H["hermes gateway<br/>(hindsight plugin,<br/>local_external mode)"]
    end
    subgraph "hindsight namespace"
        API["hindsight-api :8888<br/>(slim image)"]
        CP["control-plane :3000<br/>(Next.js UI)"]
        TEI["TEI reranker :8090<br/>(CPU cross-encoder)"]
        PG[("CNPG + vchord<br/>hindsight-postgresql")]
    end
    LITELLM["litellm :4000"]
    H -- "Bearer tenant key" --> API
    API --> PG
    API -- "rerank" --> TEI
    API -- "LLM: qwen-38-27b" --> LITELLM
    API -- "embeddings: qwen-embed (4096-dim)" --> LITELLM
```

Key design points (all verified against the chart 0.10.2 templates / image contents during [#338](https://codeberg.org/blake-hamm/bhamm-lab/issues/338) planning):

- **Slim image** (`hindsight-api:0.10.2-slim`): built without the `local-ml` extra — no torch/sentence-transformers/flashrank inside the image, so embeddings and reranking MUST be external providers. Embeddings = `qwen-embed` through LiteLLM; reranker = the chart's own CPU TEI deployment (one flag, chart wires the env); LLM = `qwen-38-27b` for every operation (retain/consolidation/reflect) via LiteLLM.
- **vchord, not pgvector**: qwen-embed emits 4096-dim vectors; pgvector indexes cap at 2000 dims (storage only, no index). CNPG runs the immich-proven `cloudnative-vectorchord:17.5-0.4.3` image with `vchord.so` preloaded; `HINDSIGHT_API_VECTOR_EXTENSION=vchord`. Verified during bootstrap: plain `vchord` is sufficient — `vchord_bm25` is NOT required by Hindsight's backend. The `postgresql.managed.roles` superuser grant on the `hindsight` role is PERMANENT (not a bootstrap temp): the API's startup `CREATE EXTENSION vchord CASCADE` pulls in pgvector (untrusted), which needs superuser on every fresh-schema bootstrap; password stays CNPG-managed (immich precedent).
- **Secret round-trip**: the Helm chart hard-requires a Secret key `postgres-password` (secretKeyRef — no env-only escape). The DB password is CNPG-generated, pushed to Vault by `push-secret-prod.yaml` (PushSecret → `/default/hindsight-db`, its own path so the SOPS `kv put` sync can't clobber it), then pulled back by the common-chart ExternalSecret which remaps it to `postgres-password` and adds the tenant key + LiteLLM master key. Vault ACL is already sufficient: the `default` k8s auth role (used by the ESO store) carries `allow_secrets` (`secret/*` full CRUD, defined in `base/vault/cr-all.yaml`). Zero plaintext passwords in git; `secrets.enc.json` only holds `TENANT_API_KEY` (`vault_secrets.default.hindsight.TENANT_API_KEY`, generated with `openssl rand -hex 32`). Boot ordering is eventually-consistent by design: ES resolves the DB password minutes after first provisioning.
- **Backups**: barman → Ceph RGW (CNPG plugin). `restore.enabled` must stay `false` outside an actual restore test (flips bootstrap to recovery-from-backup).
- **NetworkPolicy**: none in the hindsight ns (convention); hermes' default-deny egress policy carries the explicit `hindsight:8888` rule instead.

## Hermes integration

The first-party memory-provider plugin (moved out of Hermes core 2026-09-23):

```bash
hermes plugins install hindsight     # catalog-pinned; lands on the hermes-data PVC
```

Per profile (inside the pod, `~/.hermes/hindsight/config.json` or `hermes memory setup`):

- `memory.provider: hindsight` (exclusive provider — activation is NOT `plugins enable`)
- `bank_id_template: "hermes-{profile}"` → one memory bank per profile (forge/mint/peak)
- `memory_mode: hybrid` → auto-recall before each turn + auto-retain after, plus `hindsight_retain/recall/reflect` tools
- `timeout: 240` — the plugin's client default (120s) trips while `qwen-embed` cold-starts from zeroscaling (wake takes minutes; retain waits on the server-side extraction round-trip client-side). 240s is the settled value.
- **Cold-start patience (issue #381):** the first call after idle 500'd at ~124s — the CPU TEI reranker queue starved (4×30s give-up) while `qwen-embed` woke from scale-to-zero (52–75s). Four `api.env` knobs in `helm-prod.yaml` raise the API's internal waits so one patient call returns 2xx:
  - `HINDSIGHT_API_RERANKER_TEI_HTTP_TIMEOUT=240` — per-request socket-read timeout (default 30s) for the TEI rerank call.
  - `HINDSIGHT_API_RERANKER_1_PROVIDER=rrf` — failover chain member: if TEI still exhausts, return un-reranked RRF order instead of 500.
  - `HINDSIGHT_API_EMBEDDINGS_RETRY_BUDGET=180` / `HINDSIGHT_API_EMBEDDINGS_MAX_RETRIES=6` — retry window sized to survive the 52–75s `qwen-embed` wake.
  - Residual known gap: the embed client's socket timeout is hardcoded 60s upstream (no knob in 0.10.2/main).
- **PITFALL (multiplex gateway):** with `gateway.multiplex_profiles: true` the plugin resolves `HINDSIGHT_MODE` / `HINDSIGHT_API_URL` / `HINDSIGHT_API_KEY` through the per-profile secret scope (fail-closed `get_secret`), so the pod-level env from the Deployment is **inert**. Without these three in the profile's own `.env`, the plugin silently falls back to its built-in `http://localhost:8888` default and every retain/recall fails with connection refused. Activation per profile = append the trio to `profiles/<p>/.env` (API key = the same `/default/hindsight` tenant key):

  ```bash
  HINDSIGHT_MODE=local_external
  HINDSIGHT_API_URL=http://hindsight-api.hindsight.svc.cluster.local:8888
  HINDSIGHT_API_KEY=<tenant key>
  ```

- Done 2026-10-01: all 7 profiles (default/forge/mint/peak/ghost/ranch/bugbug) migrated — flat-file `MEMORY.md`/`USER.md` seeded into their banks once (dedup + secret-line exclusion), then `memory.memory_enabled: false`, `memory.user_profile_enabled: false`. Session transcripts are untouched — session history keeps working.
- Plugin updates are manual and per-profile (checkout lands in each profile's home): `hermes -p <profile> plugins update hindsight` (`hermes update` does NOT move it).
- **Bank missions (parked):** `retain_mission`/`observations_mission`/`reflect_mission` are null (defaults); consolidation occasionally drops a fact's subject. Note if this is ever tuned: the plugin 1.1.0 reads `bank_mission`/`bank_retain_mission` from `config.json` but never applies them (dead code path) — missions must be set on the **bank** via the Banks API (`GET/PUT /v1/default/banks/<bank>/config`), which is naturally per-profile.

## Local & small environments tuning

Upstream defaults are sized for a hosted API with elastic capacity. Against a single GPU-hosted model behind LiteLLM they self-amplify: 32 concurrent LLM calls × 4 attempts per call (retries 3) × 4 worker executions fanned one retain into ~16 upstream requests, saturating the model so the 120s per-call timeout became certain rather than occasional — every retain failed. Twelve `HINDSIGHT_API_*` knobs in the `api.env` block of `helm-prod.yaml` fix the shape of that traffic:

| Var | Value | Why |
|---|---|---|
| `LLM_MAX_CONCURRENT` | `4` | sole global cap on simultaneous LLM HTTP requests per process (default 32). 4, not 3: retain 2 + consolidation 1 would sum to the whole pool and leave reflect queuing behind background work with no timeout. The 4th permit is one background work cannot take. |
| `RETAIN_LLM_MAX_CONCURRENT` | `2` | retain-scoped share of that pool. |
| `CONSOLIDATION_LLM_MAX_CONCURRENT` | `1` | consolidation is the only background path that retries indefinitely; this is the only cap on it. |
| `CONSOLIDATION_LLM_PARALLELISM` | `1` | tag groups consolidated sequentially instead of 4-at-once (default 4). No-op unless the bank is tag-fragmented. |
| `CONSOLIDATION_LLM_BATCH_SIZE` | `4` | facts per consolidation LLM call (default 8) — smaller prompt, and a smaller unit when the timeout path bisects a batch, at the cost of more calls. |
| `LLM_MAX_RETRIES` | `1` | 2 attempts per call (`range(n+1)`), down from 4. |
| `CONSOLIDATION_LLM_MAX_RETRIES` | `0` | 1 attempt — `0` is "no retry", not "unlimited". |
| `CONSOLIDATION_MAX_ATTEMPTS` | `1` | 1 total attempt (`range(1,n+1)`), down from 3. **Never `0`** — the loop body never runs and the batch reports `failed` having made zero LLM calls. |
| `WORKER_MAX_RETRIES` | `1` | 2 task executions instead of 4. |
| `WORKER_TASK_RETRY_BACKOFF_SECONDS` | `300` | fixed 300s gap between executions (default 60) so a model cold start can finish before the task is declared terminally failed. |
| `RETAIN_LLM_TIMEOUT` | `700` | seconds per retain LLM attempt, sized to a real cold start (`qwen-38-27b` needs 180s minimum, ~300s typical, to load). Default 120 guaranteed a timeout on every cold call. |
| `RERANKER_MAX_CANDIDATES` | `100` | candidates per recall sent to the CPU TEI reranker (default 300). Each candidate is one /rerank request against a single replica, so this is the direct lever on rerank queue depth; clients run `recall_budget=mid`, so no per-budget override is needed. |

- **The `HINDSIGHT_API_` prefix is mandatory** — the process reads only the prefixed name, so `RETAIN_LLM_MAX_CONCURRENT=2` (unprefixed) is silently ignored and the default stands. No warning, no startup error: the value looks applied and is not.
- **Never `0` on a `*_MAX_CONCURRENT`** — that is a startup `ValueError` (the pod does not boot), not "unlimited".
- **Deliberately not set:** `HINDSIGHT_API_LLM_TIMEOUT` — when it is present, reflect inherits it in place of its own 30s deadline, so an interactive chat request can hang for many minutes; `RETAIN_LLM_TIMEOUT` scopes the patience to the background path instead. `ADMISSION_*` are an inbound-request shedder (they never see worker-executed work) and `WORKER_*_RESERVED_SLOTS` are floors, not caps — neither can throttle background LLM traffic.
- All of these are read once at process start (the concurrency caps build a module-global semaphore), so a change needs an API pod restart to take effect.

## Runbook

- **UI:** Authelia → `hindsight.bhamm-lab.com` (banks, memory browsing, recall playground).
- **Tenant key rotation:** regenerate (`openssl rand -hex 32`) in `secrets.enc.json` at `vault_secrets["/default"].hindsight.TENANT_API_KEY` → CI syncs to Vault → ExternalSecrets refresh both consumers (hindsight + hermes) within 30m; restart hermes pods to force.
- **DB password:** owned by CNPG — `kubectl -n hindsight edit cluster hindsight-postgresql` or CNPG's own rotation flows; PushSecret re-pushes within ≤1h refresh (or force by restarting the PushSecret reconcile).
- **Auth gotcha:** LiteLLM auth uses the master key via `Authorization: Bearer` (Blake's deliberate choice). If LiteLLM ever rejects Bearer for master, fix = `/key/generate` a virtual key + swap the two `LITELLM_*` remoteRefs in `common-prod.yaml`.
- **Cold-boot ordering:** right after provisioning, the ExternalSecret/PushSecret pair converges on its own (ES NotReady for a few minutes is expected, not an incident).
