---
name: enrich-model-meta
description: Use when enriching dbt models with Huntress metadata — adds meta.domain, meta.query_guidance, and group to schema.yml files. Single-model deep enrichment or bulk domain tagging by directory.
argument-hint: "<model_name | directory_path> [--domain equities|crypto|agentic-payments] [--group <name>]"
---

# Enrich Model Meta

Adds Huntress metadata to dbt models in schema.yml — `meta.domain` (routing), `meta.query_guidance` (per-table expert advice), and `group` (ownership). During dbt sync, Huntress reads these fields and creates entity annotations that drive domain-based query routing and LLM prompt enrichment.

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

Also determine if `group` should be set at the model level.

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
    meta:
      domain: "agentic-payments"
      query_guidance: >
        Daily aggregate of x402 payment metrics — one row per date...
    columns:
      - *created_on
```

**Placement convention:**
- `group:` after `name:`, before `description:`
- `meta:` after `description:`, before `columns:`
- Within `meta:`, `domain` first, then `query_guidance`

**Merge rules:**
- If `meta:` exists, add new fields alongside existing ones — never remove
- If `meta.domain` already set to a DIFFERENT value, warn and ask before overwriting
- If `group:` already set, warn and ask before overwriting
- Preserve all YAML anchors (legacy schemas use `&anchor`/`*anchor` for columns)

### 6. Verify

Read the modified file back to confirm YAML validity. Report what was changed.

## Bulk Directory Workflow

When given a directory path with `--domain`:

```
/enrich-model-meta models/projects/x402/ --domain agentic-payments
```

This is fast domain tagging — no guidance drafting, no per-model research:

1. **Find all schema.yml files** recursively in the directory
2. **Validate domain** against registered list (warn on unknown)
3. **If `--group` provided**, validate against `nextgen_dbt/models/_groups.yml` (nextgen only)
4. **For each model** in each schema.yml: add/merge `meta.domain` (and `group` if provided)
5. **Skip models** that already have the same domain set
6. **Warn on conflicts** — list any models with a different domain already set
7. **Report summary:** "Added meta.domain=agentic-payments to 7 models across 1 schema file"

### Common Domain Mappings

| Directory Pattern | Domain |
|-------------------|--------|
| `models/projects/x402/` | `agentic-payments` |
| `nextgen_dbt/models/equities/` | `equities` |
| `nextgen_dbt/models/chains/` | `crypto` |
| `models/projects/*/` (most protocols) | `crypto` |
| `models/staging/*/` | `crypto` (usually) |
| `models/metrics/` | `crypto` |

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
