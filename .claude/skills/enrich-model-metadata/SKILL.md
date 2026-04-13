---
name: enrich-model-metadata
description: Use when enriching dbt models with Huntress metadata — adds meta.domains (list), meta.query_guidance, group, and discovery tags to schema.yml and dbt_project.yml files. Single-model deep enrichment or bulk domain tagging by directory.
argument-hint: "<model_name | directory_path> [--domains ...] [--group ...] [--tags production,canonical,<chain>]"
---

# Enrich Model Metadata

Adds Huntress metadata to dbt models — `meta.domains` (routing), `meta.query_guidance` (per-table expert advice), `group` (ownership), and **tags** (search scoring + entity matching). During dbt sync, Huntress reads these fields and creates entity annotations that drive domain-based query routing, LLM prompt enrichment, and search result ranking.

**DRY principle: prefer `dbt_project.yml` for uniform values.** dbt supports `+meta:`, `+tags:`, and `+group:` at directory level — use these for bulk assignment. Only use `schema.yml` for per-model values that vary (query_guidance, canonical tag).

Two modes depending on scope:

- **Single model:** Research the table, draft guidance, iterate with user, write enriched meta to schema.yml
- **Bulk directory:** Apply uniform domain/tags via `dbt_project.yml` directory-level config (no per-file edits)

## Registered Domains

| Domain | Display Name |
|--------|-------------|
| `equities` | Equities & Fundamentals |
| `crypto` | Crypto & DeFi |
| `agentic-payments` | Agentic Payments |

Unknown domains are stored with a warning — they won't route to context guides until registered in Huntress.

## Multi-Domain Support

Huntress supports multi-domain assignments via `meta.domains` (a YAML list). Domains are enum-enforced — they must exist in the Huntress domains table.

### Format

Always use the list form:

```yaml
meta:
  domains:
    - crypto
```

For entities that belong to multiple domains:

```yaml
meta:
  domains:
    - crypto
    - equities
```

**Backward compatibility:** `meta.domain: "crypto"` (singular string) still works — Huntress normalizes it to `["crypto"]` during sync. But always generate the list form (`meta.domains`) going forward.

### When Is an Entity Multi-Domain?

The key question: **is this entity's data relevant to analysts in both domains?**

The rule: if the model has both crypto metrics (TVL, DAU, gas fees) AND equity metrics (`eq_*` columns like `eq_revenue`, `eq_market_cap`), it's multi-domain.

**Multi-domain examples:**
- **Coinbase** (`domains: [crypto, equities]`) — crypto exchange that is also a publicly traded company with equity data (`eq_*` columns)
- **Robinhood** (`domains: [crypto, equities]`) — trading platform spanning both crypto and traditional equities
- **Block** (`domains: [crypto, equities]`) — fintech company (formerly Square) with both crypto and equity exposure
- **Bitpay, Bybit, Bitstamp** (`domains: [crypto, equities]`) — crypto-native companies with equity data

**Single-domain examples:**
- **Aave, Uniswap, Ethereum** (`domains: [crypto]`) — purely crypto/DeFi, no equity data
- **Charles Schwab, Chime** (`domains: [equities]`) — purely TradFi, no crypto business

### Domain Assignment by Directory

| Directory Pattern | Default Domain | May Be Multi-Domain? |
|-------------------|----------------|----------------------|
| `models/projects/*/core/` | `[crypto]` | Yes — check for `eq_*` columns |
| `models/staging/*/` | `[crypto]` | Rarely |
| `models/metrics/` | `[crypto]` | Rarely |
| `models/gold/equities/` | `[equities]` | No |
| `models/silver/equities/` | `[equities]` | No |

### Domains Are Domains, Tags Are Tags

Do NOT encode domain membership in tags. If an entity belongs to two domains, use `meta.domains: [crypto, equities]`. Tags serve a different purpose (search scoring and entity matching).

## Tag Taxonomy

Tags drive two Huntress features: **search scoring** (multipliers that boost or demote results) and **search matching** (tag text matches against query terms).

### Lifecycle Tags (Scoring)

| Tag | Huntress Multiplier | When to Apply |
|-----|-------------------|---------------|
| `production` | 1.5x boost | Analyst-facing, curated models — Gold layer, ez_metrics, core facts |
| `canonical` | 2.0x boost | THE definitive table for a topic (human judgment, per-model only) |
| `staging` | 0.5x demote | RAW layer models — raw ingestion/type casting |
| `intermediate` | 0.5x demote | Bronze and Silver layers, registries, observability — transform intermediates |
| `development` | 0.3x demote | WIP/experimental models |
| `deprecated` | 0.1x demote | Sunset models (already exists on some legacy models) |

### Entity Tags (Search Matching)

Entity tags improve search relevance — searching "ethereum" matches models tagged `ethereum`.

| Tag Type | Examples | Source |
|----------|----------|--------|
| Chain names | `ethereum`, `arbitrum`, `base`, `solana` | From `chains_seed.csv` |
| Protocol names | `aave`, `uniswap`, `lido` | From model/directory names |
| Asset class | `equities`, `stablecoins` | Manual assignment |

**Domain vs. tag rule:** Never duplicate a model's `meta.domain` as a tag — the domain already handles routing. Only add a domain name as a tag when the model is a **crossover** that belongs to multiple domains (e.g., a crypto company with equity data gets domain `crypto` + tag `equities`).

### Granularity Tags (Search Matching)

Granularity tags tell Huntress the grain of each model. Two orthogonal dimensions:

**Time granularity:**

| Tag | When to Apply |
|-----|---------------|
| `observation` | No time bucketing — one row per event, block, transaction, trace, or snapshot |
| `daily` | One row per date (most ez_metrics models) |
| `hourly` / `weekly` / `monthly` | As named |

**Dimension granularity:**

| Tag | When to Apply |
|-----|---------------|
| `aggregate` | No dimension breakdown — top-level rollup |
| `by-chain` | Broken down by chain |
| `by-token` | Broken down by individual token/asset |
| `by-token-type` | Broken down by token category (ETH, BTC, Stablecoins) — NOT individual tokens |
| `by-pool` / `by-pool-type` / `by-version` / `by-address` | As named |
| `by-product` / `by-category` / `by-bucket` / `by-protocol` | As named — derived from model suffix |

**Derivation:** Most `ez_*_metrics` are `daily`. Fact tables (blocks, events, transactions, traces) are `observation`. Parse `_by_*` suffix for dimension tags (match longest first: `_by_token_type` → `by-token-type`, not `by-token`).

### Tag Placement Rules

| Tag Type | Where | Mechanism |
|----------|-------|-----------|
| `meta.domains` (uniform subtree) | `dbt_project.yml` via `+meta:` | Directory-level, inherits to all children |
| Lifecycle (layer-wide) | `dbt_project.yml` via `+tags` | Directory-level, covers all models in subtree |
| Granularity (layer-wide) | `dbt_project.yml` via `+tags` | Directory-level, alongside lifecycle tags (e.g., `["production", "observation"]` on gold) |
| Lifecycle (`canonical`) | `schema.yml` via `config: tags:` | Per-model, requires human judgment |
| Entity (chain/protocol) | `dbt_project.yml` via `+tags` | Directory-level, auto-derived from path |
| Per-model overrides | `schema.yml` via `config: tags:` | For exceptions and special cases |
| `meta.query_guidance` | `schema.yml` via `meta:` | Always per-model — varies by table |
| Operational (existing) | SQL `{{ config(tags=[...]) }}` | **Never touch** — reserved for pipeline orchestration |

### Tag Merge Behavior

dbt tags are **additive** across all sources (SQL config, schema.yml, dbt_project.yml). A model gets the union of all tags. Adding `+tags: ["production"]` in dbt_project.yml will NOT interfere with existing `tags=["evm_core"]` in SQL config blocks. There are no conflicts.

### Meta Merge Behavior

**Important:** `+meta` merge is **dict-level, last-writer-wins per key** — NOT additive for lists. If `dbt_project.yml` sets `domains: [crypto]` at directory level and a model's `schema.yml` sets `domains: [crypto, equities]`, the schema.yml value **fully overrides** the directory-level value. The model gets `[crypto, equities]`, not `[crypto, crypto, equities]`.

This is the desired behavior for multi-domain overrides: set the default at directory level, override at model level for exceptions. But be aware that the model-level `domains` replaces, not extends, the parent.

## What query_guidance Is

2-5 sentences of critical context for one specific table. The minimum an LLM needs to avoid catastrophic query mistakes.

**Good query_guidance:**
```yaml
meta:
  domains:
    - agentic-payments
  query_guidance: >
    Daily aggregate of x402 payment metrics — one row per date.
    ~33% of transactions are gamed. Use real_* columns for clean
    analysis. For per-chain breakdowns use ez_x402_metrics_by_chain.
```

**Bad query_guidance:**
- Too vague: "This table has equities data" (no actionable advice)
- Too long: 20+ sentences (that's a context guide, use `/create-context-guide`)
- Column list: "Columns: ID, NAME, DATE, VALUE" (already in schema.yml)
- Row count: "Contains 111M rows" (stale, and Huntress already has this metadata)

## What to Cover in query_guidance

Pick what's relevant for the specific table:

| Category | Example |
|----------|---------|
| **Mandatory filters** | "Always filter by VACOMPANYID + PERIODTYPE" |
| **Key join patterns** | "Join VAMETASD on (VACOMPANYID, PARAMETERID) for names" |
| **Enum explanations** | "PERIODTYPE: FY=fiscal year, CY=calendar, RP=rolling" |
| **Gotchas** | "FRAUD_FLAG=0 required — ~33% of transactions flagged" |
| **Performance** | "DATE range required — full scan hits 100B+ rows" |
| **Related tables** | "For per-chain breakdown use ez_x402_metrics_by_chain" |

## Single-Model Workflow

### 1. Resolve Target

Parse input to find the model:
- **Model name:** Search schema.yml files for `- name: <model_name>`
- **File path:** Read the schema.yml directly
- **Semantic:** "the x402 metrics model" — interpret and locate

### 2. Research the Model

Gather information to draft guidance — start with the richest sources:

1. **Huntress MCP (if available)** — the best starting point. If the Huntress MCP server is configured:
   - `get_entity_context <model_name>` — metadata, columns, stats, lineage, compiled SQL in one call
   - `get_entity_details <model_name>` — full column list with data types, row counts, tags
   - `get_lineage <model_name>` — upstream/downstream dependencies, reveals join relationships
   - This gives row counts, column types, lineage, compiled SQL, and existing annotations — far more than files alone
2. **Schema.yml entry** — existing description, columns, tests, and any existing meta fields
3. **SQL file** — read the model's `.sql` to understand:
   - Upstream `{{ ref() }}` and `{{ source() }}` dependencies
   - Transformations applied (aggregations, joins, filters)
   - Output grain (what does one row represent?)
4. **Project knowledge** — search the project for existing documentation:
   - Skill catalogs, READMEs, methodology docs, data dictionaries in `docs/`
   - Schema descriptions on related/upstream models
   - Any existing `meta.query_guidance` on related tables (for consistency)

### 3. Draft the Meta Block

Based on research, draft the full `meta:` block including:
- `domains` — which Huntress domains this table belongs to (list form)
- `query_guidance` — 2-5 sentences of expert advice (prioritize: mandatory filters, non-obvious joins, enum meanings, gotchas)

Also determine:
- Whether `group` should be set at the model level
- **What tags the model already inherits** from `dbt_project.yml` (check the chain/layer/section it lives under)
- Whether `canonical` should be added — is this THE definitive table for a topic? (e.g., the one table someone should query for Ethereum token transfers)
- Whether any entity tags are missing (e.g., protocol name not covered by directory-level tags)
- **Whether this is multi-domain** — check for both crypto metrics (TVL, DAU, gas fees) AND equity metrics (`eq_*` columns)

### 4. Present Draft and Iterate

**Do NOT write to schema.yml yet.** Show the user the complete draft and iterate:

```
Model: ez_x402_metrics
Proposed changes:
  group: x402
  meta:
    domains:
      - agentic-payments
    query_guidance: >
      Daily aggregate of x402 payment metrics — one row per date.
      ~33% of transactions are gamed. Use real_* columns for clean
      analysis. Seller counts use qualification criteria (>2 real
      txns, >=2 unique buyers). For per-chain or per-facilitator
      breakdowns, use ez_x402_metrics_by_chain or
      ez_x402_metrics_by_protocol instead.
  tags (model-specific): [canonical]
  tags (inherited from dbt_project.yml): [production]
```

Ask the user:
- Does this capture the critical gotchas?
- Anything missing that trips people up?
- Too verbose? Too terse?
- Are the domains correct?

Revise based on feedback. Only proceed to step 5 when the user approves. The user knows the data — the skill drafts, the user validates.

### 5. Apply to schema.yml

Add or merge into the model definition:

```yaml
models:
  - name: ez_x402_metrics
    group: x402
    description: "This table stores metrics for the X402 protocol"
    config:
      tags: ["canonical"]
    meta:
      domains:
        - agentic-payments
      query_guidance: >
        Daily aggregate of x402 payment metrics — one row per date...
    columns:
      - *created_on
```

**Placement convention:**
- `group:` after `name:`, before `description:`
- `config:` after `description:`, before `meta:`
- `meta:` after `config:` (or after `description:` if no config), before `columns:`
- Within `meta:`, `domains` first, then `query_guidance`

**Merge rules:**
- If `meta:` exists, add new fields alongside existing ones — never remove
- If `meta.domains` already set to a DIFFERENT value, warn and ask before overwriting
- If legacy `meta.domain` (singular) exists, migrate it to `meta.domains` (list form) and remove the old key
- If `group:` already set, warn and ask before overwriting
- If `config:` exists, add `tags` key alongside existing keys — never remove existing config
- If `config.tags` already has values, merge new tags with existing (no duplicates)
- Preserve all YAML anchors (legacy schemas use `&anchor`/`*anchor` for columns)

### 6. Verify

Read the modified file back to confirm YAML validity. Report what was changed.

## Handling Missing Files

### No schema.yml exists

If the target model's directory has no `schema.yml`:

1. **For dbt_project.yml tagging** (lifecycle/entity tags): No action needed — `+tags` in `dbt_project.yml` apply at directory level regardless of whether schema.yml exists.
2. **For per-model enrichment** (meta, query_guidance, canonical tag, group): Create a minimal schema.yml in the model's directory:

```yaml
models:
  - name: <model_name>
    description: "<brief description>"
    config:
      tags: ["canonical"]
    meta:
      domains:
        - <domain>
      query_guidance: >
        <guidance text>
```

For nextgen models, also check the `/update-schema-files` skill which can scaffold schema.yml from the model's SQL.

### No group in _groups.yml

If assigning a `group` that doesn't exist in `nextgen_dbt/models/_groups.yml`:

1. **Check first:** Read `_groups.yml` to see if the group name already exists
2. **If missing:** Add the group entry before assigning it to a model:

```yaml
  - name: <new_group>
    owner:
      name: <owner_name>
      email: <owner_email>
```

3. **Legacy models** don't use `_groups.yml` — `group` is not applicable in the legacy project.

Ask the user for ownership info if not obvious from context.

## Bulk Directory Workflow

When given a directory path:

```
/enrich-model-metadata nextgen_dbt/models/chains/
```

This is fast domain/tag assignment — no guidance drafting, no per-model research.

### Step 0: Choose the Right Mechanism (DRY Check)

**Before touching any schema.yml files**, check if `dbt_project.yml` can handle the work. dbt supports `+meta:`, `+tags:`, and `+group:` at directory level — these inherit to ALL models in the subtree automatically.

| What you're adding | Use `dbt_project.yml` | Use `schema.yml` |
|--------------------|-----------------------|-------------------|
| `meta.domains` (same for entire subtree) | `+meta: { domains: [crypto] }` at subtree root | Only if different models need different domains |
| Lifecycle/granularity tags (layer-wide) | `+tags: ["production", "observation"]` | Only for per-model overrides like `canonical` |
| Entity tags (chain/protocol name) | `+tags: ["ethereum"]` at chain node | Only for exceptions |
| `group` (same for subtree) | `+group: <name>` at subtree root | Only for per-model overrides |
| `meta.query_guidance` | N/A — always per-model | Per-model in schema.yml |
| `canonical` tag | N/A — requires human judgment | Per-model in schema.yml |

**Rule: If a value applies uniformly to a directory subtree, it goes in `dbt_project.yml`. Only use schema.yml for per-model values that vary.**

This avoids:
- Editing N files when 1 line in `dbt_project.yml` suffices
- Bugs where models without `config:` blocks in schema.yml silently miss tags
- Drift when new models are added (they auto-inherit from `dbt_project.yml`)

### Steps (after DRY check)

1. **If `dbt_project.yml` is the right mechanism**: Edit the project file directly. Add `+meta:`, `+tags:`, or `+group:` at the appropriate directory node. Done.
2. **If schema.yml is needed** (per-model values like `query_guidance`, `canonical`, or mixed domains):
   a. Find all schema.yml files recursively in the directory
   b. If no schema.yml files exist, warn the user — suggest `/update-schema-files` to scaffold them
   c. Validate domains against registered list (warn on unknown)
   d. If `--group` provided, validate against `nextgen_dbt/models/_groups.yml`
   e. For each model: add/merge the per-model fields
   f. Skip models that already have the same values set
   g. Warn on conflicts — list any models with different domains already set
3. **Report summary** with mechanism used: "Added +meta.domains=[crypto] at chains.evm level in dbt_project.yml (inherits to all 436 models)"

### Multi-Domain Validation Checkpoint

At the end of every bulk enrichment session, the agent **MUST** present a summary table of all multi-domain assignments for human validation before committing:

```
## Multi-Domain Assignments (requires validation)

| Model | Domains | Reasoning |
|-------|---------|-----------|
| ez_coinbase_metrics | crypto, equities | Has eq_revenue, eq_market_cap columns |
| ez_robinhood_metrics | crypto, equities | Trading platform spanning both |

Please confirm these are correct before I commit.
```

Single-domain assignments (`[crypto]` only or `[equities]` only) do not need explicit validation — they're the default and low-risk. Only surface the multi-domain ones.

### Common Domain Mappings

| Directory Pattern | Default Domains | Notes |
|-------------------|-----------------|-------|
| `models/projects/x402/` | `[agentic-payments]` | |
| `nextgen_dbt/models/equities/` | `[equities]` | |
| `nextgen_dbt/models/chains/` | `[crypto]` | |
| `models/projects/*/` (most protocols) | `[crypto]` | Check for `eq_*` columns — may be multi-domain |
| `models/staging/*/` | `[crypto]` | Usually |
| `models/metrics/` | `[crypto]` | |

### Equities & Fintech Domain Rules

Some `models/projects/` protocols are TradFi or fintech companies, not crypto-native. Apply these rules:

| Company Type | Domain | Tags | Examples |
|-------------|--------|------|----------|
| **Pure TradFi** (no crypto business) | `equities` | no `equities` tag needed (domain is sufficient) | charles_schwab, chime, dave |
| **Crypto/fintech crossover** (crypto company with equity exposure) | `crypto` | add `equities` tag so it surfaces in both contexts | block, coinbase, bitpay, bitget_card, bitstamp, bybit, cryptocom |

**How to tell:** If the company is primarily a traditional financial institution with no crypto business line, it's pure TradFi → domain `equities`, no extra tag needed. If it's a crypto-native company that also has equity data (publicly traded, has `eq_*` columns), or a fintech with crypto features, it's crossover → keep domain `crypto` but add the `equities` tag.

For crossover models, place the `equities` tag immediately after `production` in the tags list:
```yaml
tags: ["production", "equities", "coinbase", "daily", "aggregate"]
```

## Bulk Tagging via dbt_project.yml

For directory-wide metadata, edit `dbt_project.yml` directly using `+meta:`, `+tags:`, and `+group:`. This is the most efficient bulk approach — one line covers all models in a subtree. **No schema.yml needed** — dbt_project.yml config applies to all models in the directory tree regardless.

### +meta for Domain Assignment

dbt supports `+meta:` at any directory node in `dbt_project.yml`. Use this for bulk domain assignment instead of editing every schema.yml:

```yaml
chains:
  evm:
    +meta:
      domains:
        - crypto
    # Multi-domain at directory level:
    # +meta:
    #   domains:
    #     - crypto
    #     - equities
    ethereum:
      ...
```

All models under `chains.evm` inherit `meta.domains: [crypto]` — raw, bronze, silver, gold, every chain. One line instead of N schema.yml edits. If a model later adds `meta.query_guidance` in schema.yml, dbt merges the meta dict — directory-level `domains` and model-level `query_guidance` coexist. But if a model sets its own `domains` in schema.yml, that **fully overrides** the directory-level value (see [Meta Merge Behavior](#meta-merge-behavior)).

For multi-domain entities at the project level:

```yaml
projects:
  coinbase:
    +meta:
      domains:
        - crypto
        - equities
```

### Nextgen Lifecycle + Granularity Mapping

The nextgen medallion architecture maps directly to lifecycle and granularity tags:

| Directory Layer | Tags | Huntress Effect |
|----------------|------|----------------|
| `raw/` | `+tags: ["staging"]` | 0.5x demote |
| `bronze/` | `+tags: ["intermediate"]` | 0.5x demote |
| `silver/` | `+tags: ["intermediate"]` | 0.5x demote |
| `gold/` (chains) | `+tags: ["production", "observation"]` | 1.5x boost + granularity |
| `gold/` (non-chains) | `+tags: ["production"]` | 1.5x boost (add granularity per context) |

Applied in `nextgen_dbt/dbt_project.yml` at each layer node under each chain/dimension. Granularity tags (`observation`, `daily`, etc.) go alongside lifecycle tags at the directory level — NOT per-model in schema.yml.

### Nextgen Entity Tags

Chain entity tags go at the chain directory node (alongside existing `+group`). Domains go at the VM-type level:

```yaml
chains:
  evm:
    +meta:
      domains:
        - crypto
    ethereum:
      +group: ethereum
      +tags: ["ethereum"]
      flipside:
        raw:
          +tags: ["staging"]
          +database: RAW
          ...
        gold:
          +tags: ["production", "observation"]
          +database: GOLD
          ...
```

Tags and meta cascade to children — `gold_ethereum_blocks` gets tags `["ethereum", "production", "observation"]` and `meta.domains: [crypto]` — all from `dbt_project.yml`, zero schema.yml edits needed.

### Nextgen Section Tags

| Section | Tags |
|---------|------|
| `dimensions:` | `+tags: ["dimension"]` |
| `_all:` (unified EVM) | `+tags: ["production"]` |
| `core:` | `+tags: ["production"]` |
| `metrics:` | `+tags: ["production", "metrics"]` |
| `registries:` | `+tags: ["intermediate"]` |
| `observability:` | `+tags: ["intermediate"]` |
| `equities:` | `+tags: ["equities"]` |

### Legacy Lifecycle Mapping

In the root `dbt_project.yml`:

| Section | Tags |
|---------|------|
| `staging:` | `+tags: ["staging"]` |
| `metrics:` | `+tags: ["production", "metrics"]` |
| `bam_models:` | `+tags: ["production"]` |

Legacy `models/projects/` has no dbt_project.yml node — protocol models get tagged via schema.yml during single-model enrichment or future bulk pass.

## Schema File Patterns

**Legacy auto-generated** (has YAML anchors — safe to edit, `meta:` goes at model level):
```yaml
column_definitions:
  - &active_revenue
    name: active_revenue
    description: "..."

models:
  - name: ez_aave_metrics
    description: "..."
    config:
      tags: ["canonical"]
    meta:
      domains:
        - crypto
    columns:
      - *active_revenue
```

**Nextgen manual** (no anchors):
```yaml
models:
  - name: gold_celo_blocks
    group: celo
    description: "..."
    config:
      tags: ["canonical"]
    meta:
      domains:
        - crypto
      query_guidance: >
        One row per Celo block...
    columns:
      - name: block_number
        data_type: NUMBER
```

## Cross-Skill Notes

- For domain-wide cross-table reasoning, use `/create-context-guide`
- query_guidance is per-table; context guides are per-domain
- Enriching models with domains is a prerequisite for context guide routing
- Bulk lifecycle/entity tags via `dbt_project.yml` are a prerequisite for Huntress scoring rules to take effect — without them, the `production` (1.5x) and `staging` (0.5x) multipliers have nothing to match
- Use `/update-schema-files` to scaffold schema.yml files when they don't exist
