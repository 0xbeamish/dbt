---
name: create-context-guide
description: Use when creating a Huntress context guide — dbt docs blocks with frontmatter that encode cross-table reasoning, join patterns, identity resolution, and domain knowledge for LLM query routing
argument-hint: "<guide_name> [--domain equities|crypto|agentic-payments] [--tags tag1,tag2]"
---

# Create Context Guide

Creates a `{% docs %}` block with Huntress frontmatter — a domain-level knowledge document that teaches Huntress how data in a domain works. During dbt sync, Huntress extracts these guides and injects them into LLM prompts when users ask questions about that domain.

## What Context Guides Are

Context guides are **cross-table reasoning documents** — they explain how to navigate an entire data domain spanning multiple tables. They are NOT per-table descriptions (that's `meta.query_guidance` via `/enrich-model-meta`).

**Good guide content:**
- Identity resolution chains (Ticker -> VACOMPANY -> VACOMPANYID -> all VA tables)
- Cross-table join patterns and gotchas
- Mandatory filter requirements that prevent expensive scans
- Time/period conventions (fiscal vs calendar, revision dates)
- Enum meanings that aren't obvious from column names
- Data quality caveats and known gaps

**NOT for guides (put these elsewhere):**
- Column lists (belongs in model `description:`)
- Row counts (stale immediately)
- Single-table descriptions (belongs in schema.yml)
- Business context for one table (belongs in `meta.query_guidance`)

## File Format

```markdown
{% docs guide__<name> %}
---
huntress_guide: true
huntress_domain: <domain>
huntress_tags:
  - <tag1>
  - <tag2>
huntress_display_name: "<Human Readable Title>"
---
# Guide Title

## Identity Resolution
How to find entities in this domain. What keys chain across tables.

## Query Patterns
Cross-table joins, aggregation patterns, common analysis flows.

## Filter Requirements
Mandatory WHERE clauses, performance constraints, safety tiers.

## Data Quality Caveats
Known gaps, quirks, freshness guarantees.
{% enddocs %}
```

### Critical Formatting Rules

1. **Frontmatter `---` must be the very first line** after the `{% docs %}` tag (with only a newline between). No leading whitespace. Huntress's parser (`parse_guide_frontmatter`) requires this.
2. **`huntress_guide: true` is required** — without it, the doc block is ignored during sync.
3. **`huntress_domain` must match a registered domain** — `equities`, `crypto`, or `agentic-payments`. Unknown domains log warnings and the guide won't route correctly.
4. **Naming convention:** `guide__<descriptive_name>` (double underscore). The name becomes the `dbt_doc_unique_id` used for upsert tracking.
5. **One `{% docs %}` block per `.md` file** for Huntress guides (keeps things clean and discoverable).

## Workflow

### 1. Determine Guide Parameters

- **Name:** Enforce `guide__<name>` convention. If user provides just "visible_alpha", expand to `guide__visible_alpha`.
- **Domain:** Required. One of `equities`, `crypto`, `agentic-payments`.
- **Tags:** Optional but valuable. Used by Huntress for relevance ranking — guides with tags matching query result entities rank higher. Good tags: topic keywords, group names, data source names.
- **Display name:** Defaults to a human-readable version of the guide name. User can override.

### 2. Research the Domain

Gather source material — start with the richest sources:

1. **Huntress MCP (if available)** — the best starting point. If the Huntress MCP server is configured, use it to understand the domain's tables:
   - `search_entities <domain_keyword>` — find all tables in the domain area
   - `get_entity_context <table_name>` — get metadata, columns, stats, lineage, compiled SQL per table
   - `get_lineage <table_name>` — reveals cross-table relationships, upstream/downstream dependencies
   - Huntress already has row counts, column types, dbt descriptions, and lineage indexed — use this to map the domain's table relationships before reading any files
2. **Skill catalogs and docs** — search `.claude/skills/` and `docs/` for existing knowledge about this domain (data dictionaries, methodology docs, catalogs)
3. **Schema.yml files** — read model descriptions, column definitions, and tests in the relevant model area
4. **SQL files** — scan key models to understand transformations, upstream dependencies, and join logic
5. **READMEs and methodology docs** — check for `.md` files in the model directories

Extract the cross-table knowledge:
- Identity resolution chains (how do you find an entity across tables?)
- Table relationships and join keys
- Mandatory filters and safety constraints
- Enum values and data quality gotchas

### 3. Draft the Guide Content

Structure the guide with these sections (use what's relevant — not every guide needs every section):

- **Identity Resolution** — How do you find an entity? What's the key chain?
- **Table Relationships** — What are the primary join patterns?
- **Query Patterns** — Common analysis flows, aggregation patterns
- **Filter Requirements** — What must always be in the WHERE clause?
- **Period/Time Conventions** — Fiscal years, calendar alignment, revision windows
- **Enum Values** — Coded values and their meanings
- **Data Quality** — Known gaps, quirks, freshness, fraud flags

### 4. Present Draft and Iterate

**Do NOT write the file yet.** Present the full guide draft to the user for review. This is a domain knowledge document — the user knows the data better than you.

Ask:
- Does the identity resolution chain capture the real workflow?
- Are the join patterns correct and complete?
- Any filter requirements or gotchas missing?
- Is this the right level of detail? (Too much → split into multiple guides. Too little → dig deeper.)

Revise based on feedback. Repeat until the user approves.

### 5. Write the File

Place the guide at: `models/docs/guides/guide__<name>.md`

Create the `models/docs/guides/` directory if it doesn't exist. dbt auto-discovers `.md` files anywhere under `models/`.

For nextgen-specific guides, use: `nextgen_dbt/models/docs/guides/guide__<name>.md`

### 6. Verify

After writing:
1. Confirm the file exists and the frontmatter parses correctly (check that `---` is the first line of doc content)
2. Suggest running `dbt parse` or `dbt docs generate` to confirm dbt picks up the new doc block
3. Note: Huntress picks up guides on next `huntress system sync --phase dbt`

## Suggested First Guides

| Guide Name | Domain | Why First |
|-----------|--------|-----------|
| `guide__visible_alpha` | equities | Richest cross-table reasoning — consensus/actuals/metadata join chains, parameter namespaces, revision analysis |
| `guide__equity_fundamentals` | equities | CapIQ financials — GAAP vs non-GAAP, earnings transcripts, large-table safety |
| `guide__x402_payments` | agentic-payments | Self-contained domain — fraud flags, JSON arrays, 7-chain coverage |
| `guide__crypto_protocol_datahub` | crypto | Core protocol metrics — ARTEMIS_ID resolution, chain decomposition, sector arrays |
| `guide__comp_pipeline` | equities | Comparable company sets — curation joins, segment alignment |

## How Guides Route to Queries

Understanding the routing helps write better guides:

1. User asks a question → Huntress resolves entities via search
2. Entity annotations are loaded → majority domain extracted (e.g., `equities`)
3. All guides for that domain are loaded from DB
4. Guides ranked by: tag overlap with result entities (DESC), then priority (DESC), then name (ASC)
5. Top-ranked guides injected into LLM prompt as `DOMAIN CONTEXT:` section before SQL generation

**Implication:** Tags matter. If your guide is tagged `["consensus-estimates", "fundamentals"]` and the query involves tables annotated with those tags, the guide ranks higher.

## Cross-Skill Notes

- Use `/enrich-model-metadata` to tag models with `meta.domain` and per-table `query_guidance` — guides only route when entities have domain annotations
- Bulk domain tagging: `/enrich-model-metadata models/projects/x402/ --domain agentic-payments`
