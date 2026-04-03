---
name: enrich-model-metadata
description: Use when enriching dbt models with Huntress metadata — adds meta.domain, meta.query_guidance, group, and discovery tags to schema.yml and dbt_project.yml files. Single-model deep enrichment or bulk domain tagging by directory.
argument-hint: "<model_name | directory_path> [--domain ...] [--group ...] [--tags production,canonical,<chain>]"
---

# Enrich Model Metadata

Adds Huntress metadata to dbt models in schema.yml — `meta.domain` (routing), `meta.query_guidance` (per-table expert advice), `group` (ownership), and **tags** (search scoring + entity matching). During dbt sync, Huntress reads these fields and creates entity annotations that drive domain-based query routing, LLM prompt enrichment, and search result ranking.

Two modes depending on scope:

- **Single model:** Research the table, draft guidance, iterate with user, write enriched meta
- **Bulk directory:** Tag all models in a directory with the same domain (no guidance drafting)

## Registered Domains

| Domain | Display Name |
|--------|-------------|
| `equities` | Equities & Fundamentals |
| `crypto` | Crypto & DeFi |
| `agentic-payments` | Agentic Payments |

Unknown domains are stored with a warning — they won't route to context guides until registered in Huntress.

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

### Granularity Tags (Search Matching)

Granularity tags tell Huntress (and humans) the grain of each model — what one row represents. Two orthogonal dimensions:

**Time granularity** — how time is bucketed:

| Tag | When to Apply |
|-----|---------------|
| `observation` | No time bucketing — one row per event, block, transaction, or snapshot |
| `hourly` | One row per hour |
| `daily` | One row per date (most ez_metrics models) |
| `weekly` | One row per week |
| `monthly` | One row per month |
| `quarterly` | One row per quarter |
| `yearly` | One row per year |

**Dimension granularity** — the non-time grain columns that make a row unique:

| Tag | When to Apply | Example Model |
|-----|---------------|---------------|
| `aggregate` | No dimension breakdown — top-level rollup | `ez_aave_metrics` (date only) |
| `by-chain` | Broken down by chain | `ez_aave_metrics_by_chain` |
| `by-token` | Broken down by individual token/asset | `ez_aave_metrics_by_token` |
| `by-token-type` | Broken down by token category (e.g., ETH, BTC, Stablecoins, RWA) — NOT individual tokens | `ez_aave_metrics_by_token_type` |
| `by-pool` | Broken down by liquidity pool | `ez_uniswap_metrics_by_pool` |
| `by-version` | Broken down by protocol version | `ez_aave_metrics_by_version` |
| `by-address` | Broken down by wallet/contract | fact tables with from/to addresses |

**`by-token` vs `by-token-type`:** These are distinct grains. `by-token` has one row per individual asset (WETH, USDC, DAI). `by-token-type` groups tokens into categories (ETH, BTC, Stablecoins, RWA, GHO, Others). A model named `_by_token_type` gets `by-token-type`, never `by-token`.

**Derivation rules for bulk mode:**
- Time granularity: check the model SQL or description. Most `ez_*_metrics` models are `daily`. Fact tables (events, transactions, blocks, traces) are `observation`.
- Dimension granularity: parse from the model name suffix. Match the **longest suffix first** to avoid misclassification: `_by_token_type` → `by-token-type` (not `by-token`), `_by_token` → `by-token`, `_by_chain` → `by-chain`, `_by_pool` → `by-pool`, `_by_version` → `by-version`. Models with no `_by_*` suffix and a `date` column are `aggregate`.
- Both tags always apply together — every model gets exactly one time tag and one dimension tag.

### Tag Placement Rules

| Tag Type | Where | Mechanism |
|----------|-------|-----------|
| Lifecycle (layer-wide) | `dbt_project.yml` via `+tags` | Directory-level, covers all models in subtree |
| Lifecycle (`canonical`) | `schema.yml` via `config: tags:` | Per-model, requires human judgment |
| Entity (chain/protocol) | `dbt_project.yml` via `+tags` | Directory-level, auto-derived from path |
| Per-model overrides | `schema.yml` via `config: tags:` | For exceptions and special cases |
| Operational (existing) | SQL `{{ config(tags=[...]) }}` | **Never touch** — reserved for pipeline orchestration |

### Tag Merge Behavior

dbt tags are **additive** across all sources (SQL config, schema.yml, dbt_project.yml). A model gets the union of all tags. Adding `+tags: ["production"]` in dbt_project.yml will NOT interfere with existing `tags=["evm_core"]` in SQL config blocks. There are no conflicts.

## What query_guidance Is

2-5 sentences of critical context for one specific table. The minimum an LLM needs to avoid catastrophic query mistakes.

**Good query_guidance:**
```yaml
meta:
  domain: "agentic-payments"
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
- `domain` — which Huntress domain this table belongs to
- `query_guidance` — 2-5 sentences of expert advice (prioritize: mandatory filters, non-obvious joins, enum meanings, gotchas)

Also determine:
- Whether `group` should be set at the model level
- **What tags the model already inherits** from `dbt_project.yml` (check the chain/layer/section it lives under)
- Whether `canonical` should be added — is this THE definitive table for a topic? (e.g., the one table someone should query for Ethereum token transfers)
- Whether any entity tags are missing (e.g., protocol name not covered by directory-level tags)

### 4. Present Draft and Iterate

**Do NOT write to schema.yml yet.** Show the user the complete draft and iterate:

```
Model: ez_x402_metrics
Proposed changes:
  group: x402
  meta:
    domain: "agentic-payments"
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
- Is the domain correct?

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
      domain: "agentic-payments"
      query_guidance: >
        Daily aggregate of x402 payment metrics — one row per date...
    columns:
      - *created_on
```

**Placement convention:**
- `group:` after `name:`, before `description:`
- `config:` after `description:`, before `meta:`
- `meta:` after `config:` (or after `description:` if no config), before `columns:`
- Within `meta:`, `domain` first, then `query_guidance`

**Merge rules:**
- If `meta:` exists, add new fields alongside existing ones — never remove
- If `meta.domain` already set to a DIFFERENT value, warn and ask before overwriting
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
      domain: "<domain>"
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

When given a directory path with `--domain`:

```
/enrich-model-metadata models/projects/x402/ --domain agentic-payments
```

This is fast domain tagging — no guidance drafting, no per-model research:

1. **Find all schema.yml files** recursively in the directory
2. **If no schema.yml files exist**, warn the user — domain/meta enrichment requires schema.yml. Suggest using `/update-schema-files` to generate them, or fall back to `dbt_project.yml` for tag-only operations
3. **Validate domain** against registered list (warn on unknown)
4. **If `--group` provided**, validate against `nextgen_dbt/models/_groups.yml` (nextgen only). If group is missing from `_groups.yml`, add it (ask user for owner info)
5. **For each model** in each schema.yml: add/merge `meta.domain` (and `group` if provided)
6. **If `--tags` provided**, add tags via `config: tags:` on each model
7. **Skip models** that already have the same domain/tags set
8. **Warn on conflicts** — list any models with a different domain already set
9. **Report summary:** "Added meta.domain=agentic-payments to 7 models across 1 schema file"

### Common Domain Mappings

| Directory Pattern | Domain |
|-------------------|--------|
| `models/projects/x402/` | `agentic-payments` |
| `nextgen_dbt/models/equities/` | `equities` |
| `nextgen_dbt/models/chains/` | `crypto` |
| `models/projects/*/` (most protocols) | `crypto` |
| `models/staging/*/` | `crypto` (usually) |
| `models/metrics/` | `crypto` |

## Bulk Tagging via dbt_project.yml

For directory-wide lifecycle and entity tags, edit `dbt_project.yml` directly using `+tags`. This is the most efficient bulk approach — one line covers all models in a subtree. **No schema.yml needed** — dbt_project.yml tags apply to all models in the directory tree regardless.

### Nextgen Lifecycle Mapping

The nextgen medallion architecture maps directly to lifecycle tags:

| Directory Layer | Tag | Huntress Effect |
|----------------|-----|----------------|
| `raw/` | `+tags: ["staging"]` | 0.5x demote |
| `bronze/` | `+tags: ["intermediate"]` | 0.5x demote |
| `silver/` | `+tags: ["intermediate"]` | 0.5x demote |
| `gold/` | `+tags: ["production"]` | 1.5x boost |

Applied in `nextgen_dbt/dbt_project.yml` at each layer node under each chain/dimension.

### Nextgen Entity Tags

Chain entity tags go at the chain directory node (alongside existing `+group`):

```yaml
ethereum:
  +group: ethereum
  +tags: ["ethereum"]
  flipside:
    raw:
      +tags: ["staging"]
      +database: RAW
      ...
    gold:
      +tags: ["production"]
      +database: GOLD
      ...
```

Tags cascade to children — `gold_ethereum_blocks` gets both `["ethereum", "production"]`.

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
      domain: "crypto"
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
      domain: "crypto"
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
