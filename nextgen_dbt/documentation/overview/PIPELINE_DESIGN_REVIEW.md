# NextGen Pipeline Design Review

**Last updated:** 2026-05-14
**Owner:** Chris Rogers
**Purpose:** Evaluate the NextGen DBT system's stated design intent against its actual implementation, and serve as the triage entry point for issues that span layers.

This doc is the **system-level synthesis** that connects the architecture-spec docs in this folder (`ARCHITECTURE.md`, `OVERVIEW.md`, `DESIGN_DECISIONS.md`, etc.), the legacy↔nextgen contract in `../legacy_nextgen_mapping.md`, the Phase 2 methodology audit in `../metrics_validation/`, and the day-to-day operations runbooks in `../runbooks/` + `../operations/`. Read this first if you are new to the system; come back to it when you need to decide *which* deep-dive doc to open.

**Path convention.** Path references below are written relative to `nextgen_dbt/documentation/` (the parent of this folder), matching the convention used throughout the doc suite. So `overview/X.md` points to a sibling of this doc; a bare filename like `legacy_nextgen_mapping.md` points to the documentation root.

---

## 0. How to use this doc

### Who this is for

| Reader | Read sections |
|---|---|
| **New engineer** onboarding to NextGen | §1, §2, §3, §12 — then jump to `overview/ARCHITECTURE.md` |
| **On-call** triaging a parity failure or pipeline alert | §9 (triage tree), then the linked deep-dive |
| **Migration owner** preparing legacy cutover | §10 (risks), §11 (operating envelope), §13 of `legacy_nextgen_mapping.md` |
| **Reviewer** assessing whether a PR upholds system invariants | §3 (load-bearing patterns), §4 (self-healing), §8 (variable reference) |
| **Customer-success owner** explaining metric definitions | §5 (metric arch), §6 (stablecoin focus), `legacy_nextgen_mapping.md` §4 |

### What this doc **is**

- A statement of the system's design intent, paired with the implementation evidence that grounds each claim.
- A map of how the layers connect: per-chain Gold → unified core/evm → metric cubes → quality hub.
- A triage entry point for symptoms whose root cause may live in a different layer than the symptom.
- A registry of known risks, in-flight fixes, and coverage gaps relevant to cutover readiness.

### What this doc **is not**

- It does **not** duplicate `overview/ARCHITECTURE.md` (directory structure + medallion details), `overview/DESIGN_DECISIONS.md` (the canonical "why" for hash-based change detection, materialization choices, etc.), or `overview/INCREMENTAL_STRATEGY.md` (the deep dive on lookback windows and merge strategies). It points to them.
- It does **not** replace `legacy_nextgen_mapping.md` (per-metric / per-table legacy contract) or the per-chain reports under `migration_validation_reports/chains/`.
- It does **not** replace operational runbooks. For *what to do* when `#data-alerts` fires, see `operations/parity_failures_slack_triage.md`.

### Cadence

This doc is evergreen. Update it when:

- A load-bearing design pattern is added, removed, or substantially changed (§3).
- A new self-healing mechanism lands (§4).
- A migration phase closes or a cutover criterion shifts (§10, §13).
- An entry in §8 (variable reference) is added, renamed, or its default flips.

---

## 1. The intent statement

> **NextGen DBT is an intelligent self-healing pipeline that combines many blockchains into one core pipeline, uses smart detection to conditionally run either incrementals or full refreshes by chain, has the ability to detect new dimension changes and conditionally back fill data, and then calculates metrics in a robust and efficient manner. We are focused on stablecoin metrics right now.**
> — system owner, 2026-05-13

Decomposed into five testable properties:

| # | Property | Where implemented | Where validated |
|---|---|---|---|
| **P1** | Many blockchains, one core pipeline | `macros/config/evm_chains_config.sql:19` + `macros/evm/build_evm_union_all_sql.sql` | `quality_hub/comparison/vw_comparison_*` |
| **P2** | Smart detection → conditional incremental / full-refresh per chain | `models/core/evm/fact_evm_decoded_events.sql:80-189` + `:241-280` (Phase 1b execute block) | `vw_migration_validation_watermarks` |
| **P3** | Dim-change detection + conditional backfill | `macros/incremental/create_detected_events_bridge.sql` + `macros/snowflake/hooks/update_metadata_recency.sql` | `vw_migration_validation_watermarks` + `metadata_recency` table |
| **P4** | Robust + efficient metric calculation | `models/metrics/cubes/*.sql` (production) + `models/metrics/parity/*.sql` (legacy methodology) | `tests/metrics/compare_<chain>_stablecoin_volume.sql` + `quality_hub/comparison/` |
| **P5** | Stablecoin-first | `macros/metrics/get_stablecoin_contracts.sql` + `token_asset_class='stablecoin'` filter | `tests/metrics/stablecoin_universe_drift.sql` |

The remainder of this doc walks each property with implementation evidence, then surfaces the gaps.

---

## 2. Architecture at a glance

### 2.1 Full stack

```
                                  ┌──────────────────────────────────────────────────────────┐
                                  │  Per-chain Gold tables (one per chain × VM × source)     │
                                  │  gold_<chain>_blocks/transactions/events/traces          │
                                  │  - models/chains/<vm>/<chain>/<source>/gold/*.sql        │
                                  └──────────────────────────┬───────────────────────────────┘
                                                             │ UNION ALL via build_evm_union_all_sql()
                                                             │ driven by evm_chains_config()
                                                             ▼
                                  ┌──────────────────────────────────────────────────────────┐
                                  │  Unified per-VM facts                                    │
                                  │  fact_evm_blocks/transactions/events/traces              │
                                  │  - models/chains/evm/_all/fact_evm_*.sql                 │
                                  └──────────────────────────┬───────────────────────────────┘
                                                             │ INNER JOIN gold_events_metadata
                                                             ▼
                                  ┌──────────────────────────────────────────────────────────┐
                                  │  Core (decoded + extracted artifacts)                    │
                                  │  fact_evm_decoded_events     (decode UDF)                │
                                  │  fact_evm_token_transfers    (extraction + pricing)      │
                                  │  fact_evm_native_transfers   (ETH-only today)            │
                                  │  fact_evm_address_balances   (cumulative balance_raw)    │
                                  │  - models/core/evm/*.sql                                 │
                                  └──────────────────────────┬───────────────────────────────┘
                                                             │ LEFT JOIN dims (decimals, pricing,
                                                             │ protocol, labels)
                                                             ▼
                                  ┌──────────────────────────────────────────────────────────┐
                                  │  Enrichment + Labeling views (view-only, always fresh)   │
                                  │  vw_evm_token_transfers_enriched                         │
                                  │  vw_evm_token_transfers_labeled                          │
                                  │  vw_evm_address_balances_enriched / _labeled             │
                                  └──────────────────────────┬───────────────────────────────┘
                                                             │ Aggregate at metric grain
                                                             ▼
                                  ┌──────────────────────────────────────────────────────────┐
                                  │  Metric cubes (two families)                             │
                                  │  agg_daily_token_transfer_metrics    (production, raw)   │
                                  │  parity_agg_daily_token_transfer_metrics (legacy method) │
                                  │  + symbol/chain/address/per-VM siblings                  │
                                  │  + weekly/monthly rollups                                │
                                  │  - models/metrics/cubes/ + models/metrics/parity/        │
                                  └──────────────────────────┬───────────────────────────────┘
                                                             │
                                            ┌────────────────┴─────────────────────┐
                                            ▼                                      ▼
                ┌──────────────────────────────────────┐    ┌───────────────────────────────────┐
                │  Customer-facing reads               │    │  Quality Hub (three-way compare) │
                │  ez_metrics / dashboards / API       │    │  legacy A / parity B / nextgen C │
                │                                       │    │  - models/quality_hub/*.sql       │
                └──────────────────────────────────────┘    └───────────────────────────────────┘
```

### 2.2 Layer responsibilities

| Layer | What it produces | What it must NOT do |
|---|---|---|
| **Per-chain Gold** (`models/chains/<vm>/<chain>/<source>/gold/`) | Chain-specific facts with `additional_chain_metadata` VARIANT for non-universal columns | Carry chain-specific business logic; pack legacy compatibility columns; drop columns that other chains use |
| **Unified per-VM** (`models/chains/evm/_all/`) | Cross-chain UNION ALL of per-chain Gold, automatic chain inclusion | Pre-filter chains; transform values; add joins |
| **Core** (`models/core/evm/`) | Decoded + extracted artifacts (no dim classifications on base table) | Store `event_type`, `event_category`, decimals, pricing, labels on base tables — these belong in views |
| **Enrichment/Labeling views** (`vw_*`) | Dim-resolved columns (decimals, pricing, labels, protocol identity) | Materialize — views must stay views to remain fresh |
| **Metric cubes** (`models/metrics/cubes/` + `models/metrics/parity/`) | Aggregated metrics at well-defined grain | Apply branch-specific filters at the cube layer — branch filtering happens at the consumer/view layer |
| **Quality Hub** (`models/quality_hub/`) | Daily snapshots of legacy-vs-parity-vs-nextgen comparisons for trending | Replace point-in-time tests — both surfaces are needed |

The **strict separation** of "what is materialized" from "what is view-resolved" is the single most important invariant in the system. See §3 Pattern 2.

---

## 3. The five load-bearing design patterns

Each pattern below has the structure:
- **What it solves** — the problem this pattern exists to address.
- **Where it lives** — file:line citations.
- **Why it matters** — the failure mode if the pattern is broken.

If a PR is touching any of these areas, the reviewer must verify the pattern is preserved.

### 3.1 Pattern 1 — Per-VM unified facts via config-driven UNION ALL

**What it solves.** A downstream query against `fact_evm_events` must transparently include all enabled EVM chains without listing them. New chains get full historical load on first run; existing chains get a 3-day incremental.

**Where it lives.**
- `nextgen_dbt/macros/config/evm_chains_config.sql:19` — `evm_chains_config()` macro, the source of truth for which chains exist + which `fact_types` are enabled per chain (`blocks`, `events`, `traces`, `transactions`).
- `nextgen_dbt/macros/evm/build_evm_union_all_sql.sql` — the consumer. At parse time, queries `{{ this }}` for the set of chains already present in the target; emits per-chain SELECT blocks with the right incremental filter (no date filter for new chains; 3-day lookback for existing chains).
- `nextgen_dbt/models/chains/evm/_all/fact_evm_*.sql` — the consumers of the macro (one file per fact type).

**Why it matters.** This is **how new chains land in `fact_evm_*` without code changes downstream**. The classic anti-pattern is per-chain fact tables (`fact_ethereum_transfers`, `fact_arbitrum_transfers`, …) — every new chain forces a downstream rewrite. The macro-driven UNION inverts that: list the chain in `evm_chains_config()` with the right `enabled_facts`, and the next incremental ingests it.

**Failure mode if broken.** If `build_evm_union_all_sql` is bypassed (e.g., a downstream consumer reads per-chain Gold directly), adding a new chain becomes an N-place edit and the system loses its "one core pipeline" property. **Reviewer test:** any new downstream model should read from `fact_evm_*` or one of its derivatives, never from `gold_<chain>_*` directly.

### 3.2 Pattern 2 — Materialization boundary: immutable facts + view-resolved dims

**What it solves.** A dim fix (a corrected token decimal, a new stablecoin classification, a relabeled CEX address, a re-derived event category) should be visible to consumers *immediately* without re-decoding billions of rows. A per-row reclassification should not trigger a full pipeline rebuild.

**Where it lives.**
- `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql` — base table stores **only** the decode artifact: `decoded_log`, `event_name`, `topic_0`, `itc`, `block_*`, `transaction_hash`. No `event_type`, no `event_category`, no `event_subtype`.
- `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql` — base table stores **only** extraction artifacts: `from_address`, `to_address`, `amount_raw`, `event_name`, `event_subtype`. No `event_type`, no `event_category`, no decimals, no pricing.
- `nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql` — view resolves decimals (`amount_native`), pricing (`amount_usd`, `price_usd`), token identity (`token_symbol`, `token_asset_class`), protocol identity (via `gold_protocol_contracts`).
- `nextgen_dbt/models/core/evm/vw_evm_token_transfers_labeled.sql` — view adds address labels, EOA flags, P2P classification.

**Why it matters.** This is what makes the system "self-healing for dims." A symbol rename, a price correction, a CEX address relabel — all immediately reflected by querying the view. No base-table rebuild required. Pattern 4 (output-hash suppression) is meaningful *because* of this boundary: it lets detection skip a backfill when only view-resolved columns would change.

**Failure mode if broken.** If a dim column gets promoted to the base table, then every dim fix triggers a base-table rebuild — the very cost the architecture was designed to avoid. **Reviewer test:** before merging an ALTER on `fact_evm_decoded_events` or `fact_evm_token_transfers`, ask: *would this column change when an upstream dim row changes?* If yes, it belongs in a view, not the base table.

The current materialization boundary (Bolton SA9 ratified):

| Model | Materialized columns | View-resolved columns |
|---|---|---|
| `fact_evm_decoded_events` | (none — pure decode artifact) | `event_name`, `event_type`, `event_category`, `event_subtype` |
| `fact_evm_token_transfers` | `event_name`, `event_subtype` | `event_type`, `event_category`, decimals, pricing, labels, protocol classification |

### 3.3 Pattern 3 — Detection bridge: solving parse-time vs execute-time

**What it solves.** dbt models render twice: once at parse time (when `incremental_predicates` is captured into the model's compiled `config()`) and once at execute time (when the model body runs). Self-healing detection has to *query* the database to find new dim entries — but you can't put a `run_query()` result into `incremental_predicates` because that config is locked before any query runs.

**Where it lives.**
- `nextgen_dbt/macros/incremental/create_detected_events_bridge.sql` — the bridge factory. Creates a **session-scoped temporary table** populated with `(topic_zero, itc)` pairs that need historical backfill. The table is created at execute time, in the Phase 1b block, *before* the model body runs.
- `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql:280` — instantiates the bridge as `_de_detected_events`.
- `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql:274` — instantiates as `_tt_detected_events`.
- `nextgen_dbt/macros/incremental/build_chain_event_date_pred_filter.sql` — emits the `incremental_predicates` SQL. References the bridge as a **SQL subquery** (`OR (topic_0, itc) IN (SELECT ... FROM _de_detected_events)`), which Snowflake resolves at DELETE time.

**Why it matters.** Both the CTE filter (source SELECT) AND the DELETE predicate reference the **same bridge table** via static SQL. The parse-time pred filter SQL is *correct* because the subquery is parse-stable — it doesn't care what's *in* the temp table at parse time, because the table is read at execute time. One table, two consumers, zero drift between them. The bridge survives the parse/execute split.

**Failure mode if broken.** If the CTE and the DELETE pred reference different sources for "events to backfill," they drift. Symptom: rows get inserted but not deleted (duplicates) OR rows get deleted but not re-inserted (data gaps). Both have happened historically in delete+insert incremental models; the bridge is the systematic fix.

**Reviewer test:** any new self-healing flow that needs to widen *both* the CTE input *and* the DELETE scope based on a query result should use the bridge pattern. See also `nextgen_dbt/CLAUDE.md` "How Detection Works (when enabled)" and `models/core/evm/CLAUDE.md` "Parse-Time vs Execute-Time".

### 3.4 Pattern 4 — Output-hash suppression

**What it solves.** A dim entry's `effective_start_ts` advances any time the SCD2 dim row is replaced — even if the replacement only changed a column that *doesn't* affect base-table output (e.g., an `event_type` rename when `event_type` is view-resolved). Naive detection would backfill on every dim refresh, defeating the materialization boundary.

**Where it lives.**
- Inline in `fact_evm_token_transfers.sql` Phase 1b execute block — the detection `NOT EXISTS` subquery compares the current SCD2 version's `tt_output_hash` against the prior version's. The hash is built from `event_name + event_subtype` only (the columns the base table actually materializes). If the hash is unchanged, the row is suppressed from `detected_event_topics` even though `effective_start_ts` is fresh.
- `nextgen_dbt/CLAUDE.md` "Materialization Boundary" — documents the decision rule: *if no base-table column would change, skip the backfill.*

**Why it matters.** This is the optimization that lets the team make `event_type` / `event_category` changes safely without forcing a multi-TB rebuild. The view will reflect the new classification on the next query; the base table doesn't need to know.

**Failure mode if broken.** If `tt_output_hash` includes a view-resolved column, every dim refresh triggers an unnecessary backfill — the system loses self-healing efficiency. Conversely, if `tt_output_hash` omits a column that *is* on the base table, the system fails to detect a real change and silently serves stale data.

**Reviewer test:** when adding a column to either side of the materialization boundary, audit `tt_output_hash` to match. The hash composition must be: `{exactly the columns on the base table that are derived from the dim being detected}`.

### 3.5 Pattern 5 — Full-refresh protection + warehouse tiering

**What it solves.** `--full-refresh` on `fact_evm_token_transfers` or `fact_evm_decoded_events` drops billions of rows and re-decodes from scratch — a TB-scale operation that takes hours and racks up credits. A casual operator (or a misconfigured Dagster job) should not be able to trigger this by accident.

**Where it lives.**
- `models/core/evm/fact_evm_decoded_events.sql:313` — model carries the `protect_from_full_refresh` tag.
- `models/core/evm/fact_evm_token_transfers.sql:314` — same tag.
- Macros gated by `allow_full_refresh_evm_decoded_events` / `allow_full_refresh_evm_token_transfers` — bare `--full-refresh` without the per-model var silently downgrades to a 3-day incremental.
- `dynamic_warehouse_prehook('LOWER', 'UPPER')` in each model — swaps warehouse on `flags.FULL_REFRESH` so legitimate full-refresh runs land on the larger warehouse without manual override.

**Why it matters.** Combined, these mean:
- An *accidental* `--full-refresh` is a no-op.
- A *deliberate* `--full-refresh` (with the var set) automatically lands on the larger warehouse.
- A 3-day incremental lands on the smaller warehouse without manual intervention.

The warehouse-tiering side of the pattern extends to per-chain pools (`NEXTGEN_<CHAIN>_<SIZE>`) so a runaway chain can't starve others. See `nextgen_dbt/CLAUDE.md` "Warehouse Tiers" for the full inventory.

**Failure mode if broken.** A removed `protect_from_full_refresh` tag means the next `--full-refresh` (intentional or otherwise) silently triggers a multi-hour rebuild. **Reviewer test:** any change to the `config()` block of these two models must preserve the tag, and any new TB-scale model should consider adding it.

---

## 4. Self-healing system, end to end

§3 covered the *pattern* of self-healing. This section covers the *mechanisms* — what the system actually detects, what it does about it, and where each mechanism lives.

### 4.1 What "self-healing" means here

A pipeline is "self-healing" when, given **upstream change** (new chain, new dim entry, reclassified event, corrected dim value), it **automatically converges to the correct output** without operator intervention — within bounded time and cost. Specifically the system must:

1. **Detect** that the upstream changed.
2. **Decide** whether the change affects materialized output (vs view-resolved).
3. **Re-materialize** only the affected rows, not the whole table.
4. **Advance** the watermark so the next run doesn't re-process the same change.

Detection without #2 (output check) wastes cost. Detection without #3 (surgical re-mat) wastes time. Detection without #4 (watermark) creates an infinite loop.

### 4.2 Chain detection

**Gate:** `enable_chain_detection` (default **true**).

**Where:** `fact_evm_decoded_events.sql:102-123`, `fact_evm_token_transfers.sql:80-101`. Both run the same shape in Phase 1b:

```sql
-- Pseudocode
existing_chains  = SELECT DISTINCT chain FROM {{ this }}
source_chains    = SELECT DISTINCT chain FROM <upstream source>
new_chains       = source_chains - existing_chains
fully_backfill_chains += new_chains
```

**Effect.** New chains get appended to `fully_backfill_chains` at parse-time (via Jinja list mutation). The widened list reaches the CTE filter via `build_chain_in_clause()`. The CTE pulls the full history for the new chain; the DELETE predicate is bounded by `unique_key IN (staging)` so existing-chain rows are unaffected.

**Why this is safe even though pred filter is parse-time-locked:** A new chain has zero existing rows in the target table. Even though `incremental_predicates` was locked before chain detection ran, the DELETE scope is `unique_key IN (staging)` — and there are no rows with `chain = <new_chain>` to delete. The CTE-side widening drives the INSERT; the missing DELETE-side widening is a no-op. See `models/core/evm/CLAUDE.md` "Parse-Time vs Execute-Time" for the full proof.

### 4.3 Event detection (dim-change detection)

**Gate:** `enable_event_detection` (default **false**).

**Why default false:** event detection runs additional queries (watermark lookup, NOT EXISTS comparison against prior SCD2 version, topic fetch). On a normal incremental, the lookback already covers recent changes. Detection is meant for the **slower drift case**: a dim entry added/changed yesterday whose effects need to propagate to historical rows. Operations typically schedules a daily detection run rather than firing it on every incremental.

**Where:** `fact_evm_decoded_events.sql:126-189`, `fact_evm_token_transfers.sql:104-217`.

**Flow** (Phase 1b execute block, when enabled):
1. Look up `MIN(synced_through_ts)` across `only_run_chains` from `CORE.REGISTRY.metadata_recency`.
2. Run a `NOT EXISTS` subquery against `gold_events_metadata`'s SCD2 history. Detected if: (a) `effective_start_ts > synced_through`, (b) `is_current = TRUE`, (c) (for token_transfers) `event_category = 'token_transfer'`, AND (d) `tt_output_hash` differs from the prior SCD2 version's hash (Pattern 4 suppression).
3. **Ratio-based rebuild check** (§4.5): if `detected_count / total_dim_count > 0.5`, skip detection — the dim was full-refreshed, not organically updated. Proceed with lookback-only.
4. Otherwise, fetch `(topic_zero, itc)` for the detected events.
5. **Orphan cleanup** (token_transfers only, §4.6): also fetch topics whose prior SCD2 version was `token_transfer` but current version is not.
6. Materialize the bridge table (`_de_detected_events` / `_tt_detected_events`) with the union of manual `fully_backfill_events` + detected + orphans.
7. The CTE filter pulls all historical rows matching the bridge; the DELETE predicate scopes accordingly.
8. Post-hook: advance `synced_through_ts` to `MAX(effective_start_ts)` per chain.

### 4.4 Watermarks — `CORE.REGISTRY.metadata_recency`

**Source of truth.** One row per `(dimension_name, consumer_model, chain)`. `synced_through_ts` is the latest `effective_start_ts` from the source dim that this consumer has processed.

**Updated by:** `nextgen_dbt/macros/snowflake/hooks/update_metadata_recency.sql` (113 lines). Invoked as a post-hook:

```sql
update_metadata_recency('events_metadata', 'decoded_events', 'GOLD.EVENTS_METADATA.events',
                        only_run_chains, enable_var='enable_event_detection')
```

(Quoted from `fact_evm_decoded_events.sql:309`.)

**Two-mode advancement:**
- **Event detection enabled:** watermark advances to `MAX(effective_start_ts)` across the dim.
- **Event detection disabled:** watermark advances **only for new/epoch chains** (chains where `synced_through_ts = '1970-01-01'`), so they don't get re-detected on every run. Existing chains' watermarks **freeze** so they pick up where they left off when detection re-enables.

**Operational implication.** If a chain shows `synced_through_ts` stuck on an old date, `enable_event_detection` is off — that's expected. If `last_synced_at` is stale relative to today, the consumer model hasn't run at all (or is silently failing).

**Diagnostic query:**

```sql
-- Watermark status for all consumers
SELECT consumer_model, chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
ORDER BY consumer_model, chain
LIMIT 200;
```

### 4.5 Ratio-based rebuild detection

**Problem.** A dim full-refresh advances `effective_start_ts` on every row simultaneously. Naive detection would see 300K+ "new" topics and try to put them all in an IN clause — blowing past Snowflake's 200K-element limit AND triggering a backfill against the entire dim.

**Solution.** Before fetching topic_zeroes, compute `detected_count / total_dim_count`. If > 50%, treat as a rebuild: skip detection entirely, proceed with lookback-only, and let the post-hook advance the watermark past the rebuild timestamp. Next run sees a current watermark and resumes steady-state detection.

**Where:** inline in `fact_evm_decoded_events.sql` and `fact_evm_token_transfers.sql` Phase 1b. Search for `detected_count` or `total_dim_count`.

**Operational implication.** After a deliberate dim rebuild, the *first* run of decoded_events/token_transfers will SKIP detection (correct), advance the watermark, and report no new topics processed. The *second* run resumes normal detection. If the rebuild was unintentional, the operator has one run to notice and recover.

### 4.6 Orphan cleanup (token_transfers only)

**Problem.** A topic that *used* to be classified as `event_category = 'token_transfer'` but no longer is needs its old rows **removed** from `fact_evm_token_transfers`. Otherwise the base table carries ghost rows pointing at events that aren't transfers anymore.

**Solution.** Phase 1b queries the dim's SCD2 history for `(prior version: event_category='token_transfer') AND (current version: event_category != 'token_transfer')`. Those `topic_zero` values get added to the bridge table; the DELETE predicate sweeps them up. INSERT side returns zero rows for those topics (because the WHERE clause requires the current `event_category = 'token_transfer'`), so the net effect is a delete-only.

**Where:** `fact_evm_token_transfers.sql` Phase 1b. Grep for `orphan` in the execute block.

**Why decoded_events doesn't need this:** `fact_evm_decoded_events` is the *output* of the decode UDF; it doesn't filter on event_category, so a topic re-classified away from token_transfer still belongs in decoded_events (and the materialization-boundary view will reflect the new classification when queried).

### 4.7 Stablecoin asset-class detection (`_sc_detected_contracts`)

**Problem.** A token's `asset_class` is updated to `'stablecoin'` long after it started trading. The metric cubes need to backfill that token's historical rows.

**Solution.** A second bridge table at the metrics layer, mirroring the decoded_events / token_transfers pattern but at the contract grain. `_sc_detected_contracts` is materialized in Phase 1b of `agg_daily_token_transfer_metrics` and consumed by both the CTE filter and the DELETE predicate. Independent watermark `token_transfer_metrics` in `metadata_recency`.

**Where:** `models/metrics/cubes/agg_daily_token_transfer_metrics.sql` (search for `_sc_detected_contracts`). Gated by `enable_stablecoin_detection` (default **true** as of PR #4195).

### 4.8 Auto-backfill on chain rollout (`apply_metrics_chain_presence_detection`)

**Problem.** When `metrics_enabled_chains()` adds a new chain (Phase B of the gate-macro lifecycle), the metric cubes need to backfill that chain's full history — but the operator shouldn't have to remember `--vars '{"fully_backfill_chains": ["<chain>"]}'`.

**Solution.** `nextgen_dbt/macros/incremental/apply_metrics_chain_presence_detection.sql` (84 lines). Called immediately before each gated cube's `config()` block. At parse time, queries `SELECT DISTINCT chain FROM {{ this }}`; any chain in `only_run_chains` not already in the target gets appended to `fully_backfill_chains`. The widened list reaches both the CTE filter and the `incremental_predicates` DELETE.

Per-cube invocation:

```jinja
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}
```

**Caveat: chainless cubes.** `agg_daily_token_metrics_symbol` and `agg_daily_token_metrics_symbol_transfer_type` have **no `chain` column** on the target — they disambiguate via `contract_address`. The detection macro is **omitted** for these; the source-CTE-side gate (`build_chain_in_clause` on `vw_evm_token_transfers_labeled.chain`) restricts output adequately. See `models/metrics/cubes/__per_vm_cubes_design.md` for the convention.

### 4.9 What's not self-healing (gaps)

This is the honest list — features that *aren't* self-healing today, with severity for triage.

| Gap | Where | Severity | Note |
|---|---|---|---|
| Event detection default off | Both core models | **High** | Means dim changes only propagate to historical rows on scheduled detection runs. Re-evaluate before legacy cutover. |
| Weekly/monthly rollup cubes omit detection bridge | `agg_weekly_*`, `agg_monthly_*` in `models/metrics/cubes/` | **Low** | 49-day lookback assumed sufficient; older reclassifications require manual `--full-refresh`. |
| MoveVM token_transfers has no detection | `models/core/movevm/` | **Low-Medium** | Relies on lookback only. Acceptable while MoveVM volume is small; revisit when usage grows. |
| Quality hub doesn't surface dim-rebuild events | `models/quality_hub/migration_validation/` | **Low** | Ratio detection silently kicks in. No alert if it happens unexpectedly. |
| `market_maker` classification cascade unfixed | Bronze classification | **Medium** | PR #4125 fixed `cex_*`; the parallel fix for `market_maker` is pending. Causes residual nextgen-over-legacy bias on `p2p` + `all` branches. |
| Partition pruning on token_transfers | `fact_evm_token_transfers` | **High** | INNER JOIN to `gold_events_metadata` above the WHERE clause defeats partition pruning on the 3-day lookback (~0% pruned vs 87% on address_balances). Documented in `models/core/evm/CLAUDE.md` §Materialization Boundary. |

---

## 5. Metric architecture

§4 covered the *core* layer. This section covers the layer above — how metrics get calculated from the labeled views.

### 5.1 Two cube families

NextGen ships **two parallel cube families** for transfer metrics:

| Family | Path | Filters applied at cube layer | Consumed by |
|---|---|---|---|
| **Production** (raw flow) | `models/metrics/cubes/agg_*.sql` | None — labeled_transfer_type values stay distinct rows | Customer-facing reads, dashboards, API |
| **Parity** (legacy methodology) | `models/metrics/parity/parity_*.sql` | Legacy methodology inline — see §5.1.1 | Parity tests + quality_hub comparison views |

**Why both:** the production cube serves customers with the *correct* (nextgen-native) semantics. The parity cube serves dual-run validation: re-applying legacy methodology lets the team prove nextgen matches legacy *under legacy's own assumptions* before the cutover flips. Once the cutover completes, the parity family can be deprecated.

**Same source data, different filters.** Both cubes read the same `vw_evm_token_transfers_labeled` view. They differ only in which rows pass through.

#### 5.1.1 Legacy methodology filters (post-PR #4516 split)

The legacy methodology is encoded as two per-branch macros (the split was the bug-fix in PR #4516 — see `legacy_nextgen_mapping.md` §10a for context):

| Macro | What it does |
|---|---|
| `nextgen_dbt/macros/comparison/legacy_all_filter.sql` (101 lines) | **Minimal** — `amount_usd_legacy > 0` only. Mirrors `stablecoin_metrics_all.sql:16` empirically. **Legacy `_all` INCLUDES self-transfer + intra-CEX/MM rows** — the prior universal-filter chain incorrectly excluded them, causing the 7.7-14% `_all`-branch drift Joanna's decomp surfaced 2026-05-13. |
| `nextgen_dbt/macros/comparison/legacy_p2p_filter.sql` (129 lines) | **Strict** — COALESCE-to-1 for missing prices, NULL/zero filter, self-transfer filter, intra-CEX/MM exclusion (same-`application_id` pairs only). Mirrors `p2p_stablecoin_transfers.sql:18,111` + `waterfall_stablecoin_prices.sql:39` + `intra_cex_tx_filter`. |

The parity cube applies `legacy_all_filter` at the cube layer. Branch-specific filters (e.g., `labeled_transfer_type = 'p2p'`) are applied at the **consumer view layer** (`vw_comparison_stablecoin_transfer_volume_p2p`) — not at the cube. This means the cube preserves the full row population for both branches, and the view's filter selects.

See the in-code comments at `models/metrics/parity/parity_agg_daily_token_transfer_metrics.sql:30-58` for the full rationale.

### 5.2 Cube grain and the 14-value `labeled_transfer_type` enum

**Grain** (production + parity siblings): `(block_date, artemis_chain_id, contract_address, token_asset_class, labeled_transfer_type)`.

**Unique key:** `metric_hash` (MD5 over the grain tuple, excluding `token_symbol` which is SCD2-resolved display-only).

**The 14-value enum** (post-PR #4111, see `models/metrics/cubes/__stablecoin_metric_branches.md`):

| Value | Semantic |
|---|---|
| `p2p` | EOA-to-EOA, no contract intermediates |
| `cex_deposit`, `cex_withdrawal`, `cex_internal` | One leg or both legs on a CEX |
| `defi_deposit`, `defi_withdrawal`, `defi_internal` | DeFi protocol participation |
| `bridge_transfer` | Cross-chain bridge leg |
| `mint`, `burn` | Supply-side events (excluded from transfer volume; tracked separately) |
| `contract_to_contract`, `wallet_to_contract`, `contract_to_wallet` | Generic flows where neither side is classified |
| `uncategorized` | Fallback. Should be empty in steady state; non-empty is a coverage tripwire. |

The cube stores **one row per (date, chain, contract, asset_class, label)** — so 14 possible rows per (date, chain, contract). Sum-additive metrics (`transfer_volume_usd`, `transfer_count`) aggregate cleanly across labels at consumer time.

### 5.3 Branch semantics (all / p2p / artemis)

Three branches consume the same cubes / views differently:

| Branch | Filter | Source layer |
|---|---|---|
| **`all`** | `labeled_transfer_type NOT IN ('mint', 'burn')` | Cube (sum-additive metrics) + labeled view (distinct counts) |
| **`p2p`** | `labeled_transfer_type = 'p2p'` | Cube + labeled view |
| **`artemis`** | `NOT (from_category_id='mev' OR to_category_id='mev') AND NOT (two-sided same-app intra-CEX/MM) AND labeled_transfer_type NOT IN ('mint','burn')` | **Labeled view only** — grain collapse drops the label dims the artemis filter needs |

The artemis branch can't be expressed at the cube layer because the cube grain doesn't include `from_category_id`, `from_sub_category_id`, `from_application_id`. Consumer queries that need artemis must read `vw_evm_token_transfers_labeled` directly.

### 5.4 Distinct counts come from labeled views, not cubes

`COUNT(DISTINCT from_address)` is **not sum-additive** across `labeled_transfer_type` rows — a sender active in both `p2p` and `cex_deposit` on the same date+contract would double-count if summed from the cube.

Therefore:
- **Sum-additive metrics** (volume, count): read from the cube.
- **Distinct-count metrics** (unique_senders, unique_receivers, unique_transactions): read from the labeled view at the legacy grain (with the same legacy methodology filters applied inline).

This split is the reason `legacy_nextgen_mapping.md` §4 has two source columns per metric — it's not a bug, it's a sum-additivity constraint.

### 5.5 Supply-impact flags (mint/burn/release/deposit, non-exclusive)

Beyond the 14-value transfer type, the cubes carry **four supply-impact flags**:
- `is_supply_increase_mint`, `is_supply_decrease_burn`
- `is_supply_increase_release`, `is_supply_decrease_deposit`

Reasons:
- `mint`/`burn` capture pure supply changes (typically address 0x00…0).
- `release`/`deposit` capture treasury/reserve flows — `release` from reserve to circulation, `deposit` from circulation to reserve. These don't change total supply but change **circulating supply**, which is the relevant denominator for many stablecoin metrics.

**Critically, these flags are NOT mutually exclusive** (Bolton SA5):
- A bridge-mint can fire both `is_supply_increase_mint = TRUE` AND `is_supply_increase_release = TRUE`.
- A burn-to-treasury can fire both `is_supply_decrease_burn = TRUE` AND `is_supply_decrease_deposit = TRUE`.

Consumers must verify exclusivity for their chain + transfer context before summing across flags. See `models/metrics/cubes/__supply_impact_metrics.md` for the full taxonomy.

### 5.6 Rollup cubes (weekly/monthly)

**Source:** additive metrics SUM from the daily sibling. Distinct-count metrics are **recomputed fresh** from the labeled view at the weekly/monthly grain — *not* summed across daily rows (which would double-count senders active on multiple days).

**Detection bridge:** **OMITTED** for rollups. 49-day lookback assumed sufficient for organic reclassifications; older changes require manual `--full-refresh`.

**Status:** weekly/monthly rollups are `enabled=false` today (spec ready per plan §1.9; not yet scheduled for production).

### 5.7 Symbol-grain cubes (chainless caveat)

`agg_daily_token_metrics_symbol` and `agg_daily_token_metrics_symbol_transfer_type` have **no `chain` column** in the grain. They disambiguate via `contract_address` (each chain's stablecoin deployment is at a distinct address). The chain-presence detection macro is **omitted** because `SELECT DISTINCT chain FROM {{ this }}` would parse-fail on a chainless target — the source-CTE-side gate restricts output adequately.

**Known caveat (#4267):** Multi-distinct `token_symbol` rows on the same `(date, contract, asset_class)` are latent at expanded cross-chain scope. Defensively patched via `MAX(token_symbol)` in SELECT and exclusion from `metric_hash`. Currently 0 dups in production; monitored.

### 5.8 Per-VM cubes

The metric cubes are replicated per-VM where the per-VM facts are available:

| VM | Daily cube |
|---|---|
| EVM | `agg_daily_token_transfer_metrics` |
| SVM | `agg_daily_svm_token_transfer_metrics` |
| MoveVM | `agg_daily_movevm_token_transfer_metrics` |
| NEARVM | `agg_daily_nearvm_token_transfer_metrics` |
| TVM | `agg_daily_tvm_token_transfer_metrics` |
| XRPL | `agg_daily_xrpl_token_transfer_metrics` |

Same grain, same column set, same warehouse-tiering pattern — but per-VM warehouse pools so a single runaway VM can't starve others. See `models/metrics/cubes/__per_vm_cubes_design.md` for the design.

**Coverage status (2026-05-14):** SVM shipped to parity; others vary in coverage. Family D in `legacy_nextgen_mapping.md` §14.2 (SVM core unified) is still unwired for `compare_to_legacy` bindings.

---

## 6. Stablecoin focus

### 6.1 Universe filter (cheat filter v1)

Every production + parity cube applies `token_asset_class = 'stablecoin'` as a CTE-layer WHERE clause. This is the **v1 cheat filter** per plan §1.4 — it restricts the cube population to stablecoin contracts, keeping daily cube rows in the ~300K range instead of the full token-universe ~10M range.

When the cheat filter is lifted (Phase 3+), the `_sc_detected_contracts` bridge (§4.7) handles retroactive backfills for tokens reclassified to stablecoin.

### 6.2 `get_stablecoin_contracts(chain)` macro

`nextgen_dbt/macros/metrics/get_stablecoin_contracts.sql` (22 lines):

```jinja
{% macro get_stablecoin_contracts(chain_name) %}
    select lower(contract_address) as contract_address
    from {{ ref('gold_protocol_contracts') }}
    where chain = '{{ chain_name }}'
      and asset_class = 'stablecoin'
      and is_current = true
{% endmacro %}
```

This is the **canonical stablecoin universe** for parity tests + the `<CONTRACT_LIST>` placeholder in the `dbt_parity` Dagster asset. Reads from `gold_protocol_contracts` (the dim), filters by `is_current = TRUE` (SCD2-current row), lowers addresses to match cube + labeled-view discipline.

### 6.3 Peg-currency awareness (USD vs FX-pegged)

`token_asset_class = 'stablecoin'` covers ~91% USD-pegged + ~9% FX-pegged + commodity-backed. FX-pegged tokens (EUR, GBP, JPY, …) drive daily volume via FX rates, not stablecoin demand; they pollute headline "stablecoin volume" if naively summed.

A consumer-applied filter is available via `token_peg_currency = 'USD'` from `gold_protocol_contracts`. The plan calls for dedicated `usd_stablecoin_*` metrics (not yet shipped). Until then, dashboards intending to chart USD-pegged volume must apply the filter at query time.

### 6.4 Universe drift test

`nextgen_dbt/tests/metrics/stablecoin_universe_drift.sql` compares the legacy universe (distinct `contract_address` in `fact_<chain>_stablecoin_metrics_all` over a 7-day lookback) against the nextgen universe (`gold_protocol_contracts` where `asset_class = 'stablecoin' AND is_current = TRUE`). Reports `(chain, set_origin, contract_address)` for any contract present in only one side.

Expected steady state: small symmetric differences (dim leads legacy by ~1 week on new listings; lags legacy by ~1 week on deprecations). Asymmetric or large drift gates the §13 cutover.

See `legacy_nextgen_mapping.md` §6 for the full triage of universe drift findings.

### 6.5 Phase 2: legacy methodology audit (`metrics_validation/`)

The `documentation/metrics_validation/` directory is a separate, **Phase 2 multi-lens audit** of legacy methodology (post-PR #4516). It addresses a deeper question than the universe drift: *what does legacy methodology actually do, per chain, per metric?* — investigated through four parallel lenses (legacy archaeology, nextgen architecture, cross-chain anchor, implementation path).

Read `metrics_validation/README.md` for the audit's structure. Findings from that audit may add new filters or new bridge entries to the parity cube methodology macros over time. This is the active work currently driving improvements to the `legacy_*_filter` macros.

---

## 7. Quality Hub — three-way comparison

§1–6 covered the production pipeline. This section covers the **validation surface** that lets the team measure how close nextgen is to legacy.

### 7.1 Three-way vocabulary

```
A: legacy   — actual legacy fact table (e.g., fact_<chain>_stablecoin_metrics_all)
B: parity   — legacy methodology applied to nextgen-priced data (parity cube)
C: nextgen  — raw nextgen flow (production cube)
```

Three diff axes:

| Axis | What it measures | When it spikes |
|---|---|---|
| **A vs B** (legacy vs parity) | Pure methodology gap — same data, different filters | Methodology bug in parity macros |
| **A vs C** (legacy vs nextgen) | Combined data + methodology gap | Universe drift, classification drift |
| **B vs C** (parity vs nextgen) | Pure data gap — same methodology, different filter sets | Internal classification drift |

See `models/quality_hub/migration_validation/CLAUDE.md` for the dispatch.

### 7.2 Materialized comparison cubes

`models/quality_hub/comparison/`:

| Model | Grain | Purpose |
|---|---|---|
| `vw_comparison_stablecoin_transfer_volume_all` | (date, chain, contract) | A/B/C volume on `_all` branch |
| `vw_comparison_stablecoin_transfer_volume_p2p` | same | A/B/C volume on `_p2p` branch |
| `vw_comparison_stablecoin_transfer_count` | same | A/B/C transfer count |
| `vw_comparison_stablecoin_dau` | (date, chain) | A/B/C unique senders |
| `vw_comparison_stablecoin_supply` | (date, chain) | A/B/C supply |
| `vw_comparison_stablecoin_tokenholder_count` | (date, chain) | A/B/C holder count |
| `vw_comparison_chain_contract_date_enriched` | (date, chain, contract) | UI-facing enrichment view (token_symbol + protocol identity) |
| `agg_comparison_chain_contract_date` | (run_date, date, chain, contract, metric) | Wide-form daily snapshot |
| `agg_comparison_chain_date` | (run_date, date, chain, metric) | Chain-grain rollup |
| `agg_comparison_homepage` | (run_date, metric, chain) | Latest status + 30d breach count |

### 7.3 Migration validation summary

`models/quality_hub/migration_validation/`:

| Model | What it does |
|---|---|
| `vw_migration_validation_a_c_agreement` | Per (date, chain) `agreement_rate` on headline metric |
| `vw_migration_validation_coverage_shape` | (date, chain) `b_only`, `c_only` counts — surfaces universe / coverage gaps |
| `vw_migration_validation_three_way_token_transfer` | All three axes for token transfers (per contract) |
| `vw_migration_validation_three_way_dau` | All three axes for DAU |
| `vw_migration_validation_parity_cube_diff` | B vs C (parity vs nextgen) drilldown |
| `vw_migration_validation_watermarks` | Reads `CORE.REGISTRY.metadata_recency`; surfaces watermark age |
| `vw_migration_validation_null_rates` | NULL rates per cube column |
| `vw_migration_validation_audit_findings` | Pending PR #4088 — currently 0-row scaffold |
| `agg_migration_validation_summary` | Rolls up signals into (run_date, signal_key, grain_keys_hash, status) |

### 7.4 What quality hub solves that tests don't

| | Macro-based tests (`tag:legacy_comparison`) | Quality Hub |
|---|---|---|
| **Verdict** | Point-in-time PASS/FAIL on the most recent run | Daily snapshot of values + diffs + status |
| **Persistence** | Test results don't persist between runs | Materialized tables — slice/trend over time |
| **Drilldown** | One diff axis at a time | Three axes (A-B, A-C, B-C) on the same row |
| **Trending** | Manual log inspection | `agg_comparison_homepage.days_in_breach_30d` |
| **Cost** | Gated by `var('run_legacy_comparison', false)` — zero in normal CI | Runs daily on schedule; warehouse `NEXTGEN_EVM_XL` |

The two surfaces are **complementary**, not redundant. Tests provide blast-radius detection during dual-run; the hub provides the trend signal for cutover go/no-go.

### 7.5 Coverage today

| Coverage | Status |
|---|---|
| ETH-only Phase 1 stablecoin metrics | **Live** |
| Multi-chain Phase 2 widening | **Pending** (filter change, not grain change) |
| SVM stablecoin parity (Family D) | **Not wired** — needs unique_key reconciliation |
| Dimension drift signals (Family C) | **Partial** — watermark age only; no token_symbol NULL trends, no dim rebuild events |
| Non-stablecoin metrics | **Out of scope** for v1 |

See `legacy_nextgen_mapping.md` §14.2 for the full family inventory.

---

## 8. Variable reference

Every dbt var that controls behavior, with default and effect. Pass via `--vars '{...}'`.

### 8.1 Detection gates

| Var | Default | Effect | Models |
|---|---|---|---|
| `enable_chain_detection` | `true` | Auto-detects new chains in source and appends to `fully_backfill_chains` | `fact_evm_decoded_events`, `fact_evm_token_transfers` |
| `enable_event_detection` | `false` | Watermark-based dim-change detection + orphan cleanup + watermark advancement | `fact_evm_decoded_events`, `fact_evm_token_transfers` |
| `enable_stablecoin_detection` | `true` | Asset-class reclassification detection at metrics layer (`_sc_detected_contracts` bridge) | `agg_daily_token_transfer_metrics`, `parity_agg_daily_token_transfer_metrics` |

### 8.2 Chain scope

| Var | Default | Effect |
|---|---|---|
| `only_run_chains` | `[]` (uses chain-gate macro default) | Restrict CTE + DELETE to named chains — AND-wrap outside the OR-group |
| `fully_backfill_chains` | `[]` | Force full-history reprocessing for named chains — OR-clause inside the OR-group |

**Combined usage:** `--vars '{"only_run_chains": ["base"], "fully_backfill_chains": ["base"]}'` = all-time base-only rebuild that doesn't touch other chains.

See `nextgen_dbt/CLAUDE.md` "Chain-Scope Conventions" for full precedence rules.

### 8.3 Event scope

| Var | Default | Effect |
|---|---|---|
| `fully_backfill_events` | `[]` | Force full-history reprocessing for `[{"topic_zero": "0x...", "itc": 2}]` pairs |
| `fully_backfill_contracts` | `[]` | (token_transfers only) Force full-history reprocessing for named contract addresses |

### 8.4 Time window

| Var | Default | Effect |
|---|---|---|
| `lookback_days` | `3` (core models), `7` (metric cubes), `49` (rollup cubes) | Override incremental lookback window |
| `backfill_start_date` | `none` | (metric cubes) Constrain backfill lower bound |
| `backfill_end_date` | `none` | (metric cubes) Constrain backfill upper bound |

### 8.5 Full-refresh protection

| Var | Default | Effect |
|---|---|---|
| `allow_full_refresh_evm_decoded_events` | `false` | Must be `true` for `--full-refresh` to actually full-refresh decoded_events |
| `allow_full_refresh_evm_token_transfers` | `false` | Same for token_transfers |

Without the var, `--full-refresh` silently runs a 3-day incremental.

### 8.6 Validation

| Var | Default | Effect |
|---|---|---|
| `run_legacy_comparison` | `false` | Enables every `compare_to_legacy` test binding + per-chain stablecoin parity tests. All 40+ bindings on `models/core/evm/schema.yml` and the per-chain Gold bindings are gated by this. |

### 8.7 Operational

| Var | Default | Effect |
|---|---|---|
| `override_warehouse` | none | Override Snowflake warehouse for the run — bypasses `dynamic_warehouse_prehook` selection |
| `target` | profile default | Standard dbt target (`prod` for production runs; nextgen has **no separate dev schema** — every run is prod; do not pass `--target prod` because it's redundant and noisy in logs) |

---

## 9. Triage playbook

When something goes wrong, start here. Each row points to the deep-dive doc.

### 9.1 Symptom → likely cause matrix

| Symptom | Likely cause | First-pass diagnostic | Doc to read |
|---|---|---|---|
| Parity test FAIL on a stablecoin metric | Universe drift OR methodology drift OR data drift | Run `stablecoin_universe_drift` test for the chain; if drift, fix `gold_protocol_contracts` | `legacy_nextgen_mapping.md` §6 + `metrics_validation/` |
| `dbt_parity` Slack alert | See above + see whether it's `_all` or `_p2p` | Check `agg_comparison_homepage.days_in_breach_30d` for the metric × chain | `operations/parity_failures_slack_triage.md` |
| New chain not showing up in `fact_evm_events` | Missing from `evm_chains_config()` or `enabled_facts` doesn't include the fact type | `grep -n <chain> macros/config/evm_chains_config.sql` | `overview/CROSS_CHAIN_UNIFIED_ARCHITECTURE.md` |
| New chain not showing up in metric cubes | Missing from `metrics_enabled_chains()` (Phase B not yet expanded) | `grep -n <chain> macros/config/evm_chains_config.sql` near line 103 | `nextgen_dbt/CLAUDE.md` "Gate-macro lifecycle" |
| New event signature decoded but not in `fact_evm_token_transfers` | Either decoded_events hasn't run, or event_detection is off and historical hasn't backfilled | Check `CORE.REGISTRY.metadata_recency` for both consumers' watermarks | `nextgen_dbt/CLAUDE.md` "Detection System" |
| `unique_senders` doesn't match between cube and labeled view | Expected — sum-additivity violation. Read distinct counts from labeled view, not cube | n/a | §5.4 of this doc |
| Watermark frozen on existing chain | `enable_event_detection` is off (expected). Watermarks only advance for new chains when detection disabled | Check `vw_migration_validation_watermarks` | §4.4 of this doc |
| Detection appears to backfill the entire dim | Dim was full-refreshed; ratio detection should skip. If it didn't skip, that's a bug | Check Phase 1b execute block log output | §4.5 of this doc |
| `--full-refresh` silently did nothing | `allow_full_refresh_*` var was not set (this is correct behavior — Pattern 5 working as intended) | n/a | §3.5 of this doc |
| Compile-time error "no such ref" in a per-chain Gold model | Chain not in `evm_chains_config()` with the right `enabled_facts` | `grep <chain> macros/config/evm_chains_config.sql` | `overview/CHAIN_FACT_TABLE_DIRECTORY.md` |
| Test on chain table runs on `NEXTGEN_TESTING_MEDIUM`, slow | Missing per-test `config.snowflake_warehouse` + `config.where` | Read the model's own `snowflake_warehouse` and pin matching | `nextgen_dbt/CLAUDE.md` "Tests on Chain Tables" |
| `mint_volume_usd` + `release_volume_usd` both > 0 on the same row | Non-exclusive supply impact flags (bridge-mint pattern) | Confirm via supply-impact flag definitions | `models/metrics/cubes/__supply_impact_metrics.md` |
| Stablecoin volume on chain X looks huge — driven by an EUR token | FX-pegged token in stablecoin universe | Filter `token_peg_currency = 'USD'` at query time | §6.3 of this doc |
| Symbol cube unique_hash collision | Multi-distinct `token_symbol` on same `(date, contract)` | Already defensively patched (MAX(token_symbol), excluded from hash); shouldn't recur | §5.7 of this doc |
| Run timed out, no data changed, no error | External browser auth session expired during multi-hour run | Re-authenticate (`snow sql -c artemis -q "SELECT 1;"`) and retry; safe — staging table not written | `nextgen_dbt/CLAUDE.md` "Long-Running Prod Runs" |

### 9.2 Decision tree for stablecoin metric divergence

```
Stablecoin metric value differs between legacy and nextgen
│
├─ Is the contract in the universe of BOTH legacy and nextgen?
│  ├─ NO (universe drift) → fix gold_protocol_contracts (seed) → re-run universe_drift test
│  │   See: legacy_nextgen_mapping.md §6 + tests/metrics/stablecoin_universe_drift.sql
│  │
│  └─ YES → continue
│
├─ Is the value gap on a specific labeled_transfer_type?
│  ├─ cex_deposit / cex_withdrawal / cex_internal → expected on p2p branch (legacy filters via intra_cex_tx_filter)
│  │   See: legacy_nextgen_mapping.md §3a + §10a item 1
│  │
│  ├─ Concentrated on bridge_transfer → bridge architecture fix #4188 pending
│  │   See: legacy_nextgen_mapping.md §10a item 6
│  │
│  └─ Spread across labels → continue
│
├─ Is A-vs-B large but B-vs-C small?
│  → Methodology drift. Audit the legacy_*_filter macros.
│  See: macros/comparison/legacy_all_filter.sql + legacy_p2p_filter.sql + metrics_validation/
│
├─ Is A-vs-B small but B-vs-C large?
│  → Data drift. Internal classification has changed.
│  See: vw_migration_validation_parity_cube_diff + metrics_validation/nextgen_architecture/
│
└─ Both A-vs-B and B-vs-C large?
   → Both methodology and data. Triage methodology first (it's deterministic),
     then re-run B-vs-C with the corrected methodology.
```

---

## 10. Known risks & in-flight work

This is the **active risk register**. Update when items resolve or new ones emerge.

### 10.1 Risk register (prioritized)

| # | Risk | Sev | Where | Status / linked issue |
|---|---|---|---|---|
| 1 | Partition pruning gap on `fact_evm_token_transfers` (~0% pruning on 3-day lookback due to pre-WHERE JOIN to `gold_events_metadata`) | **High** | `models/core/evm/fact_evm_token_transfers.sql` | Documented in `models/core/evm/CLAUDE.md`; not yet fixed |
| 2 | `enable_event_detection` default off means self-healing for dim changes is opt-in | **High** | `fact_evm_decoded_events.sql:92`, `fact_evm_token_transfers.sql:70` | Re-evaluate before legacy cutover |
| 3 | `market_maker` classification cascade unfixed (parallel to cex_* fix #4125) | **Medium** | Bronze classification stage | Tracked in `legacy_nextgen_mapping.md` §10a + §3a |
| 4 | Quality hub Phase 1 ETH-only | **Medium** | `models/quality_hub/*` views | Phase 2 multi-chain widening is filter change |
| 5 | SVM parity (Family D in `legacy_nextgen_mapping.md` §14.2) is unwired | **Medium** | `models/core/svm/` | Needs unique_key reconciliation |
| 6 | Non-EVM detection parity weaker than EVM (MoveVM has no detection at all) | **Low-Medium** | `models/core/movevm/` | Acceptable while MoveVM volume small |
| 7 | Weekly/monthly rollup cubes omit detection bridge | **Low** | `agg_weekly_*`, `agg_monthly_*` | 49-day lookback assumed sufficient; revisit if late retroactive reclassifications matter |
| 8 | Bridge architecture fix (#4188) pending | **Low** | bridge classification logic | Tracked in `legacy_nextgen_mapping.md` §10a item 6 |
| 9 | USD vs FX-pegged stablecoins not bifurcated in dedicated metrics | **Low** | metric cubes | Consumer-applied filter works; dedicated `usd_stablecoin_*` metrics not yet shipped |
| 10 | Production-vs-parity cube semantic gap can confuse direct cube consumers | **Low** | cube schema.yml docs | Could add explicit `meta` block marking each cube as "raw flow" vs "legacy methodology" |
| 11 | Symbol-cube multi-distinct `token_symbol` (latent at cross-chain scope) | **Low** | `agg_daily_token_metrics_symbol*` | Defensively patched via MAX + exclusion from hash; monitored |
| 12 | dim-rebuild events not surfaced in quality hub | **Low** | `models/quality_hub/migration_validation/` | Ratio detection works silently; no alert if it triggers |

### 10.2 Recently resolved

| Item | Resolution | PR |
|---|---|---|
| `_all` branch ~7.7-14% nextgen-under-legacy drift | Split `apply_legacy_methodology_filters` into per-branch macros: `legacy_all_filter` (minimal) + `legacy_p2p_filter` (strict) | #4516 |
| Three-way migration validation transfer metrics | Added `vw_migration_validation_three_way_token_transfer` + `_dau` for A/B/C drill-down | #4517 |
| Quality-hub comparison view warehouse swap | Comparison-group warehouse moved from `ANALYTICS_XL` to `NEXTGEN_EVM_XL` for VM-pool isolation | #4509 |
| Reset metadata recency macro | Added canonical `reset_metadata_recency` macro + skill for per-chain watermark reset | (current PR cycle) |

### 10.3 Migration cutover readiness (§13 of `legacy_nextgen_mapping.md`)

Flipping parity tests from `severity: warn` to `severity: error` requires:

- [ ] All 26 chains × 3 branches × 5 metrics passing for ≥ 14 consecutive days
- [ ] Universe drift bounded per-chain (`legacy_only` count ≤ N, defined in the operations runbook)
- [ ] Supply reconciliation (#4070) v1 deployed and passing
- [ ] Self-transfer filter (#4071) merged into artemis branch
- [ ] Customer-facing dashboards switched to NextGen sources
- [ ] Sign-off from Chris + customer-success owner

**Open structural prerequisites** (this doc's read of cutover blockers, not yet in the §13 checklist):

- [ ] Decide whether `enable_event_detection` flips to `true` for the cutover window (Risk #2)
- [ ] Phase 2 quality hub multi-chain widening (Risk #4) — without it, the "14 consecutive days passing" criterion is single-chain
- [ ] `market_maker` cascade fix (Risk #3) — pending residual `p2p` + `all` drift bias

---

## 11. Operating envelope

### 11.1 Per-VM warehouse pools

Per-VM pools prevent any one runaway VM from starving others. See `nextgen_dbt/CLAUDE.md` "Warehouse Tiers" for the full inventory. High-level:

| Pool | Pattern | Notes |
|---|---|---|
| EVM | `NEXTGEN_EVM_<SIZE>` chain-agnostic + `NEXTGEN_<CHAIN>_<SIZE>` per-chain | Most chains use the agnostic pool; large chains (ETH, Tron) carry dedicated warehouses |
| SVM | `NEXTGEN_SOLANA_<SIZE>` | SMALL default; XL on full-refresh; 2XL for manual catch-up |
| NEARVM | `NEXTGEN_NEAR_<SIZE>` | LARGE default (NEAR upstream is 3-5× Solana scale); 2XL on full-refresh |
| Tests | `NEXTGEN_TESTING_MEDIUM` | Project-wide default; **NOT** sized for TB-scale chain-table tests — those need per-test pinning to the model's own warehouse |

### 11.2 Full-refresh gates (recap)

Two per-model gates on the core layer:
- `--vars '{"allow_full_refresh_evm_decoded_events": true}' --full-refresh` actually runs full-refresh.
- `--vars '{"allow_full_refresh_evm_token_transfers": true}' --full-refresh` actually runs full-refresh.

Bare `--full-refresh` on either silently downgrades to a 3-day incremental.

### 11.3 Long-running prod runs

Snowflake external-browser auth can time out mid-run. For runs expected to take >1 hour:
- Re-authenticate immediately before kickoff (`snow sql -c artemis -q "SELECT 1;"`).
- Consider splitting via `only_run_chains` (2-3 chains per run).
- Failed runs are safe to retry — the target table + watermarks are untouched until the final DELETE+INSERT step.

See `nextgen_dbt/CLAUDE.md` "Long-Running Prod Runs".

---

## 12. Glossary

| Term | Meaning |
|---|---|
| **Per-chain Gold** | Materialized fact tables under `models/chains/<vm>/<chain>/<source>/gold/`. One per chain × VM × source. |
| **Unified per-VM facts** | UNION ALL of per-chain Gold across all chains of one VM. Lives in `models/chains/<vm>/_all/`. |
| **Core fact** | `fact_evm_decoded_events`, `fact_evm_token_transfers`, etc. — the decoded/extracted layer above unified per-VM facts. |
| **Materialization boundary** | The rule that base tables store extraction artifacts only; dim-driven enrichment is view-resolved. |
| **Detection bridge** | A session temp table that bridges parse-time `incremental_predicates` SQL with execute-time detection results. |
| **Output-hash suppression** | MD5 of base-table-projected columns; if hash unchanged across SCD2 versions, suppress backfill (because view will reflect change without re-mat). |
| **Watermark** | `synced_through_ts` in `CORE.REGISTRY.metadata_recency` — the latest `effective_start_ts` from a dim that a consumer has processed. |
| **Ratio detection** | If `detected_count / total_dim_count > 0.5`, treat as a dim rebuild and skip detection — prevents detection storms. |
| **Production cube** | `agg_*` cubes in `models/metrics/cubes/` — raw nextgen-native flow, no legacy filters baked in. |
| **Parity cube** | `parity_*` cubes in `models/metrics/parity/` — re-apply legacy methodology on nextgen-priced data, for dual-run validation. |
| **Three-way comparison** | A (legacy) vs B (parity) vs C (nextgen) — quality hub vocabulary. |
| **labeled_transfer_type** | 14-value enum classifying every token transfer (`p2p`, `cex_deposit`, `mint`, etc.). |
| **Branch** | One of `all`, `p2p`, `artemis` — filter regimes applied at the consumer/view layer on top of `labeled_transfer_type`. |
| **Supply-impact flag** | One of `is_supply_increase_mint`, `is_supply_decrease_burn`, `is_supply_increase_release`, `is_supply_decrease_deposit`. **Not mutually exclusive** — bridge-mint fires both `mint` + `release`. |
| **Cheat filter** | `token_asset_class = 'stablecoin'` applied at cube CTE layer in v1. Lifted in Phase 3+ via the `_sc_detected_contracts` bridge. |
| **Universe drift** | A stablecoin contract present in legacy `_all` fact but not in `gold_protocol_contracts` (or vice versa). Surfaced by `stablecoin_universe_drift.sql` test. |
| **Family A / B / C / D** | Migration binding families in `legacy_nextgen_mapping.md` §14.2: A = core EVM, B = per-chain Gold, C = dimensions, D = core SVM (unwired). |
| **Phase 1 / 2** (quality hub) | Phase 1 = ETH-only stablecoin metrics; Phase 2 = multi-chain widening. |
| **Phase 1 / 2** (parity rollout) | Phase 1 = PR #4516 split fix; Phase 2 = `metrics_validation/` multi-lens legacy-methodology audit. |
| **`artemis_chain_id`** | Deterministic hash of `(chain, vm_type)` from `silver_chains_metadata.sql`. Surrogate FK; **do not filter by string literal** — use the readable `chain` column. |
| **EZ metric** | `ez_<name>_metrics` model — aggregated metrics. **Critical:** chains and apps use different tags (`chain_ez_metrics` vs `ez_metrics`) for Dagster ordering. |

---

## 13. Companion docs (where to read next)

| Doc | Scope | When to open |
|---|---|---|
| `legacy_nextgen_mapping.md` | Per-metric + per-table legacy↔nextgen contract; per-chain test inventory | Triaging a parity failure; adding a new metric family |
| `core_evm_pipeline_guide.md` | Deep dive on `fact_evm_decoded_events` → `token_transfers` → `address_balances` + enrichment views | Investigating an issue in one of those specific models |
| `decoded_events_token_transfers_rollout.md` | Rollout history of the detection system | Understanding why the system is structured the way it is |
| `evm_pipeline_bootstrap_guide.md` | How to bootstrap a new EVM chain end-to-end | Onboarding a new chain (also see `/onboard-nextgen-chain` skill) |
| `unified_enablement_tracking.md` | Per-chain enablement state across decoded_events / token_transfers / address_balances / native_transfers | Quick lookup of which chains are validated where |
| `gold_view_migration_proof.md` | Gold view migration completion record | Historical reference only — migration complete |
| `overview/OVERVIEW.md` | System design principles + medallion architecture overview | First read for new engineers |
| `overview/ARCHITECTURE.md` | Directory structure + medallion details + key files | Locating where a feature lives |
| `overview/DESIGN_DECISIONS.md` | The "why" for hash-based change detection, materialization choices, etc. | Understanding why a pattern is the way it is |
| `overview/INCREMENTAL_STRATEGY.md` | Lookback windows + merge strategies + delete+insert specifics | Reviewing incremental logic |
| `overview/MACROS.md` | Macro inventory + usage patterns | Finding the right macro for a new model |
| `overview/MEDALLION_ARCHITECTURE.md` | RAW → Bronze → Silver → Gold conventions per chain | Onboarding a chain or reviewing layer discipline |
| `overview/SPECIAL_CASES.md` | Chain-specific quirks (Celo L1→L2, Tron pre-decoded overrides, etc.) | When working on a specific chain |
| `overview/DIMENSIONS.md` | Dimension table inventory + SCD2 mechanics | Reviewing dim changes |
| `overview/SCHEMA_REFERENCE.md` | Gold schema column definitions per fact type | Validating that a Gold model matches the expected shape |
| `overview/CROSS_CHAIN_UNIFIED_ARCHITECTURE.md` | UNION ALL + `evm_chains_config` deep dive | Understanding how new chains land in unified facts |
| `overview/CHAIN_FACT_TABLE_DIRECTORY.md` | Inventory of every per-chain Gold fact table | Quick lookup |
| `overview/TESTING_COMMANDS.md` | Test invocation reference | Running tests locally |
| `metrics_validation/README.md` + subdirs | Phase 2 multi-lens audit of legacy methodology | When investigating a methodology drift specifically |
| `operations/parity_failures_slack_triage.md` | What to do when `#data-alerts` fires for stablecoin parity | On-call runbook for parity failures |
| `runbooks/stablecoin-coverage-gaps.md` | Known coverage gaps in stablecoin pricing | Triaging a "missing days" symptom |
| `decisions/` | Append-only architectural decision log | Confirming whether a question has been decided |
| `migration_validation_reports/chains/` | Per-chain migration reports | Investigating a specific chain's state |
| `migration_validation_reports/warehouse_sizing_reports/` | Per-chain warehouse-sizing analyses | Sizing decisions |
| `address_balances_rollout/` | Address-balances rollout history | Historical reference for the address-balances domain |
| `~/dbt/CLAUDE.md` | Repo-level critical rules + production safety | Always — these rules override everything |
| `~/dbt/nextgen_dbt/CLAUDE.md` | NextGen-specific operating discipline (warehouses, vars, chain rollout) | Always when working in nextgen |
| `~/dbt/nextgen_dbt/models/core/evm/CLAUDE.md` | Parse-time vs execute-time details + detection system mechanics | When touching the core/evm models |
| `~/dbt/nextgen_dbt/models/metrics/cubes/__stablecoin_metric_branches.md` | Branch (all/p2p/artemis) semantics | Adding a new metric or branch filter |
| `~/dbt/nextgen_dbt/models/metrics/cubes/__supply_impact_metrics.md` | Supply-impact flag taxonomy + non-exclusive rules | Working with mint/burn/release/deposit |
| `~/dbt/nextgen_dbt/models/metrics/cubes/__per_vm_cubes_design.md` | Per-VM cube design + chainless symbol-cube caveat | Adding a per-VM cube or symbol-grain cube |
| `~/dbt/nextgen_dbt/models/quality_hub/migration_validation/CLAUDE.md` | Three-way comparison vocabulary | Working in the quality hub |

---

## Appendix A — Worked example: tracing a parity drift through the system

To make the architecture concrete, here's an end-to-end trace of an actual recent issue — the `_all`-branch ~7.7-14% nextgen-under-legacy drift on USDC/USDT, resolved by PR #4516 (2026-05-13).

### A.1 Symptom

Daily `dbt_parity` Slack post reports `transfer_volume_usd` rel_diff of ~7.7% (USDC-Ethereum) and ~14% (USDT-Ethereum) on the `_all` branch over the 7-day comparison window. Direction: nextgen < legacy.

### A.2 Triage decision

Follow §9.2 of this doc:
- Contract in both universes? Yes (USDT/USDC on Ethereum are canonical stablecoins).
- Gap on specific `labeled_transfer_type`? Joanna's empirical decomposition: gap concentrated on **self-transfer + intra-CEX/MM rows**.
- A-vs-B large, B-vs-C small? Yes → methodology drift.

### A.3 Root cause

The parity cube was applying `apply_legacy_methodology_filters` **universally** — a strict filter chain (COALESCE-to-1, NULL/zero, self-transfer exclusion, intra-CEX/MM exclusion) on every row. But legacy `_all` fact (`fact_<chain>_stablecoin_metrics_all`) empirically INCLUDES self-transfer + intra-CEX/MM rows — only `_p2p` legacy fact excludes them (via `intra_cex_tx_filter` macro and friends).

So the parity cube was *over-filtering* relative to legacy `_all`, causing nextgen-under-legacy drift on the `_all` branch.

### A.4 Fix (PR #4516)

Split the methodology macro into two per-branch macros:
- `legacy_all_filter.sql` — minimal: `amount_usd_legacy > 0` only. Mirrors what `stablecoin_metrics_all.sql:16` actually does (a sum of non-null positive amounts, no exclusion).
- `legacy_p2p_filter.sql` — strict: keep the full filter chain. Mirrors `p2p_stablecoin_transfers.sql:18,111` + `intra_cex_tx_filter`.

Parity cube applies `legacy_all_filter` at the cube layer. Branch-specific filters move to the consumer view layer:
- `vw_comparison_stablecoin_transfer_volume_all` aggregates rows where `labeled_transfer_type NOT IN ('mint','burn')` — matches legacy `_all` universe.
- `vw_comparison_stablecoin_transfer_volume_p2p` aggregates rows where `labeled_transfer_type = 'p2p'` — naturally excludes mint/burn/cex_internal via the labeling taxonomy.

### A.5 What the system did right

- The drift surfaced in quality hub before customers complained (the dual-run + `agreement_rate` signal worked).
- Joanna's row-level decomposition was possible because the cube preserved label-level granularity (didn't bake in branch filters).
- The fix was localized: change two macros + one consumer view; no base-table rebuild, no data migration.

### A.6 What the system could improve

- The previous `apply_legacy_methodology_filters` macro pre-dated the empirical decomposition of legacy `_all` vs `_p2p` semantics. The legacy methodology was *assumed* to be strict universally — turned out to be branch-specific.
- A doc like `metrics_validation/legacy_methodology/` (now exists post-this-bug) would have caught the assumption earlier.

### A.7 Cross-link

- PR: #4516
- In-code rationale: `models/metrics/parity/parity_agg_daily_token_transfer_metrics.sql:30-58`
- Phase 2 audit folder: `metrics_validation/`
- Joanna's row-level trace: `~/farm-artemis-data/lumbergh/planning/2026-05-13-usde-rowlevel-trace-joanna.md` (and the cross-fleet equivalent for USDC/USDT)
