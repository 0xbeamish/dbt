# NextGen DBT — CLAUDE.md

Guidance specific to the `nextgen_dbt/` project. Additive to the root `~/dbt/CLAUDE.md`.

> ## ⚠️ Default dbt target is `dev` (writes to `_DEV` mirrors, not prod)
>
> `nextgen_dbt/profiles.yml` sets `target: dev` as the default. **Any dbt command run from this project without an explicit `--target` writes to `<DB>_DEV` mirrors** (`GOLD_DEV`, `BRONZE_DEV`, `SILVER_DEV`, `RAW_DEV`, `METRICS_DEV`) — zero-copy clones of prod that are refreshed daily by Dagster. This is the intended local-dev default and is safe to use freely.
>
> - **Local CLI (bare command):** `dbt run`, `dbt build`, `dbt test`, `dbt compile` → **dev mirrors.** Safe.
> - **Local CLI, prod explicit:** add `--target prod` → writes to real prod DBs. Follow the [root CLAUDE.md "Production target safety" table](../CLAUDE.md#critical-rules) — `dbt run --target prod` against tables/incrementals requires confirmation.
> - **Dagster:** unaffected. It uses a separate `profiles.yml` at `artemis_dagster/dbt_transform/.dbt/config/profiles.yml` pinned to `target: prod`, and the Python wrapper (`run_dbt_build`) also defaults `target="prod"`. Production scheduling is never touched by changes here.
>
> See [Dev Target — `_DEV` Database Mirrors](#dev-target--_dev-database-mirrors) below for the mechanism and the expansion runbook.

## Working Directory

All dbt commands for nextgen must run from `~/dbt/nextgen_dbt/`:

```bash
cd ~/dbt/nextgen_dbt && source syncenv && dbt compile -s <model>
```

A bare command like the one above uses the default `target: dev` — see the warning above.

## Dev Target — `_DEV` Database Mirrors

`dbt run --target dev` (the default) writes to `<DB>_DEV` zero-copy clones of the prod Snowflake databases (`GOLD_DEV`, `BRONZE_DEV`, …), refreshed daily by `daily_snowflake_dev_clone_job` in the sibling `gokustats-back-end` repo. This lets devs build against near-current prod data without touching prod.

- **How the rewrite happens:** `macros/snowflake/generate_database_name.sql` appends `_DEV` to any database in the `vars.dev_clone_databases` allowlist when `target.name == 'dev'`. Other targets (`prod`, `analyticsxl`) and any DB outside the allowlist pass through unchanged.
- **Current allowlist** (in `dbt_project.yml`): `RAW`, `BRONZE`, `SILVER`, `GOLD`, `METRICS`. `CORE` and `TRANSFORM` are intentionally out (CORE because the metrics-mart consumes from it but doesn't need a dev mirror today; TRANSFORM because no downstream dbt consumers — leaf models only).
- **Dagster never sees the suffix.** It pins `target: prod` at two layers: its own `profiles.yml` and the `run_dbt_build` Python wrapper. Production runs always hit unsuffixed databases.

**When adding a model with a new `+database:` config not in the allowlist**, four things must happen for `--target dev` to work end-to-end:

1. Add the DB to `vars.dev_clone_databases` in `dbt_project.yml`.
2. Add the DB to `DATABASES_TO_CLONE` in `gokustats-back-end`'s `artemis_dagster/extract_load/misc_sources/snowflake_dev_clone/dev_clone.py`.
3. Add a per-DB block to that repo's `snowflake_dev_clone/setup/dev_clone_role.sql` (source-read grants, initial clone, ownership transfer, seed reader grants).
4. Have an admin run the new setup block in Snowflake as `ACCOUNTADMIN`.

Without steps 2-4 the daily clone job won't refresh the new DB and `dbt run --target dev` against models on it will fail because `<DB>_DEV` doesn't exist.

## Architecture Overview

```
Gold per-chain models (gold_ethereum_events, gold_ink_events, ...)
    ↓ UNION ALL via evm_chains_config()
fact_evm_events (unified)
    ↓ INNER JOIN gold_events_metadata (ABI registry)
fact_evm_decoded_events (decode UDF, delete+insert)
    ↓ INNER JOIN gold_events_metadata WHERE event_category = 'token_transfer'
fact_evm_token_transfers (extraction + pricing, delete+insert)
    ↓ LEFT JOIN gold_address_labels
vw_evm_token_transfers_labeled / vw_evm_token_transfers_asof (views)
```

### Key Design Principles

- **Dimensions are decoupled from materialization.** Base tables don't store dim classifications. Views re-join to dims for current/point-in-time truth.
- **Pricing is materialized** on token_transfers (most-queried column, hash chain makes it self-correcting).
- **Labels are NOT materialized** — resolved at query time via views (volatile, always fresh).
- **Detection is self-healing** — new/changed dim entries are automatically detected and backfilled.

## Chain Configuration

Two levels of chain control:

| Control | Scope | Where |
|---------|-------|-------|
| `evm_chains_config()` | Which chains are in unified `fact_evm_*` tables | `macros/config/evm_chains_config.sql` |
| `native_transfers_enabled_chains()` | Which chains `fact_evm_native_transfers` processes by default | `macros/config/evm_chains_config.sql` |
| `metrics_enabled_chains()` | Which chains EVM metrics-mart cubes (parity + production) process by default | `macros/config/evm_chains_config.sql` |
| `only_run_chains` var | Runtime restriction for any model — overrides macro defaults | `--vars '{"only_run_chains": ["tempo"]}'` |

**decoded_events** processes ALL chains in `fact_evm_events` by default. Use `only_run_chains` to restrict. (Historical: `token_transfers_enabled_chains()` removed PR #3517 once all 26 chains were validated. `address_balances_enabled_chains()` removed PR #3795 once all 27 chains were validated.)

**token_transfers** processes ALL chains by default (gate removed PR #3517). Use `only_run_chains` to restrict.

**native_transfers** defaults to `native_transfers_enabled_chains()` (currently `['ethereum']`). Use `only_run_chains` to override.

**Metrics-mart cubes** (`agg_daily_evm_*_metrics_*`, `agg_weekly_evm_*_metrics_*`, `agg_monthly_evm_*_metrics_*`) default to `metrics_enabled_chains()` (currently `['ethereum']`). Use `only_run_chains` to override. Chain-presence detection (see "Auto-backfill on chain rollout" below) kicks in automatically when a new chain joins the list.

**FQN convention (Chris ratify Option C tg 4182, 2026-05-15):** every metrics model materializes to `METRICS.<VM>.<table>` — dedicated `METRICS` database, per-VM schemas mirroring the canonical `GOLD.<chain>.fact_blocks` shape. EVM cubes (incl. parity siblings and breakdown views) → `METRICS.EVM.*`; per-VM cubes → `METRICS.<VM>.*` (SVM / MOVEVM / NEARVM / TVM / XRPL); cross-VM shared (`dim_metric_catalog`) → `METRICS.SHARED.*`. dbt model NAMES retain the `_<vm>_` infix for dbt-side uniqueness (e.g. `agg_daily_evm_supply_metrics_chain_contract`); the operator-facing Snowflake table name strips the infix via `alias=` (so the model resolves to `METRICS.EVM.daily_supply_metrics_chain_contract`). The infix discipline mirrors the chains pattern (`gold_ethereum_blocks` + `alias="fact_blocks"` → `GOLD.ETHEREUM.fact_blocks`). Synthesis + lens docs: `lumbergh/planning/2026-05-15-metrics-tier-naming-{synthesis,peter,bolton,slydell,samir}.md`.

**Rollout order:** Enable in `evm_chains_config()` first → validate Gold models → run decoded_events (with `only_run_chains` for new chain) → validate token_transfers → run metrics-mart cubes with `--vars '{"only_run_chains": ["<chain>"], "fully_backfill_chains": ["<chain>"]}'` for first-time backfill (or rely on chain-presence detection if cube is already gated) → validate parity → add chain to `metrics_enabled_chains()` list.

### Gate-macro lifecycle (`metrics_enabled_chains()`)

Three-phase rollout discipline, identical to the precedent set by `token_transfers_enabled_chains()` and `address_balances_enabled_chains()`:

- **Phase A — start restrictive:** macro returns `['ethereum']`. Cubes default to ETH-only output. Operators add chains explicitly via `--vars '{"only_run_chains": [<chain>]}'` for ad-hoc test runs.
- **Phase B — expand per ratification:** as each additional chain ratifies its parity surface, append to the macro list. The chain-presence detection macro auto-backfills the new chain's history on the next incremental.
- **Phase C — remove macro:** when all chains in `evm_chains_config()` are validated, **delete the `metrics_enabled_chains()` macro body**. Consumers fall back to `var('only_run_chains', [])` empty default → all-chains by default. Leave a tombstone comment in `evm_chains_config.sql` (same pattern as the two prior gates) so future readers can find the lifecycle history.

The consumer pattern at the top of each gated cube:

```jinja
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}
```

Runtime var wins; macro default applies only when the var is empty.

### Auto-backfill on chain rollout (`apply_metrics_chain_presence_detection`)

Companion macro at `macros/incremental/apply_metrics_chain_presence_detection.sql`. Called immediately before each gated cube's `{{ config(...) }}` block:

```jinja
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}
```

At parse time, queries `SELECT DISTINCT chain FROM {{ this }}`; any chain in `only_run_chains` not already in the target gets appended to `fully_backfill_chains`. The widened list reaches both the CTE filter and the `incremental_predicates` DELETE (because the mutation happens BEFORE the `config()` block locks the predicate at parse time — see `models/core/evm/CLAUDE.md` "Parse-Time vs Execute-Time"). Net effect: when `metrics_enabled_chains()` flips from `['ethereum']` to `['ethereum', 'base']`, the next incremental loads base's full history automatically — no manual `--vars '{"fully_backfill_chains": ["base"]}'` needed.

Chainless target caveat: the symbol-grain cubes (`agg_daily_evm_transfer_metrics_symbol`, `agg_daily_evm_transfer_metrics_symbol_transfer_type`) have no `chain` column on the target table — they disambiguate via `contract_address`. The detection macro is **omitted** for these; the source-CTE-side gate restricts output adequately. Same applies to any future cube authored at a chainless grain.

## Chain-Scope Conventions (`only_run_chains` + `fully_backfill_chains`)

The fleet uses two complementary chain-scope vars across core/evm models, metrics-mart cubes, and parity tests. Same names, same semantics, two different operational meanings:

| Var | Semantic | What it does at runtime |
|-----|----------|------------------------|
| `only_run_chains` | **Restrict** — partition pruning AND-clause | Limits *both* CTE staging *and* DELETE predicate to the named chains. Output rows are scoped to that set; Snowflake prunes other chains' partitions. |
| `fully_backfill_chains` | **Force-backfill** — OR-clause widening | Widens *both* CTE staging *and* DELETE predicate to pull *all history* for the named chains, in addition to the standard lookback window for the rest. Output replaces those chains' historical rows wholesale. |

**Combined usage** (Chris validation msg 923 — works under incremental):

```bash
# All-time ETH-only rebuild — restricts to ETH AND force-backfills ETH history.
# CTE: stages ETH rows from beginning of time. DELETE: removes existing ETH rows
# (dbt's delete+insert bounds DELETE by unique_key IN staged, so non-ETH untouched).
# INSERT: writes the full ETH history.
dbt run --select <cube> --target prod \
  --vars '{"only_run_chains": ["ethereum"], "fully_backfill_chains": ["ethereum"]}'
```

`fully_backfill_chains=['ethereum']` alone (without `only_run_chains`) widens staging to all-of-ETH-history, and the DELETE predicate widens correspondingly — but other chains' rows go through the standard lookback path. That's the "force-backfill ETH but keep stable cadence on other chains" shape.

`only_run_chains=['ethereum']` alone produces ETH-only output for the lookback window (no other chains pulled into staging or the DELETE scope). Useful for chain-targeted catch-up runs after enabling a chain in `token_transfers_enabled_chains()`.

### Where the implementation lives

| Layer | File | What it does |
|-------|------|--------------|
| Predicate (DELETE) | `macros/incremental/build_chain_date_pred_filter.sql` + `build_chain_date_range_pred_filter.sql` | Emits `dbt_internal_dest.<date> ... [OR LOWER(chain) IN (fully_backfill)] AND LOWER(chain) IN (only_run)` for the `incremental_predicates` config. `date_column` configurable for rollup cubes (`week_start_date` / `month_start_date`). |
| CTE (staging) | `macros/incremental/build_chain_in_clause.sql` (helper) + inline Jinja per cube | Emits `LOWER(<prefix>chain) IN (...)` for inline use. Cubes apply `fully_backfill_chains` as OR-clause inside the bridge OR-group, `only_run_chains` as AND-clause OUTSIDE the OR-group (so chain scope binds across lookback + bridge-detected contracts; AND-before-OR precedence trap avoided). |
| Union construction (core/evm only) | `macros/evm/build_evm_union_all_sql.sql` | Filters chains at the per-chain Gold UNION ALL level. Path-A-equivalent for the core/evm fact stack. |
| Per-chain dim test scope | `tests/metrics/stablecoin_universe_drift.sql` | `legacy_chains` list filtered by `only_run_chains` Jinja-conditionally — same canonical pattern. |

### Var precedence with the cubes' macros

Cubes apply `only_run_chains` AND-wrap *outside* the date+bridge OR-group. The macros emit symmetric SQL on the predicate side via outer parens. Bridge contracts respect `only_run_chains` because the AND-wrap is the outermost filter; `fully_backfill_chains` widens *inside* that wrap, so it's already chain-restricted by the outer AND when both are set.

Both vars use `LOWER(chain)` on emit (predicate + CTE) and `chain | lower` on input values (defensive against case variance in Bronze upstream and case-insensitive caller usage).

### `chain` vs `artemis_chain_id` — filter convention

Cubes (and the labeled views feeding them) carry two chain-related columns:

- **`chain`** — readable slug (`'ethereum'`, `'polygon'`, `'arbitrum'`). **The canonical filter + display column.** Reach for this whenever you want to filter or group by a specific chain.
- **`artemis_chain_id`** — deterministic hash of `(chain, vm_type)`, computed in `silver_chains_metadata.sql`. Hash-opaque values (e.g. `'73a93f37027f1e0ef...'`). Immutable surrogate FK for joins to `dim_chains_metadata`. Filtering requires the literal hash — `WHERE artemis_chain_id = 'ethereum'` returns zero rows because the string `'ethereum'` is not what's stored, the hash is. Use `chain` for human-readable filters; use `artemis_chain_id` only when you already hold a resolved hash (e.g. carried through from `dim_chains_metadata`).

This convention is consistent with `vw_evm_token_transfers_labeled.chain` and the parity-test macros. The `metric_pair.nextgen.query` strings in `contracts/metrics_parity_index.yml` follow the same pattern.

### Validation — fail-loud on misuse (PR #4944)

The three list-typed chain-scope vars (`only_run_chains`, `fully_backfill_chains`, `fully_backfill_contracts`) are enforced at compile time by two layers of validation. **Bare-string `--vars` payloads, mappings, and typo'd chain names now fail loud at `dbt compile`** rather than silently producing zero-row output via Jinja character-iteration over the bare string.

**Layer 1 — shape (`require_string_list` / `require_string_list`):**
- Empty string / `none` / `[]` → `[]` (the "all chains" sentinel; same as before)
- list / tuple → identity (still a list)
- bare string (`"ethereum"`) → **compiler error** with corrective `--vars` hint
- mapping (`{"ethereum": true}`) → **compiler error** with corrective hint
- anything else (int, float, …) → **compiler error**

**Layer 2 — enum (`validate_chain_names` / `validate_contract_addresses`):**
- Chains: validated at parse time against `all_chains_config()` — the union of `evm_chains_config()` + 6 per-VM siblings (svm / movevm / nearvm / tvm / cosmos / xrpl). 36 canonical names total.
- Contracts: validated at execute time against `protocol_contracts_seed.csv`. Parse-time call sites (config blocks) skip validation.
- Empty list = no-op (the "all chains" sentinel skips validation).

**Canonical caller pattern at every model var-read site:**

```jinja
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{% set fully_backfill_contracts = require_string_list(var('fully_backfill_contracts', []), 'fully_backfill_contracts') %}
{% do validate_contract_addresses(fully_backfill_contracts, 'fully_backfill_contracts') %}
```

**`apply_metrics_chain_presence_detection` caveat:** this macro mutates `fully_backfill_chains` in place via `.append()` — the canonical parse-time-widening mechanism. Calling `require_string_list` *inside* the macro would return a new list and break the mutation propagation. Callers normalize at the var-read site BEFORE invoking the macro; the macro itself does NOT normalize. Test lock: `macros/tests/test_apply_metrics_chain_presence_detection.sql`.

**Operator misuse → compile error examples:**

| Bad `--vars` payload | Compile-time error |
|---|---|
| `'{"only_run_chains": "ethereum"}'` | `only_run_chains must be a list of chain names (strings), got bare string 'ethereum'. Pass as ...["ethereum"]...` |
| `'{"only_run_chains": ["eth"]}'` | `only_run_chains contains unknown chain name(s): eth. Canonical names: abstract, aptos, arbitrum, ..., ethereum, ...` |
| `'{"only_run_chains": {"ethereum": true}}'` | `only_run_chains must be a list of chain names (strings), got mapping/object: ...` |

### See also

- `documentation/plans/2026-04-22-metrics-mart-v1.md` §1.0 + §"Phase 1.0 macro" — Path A spec.
- `macros/tests/test_chain_date_range_pred_filter.sql` — predicate-side unit tests (10 cases).
- `macros/tests/test_build_chain_in_clause.sql` — CTE-helper unit tests (6 cases).
- `macros/tests/test_require_string_list.sql` + `test_require_string_list.sql` + `test_validate_chain_names.sql` + `test_validate_contract_addresses.sql` — Layer 1/2 validator unit tests (PR #4944).
- `macros/tests/test_apply_metrics_chain_presence_detection.sql` — Jinja list-by-reference mutation contract lock (PR #4944).
- Synthesis doc §B1 + §D1 (Path A reference): `~/farm-artemis-data/lumbergh/planning/2026-04-27-eth-only-rollout-synthesis.md`.

## Detection System

Both `decoded_events` and `token_transfers` have detection that identifies and backfills new/changed dimension entries.

### Detection Gates

Two dbt vars control detection in Phase 1b of each model:

| Var | Default | Controls |
|-----|---------|----------|
| `enable_chain_detection` | `true` | Auto-detects new chains in upstream source, appends to `fully_backfill_chains` |
| `enable_event_detection` | `false` | Watermark-based dim-change detection, backfills, watermark advancement, orphan cleanup |

```bash
# Normal run — chain detection on, event detection off (default)
dbt run -s fact_evm_decoded_events fact_evm_token_transfers

# Enable event detection for a scheduled backfill run
dbt run -s fact_evm_decoded_events fact_evm_token_transfers \
  --vars '{"enable_event_detection": true}'
```

All detection logic lives in the model's Phase 1b execute block. CTE filter macros are pure SQL generators with no `run_query()` calls.

| Behavior | Default (`chain=true`, `event=false`) | Event detection enabled |
|----------|---------------------------------------|------------------------|
| Lookback window (3-day) | Runs normally | Runs normally |
| `fully_backfill_*` vars | Work normally | Work normally |
| New chain detection | Runs | Runs |
| Dim change detection | SKIPPED | Runs |
| Watermark (existing chains) | FROZEN | Advances |
| Watermark (new/epoch chains) | Advances (always) | Advances |
| Orphan cleanup (TT) | SKIPPED | Runs |

### How Detection Works (when enabled)

1. **Metadata recency tracking** (`CORE.REGISTRY.metadata_recency`): Each consumer model has per-chain watermarks (`synced_through_ts`) tracking the latest dim `effective_start_ts` it has processed.

2. **Model-level detection** (execute block, before config): Queries `MIN(synced_through_ts)` across processing chains, then detects dim entries with `effective_start_ts > synced_through`.

3. **Detection bridge**: Detected topics + manual `fully_backfill_events` are materialized into a session temp table via `create_detected_events_bridge()`. This table is the single source of truth for "which events need historical backfill."

4. **CTE + pred filter alignment**: Both filters reference the bridge table via SQL subquery: `OR (topic_0, itc) IN (SELECT ... FROM _de_detected_events)`. One table, two consumers, zero drift. The bridge exists because `config()` is a no-op at run time — pred filter SQL is locked at parse time when detected events are `[]`. The subquery is evaluated by Snowflake at DELETE time, when the temp table exists.

5. **Post-hook watermark update**: After successful run, `update_metadata_recency` advances `synced_through_ts` to the current global `MAX(effective_start_ts)`.

### Detection Scope Difference

| Model | Detects | Query |
|-------|---------|-------|
| decoded_events | ALL new/changed events | `WHERE is_current AND effective_start_ts > synced_through` |
| token_transfers | Only token_transfer events | Same + `AND event_category = 'token_transfer'` |

### New Chain Handling

New chains are detected in Phase 1b and appended to `fully_backfill_chains`:
- **Event detection skipped** for epoch chains (would detect ALL events, hitting Snowflake's 200K IN clause limit)
- **Chain detection** (Phase 1b, gated by `enable_chain_detection`) compares source vs target chains
- The `only_run_chains` AND clause ensures only enabled chains are processed

**Important timing detail:** Detected chains reach the CTE filter (source SELECT) but NOT the pred filter (target DELETE), because `incremental_predicates` is locked at parse time before detection runs. This is safe because new chains have zero existing rows to delete — see `models/core/evm/CLAUDE.md` "Parse-Time vs Execute-Time" for the full analysis.

### Dim Rebuild Protection

If the events metadata dim is full-refreshed, ALL rows get a fresh `effective_start_ts`. Without protection, detection would try to backfill the entire dim (300K+ topics in an IN clause).

**Ratio-based detection:** Before fetching topic_0s, the system checks `detected_count / total_dim_count`. If > 50%, it's a rebuild — detection is skipped and the run proceeds with lookback-only. The post-hook advances watermarks past the rebuild timestamp, restoring steady state on the next run.

**Recovery after dim rebuild:**
1. First run after rebuild: detection skipped (rebuild detected), lookback-only, watermarks advance
2. Next run: watermarks current, detection sees 0 new events, steady state

### Materialization Boundary

Base tables do NOT store dim classifications. Only extraction artifacts are materialized:

| Model | Dim Columns on Base Table | NOT on Base Table (view-resolved) |
|-------|--------------------------|-----------------------------------|
| fact_evm_decoded_events | (none — pure decode artifact) | event_name, event_type, event_category, event_subtype |
| fact_evm_token_transfers | event_name, event_subtype (→ transfer_category) | event_type, event_category |

**Decision rule:** Before triggering a backfill for a dim change, check if ANY output column on the base table would change. If only view-resolved columns changed, skip the backfill — views already reflect the update.

Detection uses inline `tt_output_hash` (MD5 of `event_name + event_subtype`) to automatically suppress false-positive detections where only non-output columns changed (e.g., `event_type` renames).

### Known Edge Cases

1. **Event reclassified AWAY from token_transfer**: Orphan detection automatically finds events whose previous SCD2 version was `token_transfer` but current version is not, and adds their `topic_0` to the backfill list for cleanup.
2. **token_transfers runs before decoded_events for new events**: Historical data for new events missed if decoded_events hasn't decoded them yet. Dagster must enforce ordering.
3. **Old watermark drag**: One stale chain's watermark can drag `MIN()` down, causing over-detection. Performance impact only, not correctness.
4. **`effective_start_ts` must be monotonically increasing**: SCD2 dims must never backdate this field, or detection will miss entries.
5. **Dim full refresh**: Handled by ratio-based rebuild detection (>50% of dim changed = rebuild). See above.

## Incremental Variables

All passed via `--vars '{...}'`:

| Variable | Default | Effect |
|----------|---------|--------|
| `enable_chain_detection` | `true` | Auto-detect new chains in upstream and append to fully_backfill_chains. |
| `enable_event_detection` | `false` | Gate automatic dim-change detection + backfills. When false, only lookback + manual vars. |
| `only_run_chains` | `[]` (use config macro) | Restrict to specific chains |
| `fully_backfill_chains` | `[]` | Force full reprocessing for named chains |
| `fully_backfill_events` | `[]` | Force full reprocessing for specific (topic_zero, itc) pairs: `[{"topic_zero": "0x...", "itc": 2}]` |
| `lookback_days` | `3` | Override incremental lookback window |
| `allow_full_refresh_evm_decoded_events` | `false` | Must be `true` to allow `--full-refresh` on decoded_events |
| `allow_full_refresh_evm_token_transfers` | `false` | Must be `true` to allow `--full-refresh` on token_transfers |
| `override_warehouse` | none | Override Snowflake warehouse for the run |

## Full Refresh Protection

Models tagged `protect_from_full_refresh` will NOT full-refresh unless the model-specific var is set to `true`:
- `allow_full_refresh_evm_decoded_events` for decoded_events
- `allow_full_refresh_evm_token_transfers` for token_transfers

If someone passes `--full-refresh` without the var, the model runs as a normal 3-day incremental instead of dropping and recreating.

## `--vars` shell-quoting pitfalls

dbt parses `--vars` values with PyYAML (a superset of JSON). Payload shape errors — bare strings instead of lists, mapping instead of list, unknown chain names — are caught at compile time by `require_string_list` / `validate_chain_names` (see "Validation — fail-loud on misuse" above). The pitfalls below happen at the **shell layer**, before dbt sees the value.

### Always single-quote the `--vars` payload

Single quotes prevent the shell from interpreting `{`, `}`, `[`, `]`, `$`, and `*` inside the JSON string.

```bash
# CORRECT
dbt run -s <model> --vars '{"only_run_chains": ["ethereum"]}'

# WRONG — shell sees unmatched braces/quotes, errors before dbt starts
dbt run -s <model> --vars "{"only_run_chains": ["ethereum"]}"

# VERBOSE but valid — every inner quote must be escaped
dbt run -s <model> --vars "{\"only_run_chains\": [\"ethereum\"]}"
```

### Pack multiple vars into one JSON object

```bash
# CORRECT — one --vars flag, one JSON object
dbt run -s <model> --vars '{"only_run_chains": ["ethereum"], "fully_backfill_chains": ["ethereum"]}'

# WRONG — always pack all vars into a single --vars JSON object
dbt run -s <model> --vars '{"only_run_chains": ["ethereum"]}' \
                   --vars '{"fully_backfill_chains": ["ethereum"]}'
```

### Env-var expansion does NOT work inside single quotes

```bash
CHAIN=ethereum

# WRONG — $CHAIN stays as a literal string inside single quotes
dbt run -s <model> --vars '{"only_run_chains": ["$CHAIN"]}'   # sends ["$CHAIN"]

# CORRECT — build the payload first, then pass in double quotes
VARS="{\"only_run_chains\": [\"${CHAIN}\"]}"
dbt run -s <model> --vars "$VARS"
```

## Common Operations

### Enable a New Chain for Decoded Events

1. Ensure chain is already in `evm_chains_config()` with `enabled_facts` including `'events'`
2. Run `int_metadata_recency` to create recency rows: `dbt run -s int_metadata_recency --target prod`
3. Run decoded_events with `only_run_chains` to limit blast radius:
   ```bash
   dbt run -s fact_evm_decoded_events --target prod --vars '{"only_run_chains": ["<chain>"], "override_warehouse": "NEXTGEN_EVM_2XL"}'
   ```
4. Validate: `/validate-decoded-events-for-chain <chain>`
5. Verify watermark updated: `SELECT * FROM CORE.REGISTRY.metadata_recency WHERE consumer_model = 'decoded_events' AND chain = '<chain>'`

### Enable a Chain for Token Transfers

Prerequisites: chain must already be validated in decoded_events.

1. Add chain name to `token_transfers_enabled_chains()` in `macros/config/evm_chains_config.sql`
2. Run token_transfers with `only_run_chains`
3. Verify watermark updated for `consumer_model = 'token_transfers'`

### Check Detection Health

```sql
-- Watermark status for all consumers
SELECT consumer_model, chain, synced_through_ts, last_synced_at
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE dimension_name = 'events_metadata'
ORDER BY consumer_model, chain;
```

### Force Backfill Specific Events

```bash
dbt run -s fact_evm_decoded_events --vars '{"fully_backfill_events": [{"topic_zero": "0xddf252ad...", "itc": 2}]}'
```

### Force Backfill Specific Chains

```bash
dbt run -s fact_evm_decoded_events --vars '{"fully_backfill_chains": ["ethereum"]}'
```

## Warehouse Tiers

Nextgen dbt uses per-VM warehouse pools so a single runaway chain can't starve others. Sizes follow the standard Snowflake T-shirt scale.

### SVM (Solana)

Provisioned 2026-04-15 under `PC_DBT_ROLE`. All auto-suspend 60s, auto-resume enabled. Confirm with `SHOW WAREHOUSES LIKE 'NEXTGEN_SOLANA_%'`.

| Warehouse | Size | Use |
|-----------|------|-----|
| `NEXTGEN_SOLANA_SMALL` | Small | Default for incremental runs on Solana bronze models. Used via `snowflake_warehouse='NEXTGEN_SOLANA_SMALL'` and the lower arg of `dynamic_warehouse_prehook`. |
| `NEXTGEN_SOLANA_LARGE` | Large | Mid-tier; currently unused in model configs — available for ad-hoc backfills or `override_warehouse` overrides. |
| `NEXTGEN_SOLANA_XL` | X-Large | Upper arg of `dynamic_warehouse_prehook('NEXTGEN_SOLANA_SMALL', 'NEXTGEN_SOLANA_XL')` — activated automatically on full-refresh runs via `flags.FULL_REFRESH`. Also used by legacy-comparison tests (`snowflake_warehouse: NEXTGEN_SOLANA_XL`). |
| `NEXTGEN_SOLANA_2XL` | 2X-Large | Reserved for large manual catch-up runs (e.g., enabling detection with a large backlog). Use via `--vars '{"override_warehouse": "NEXTGEN_SOLANA_2XL"}'`. |

### NEARVM (NEAR)

Provisioned 2026-04-24 under `PC_DBT_ROLE`. All auto-suspend 60s, auto-resume enabled. Confirm with `SHOW WAREHOUSES LIKE 'NEXTGEN_NEAR_%'`. NEAR upstream is ~25B token_transfers + ~22B EZ_ACTIONS + ~17B logs — 3-5× Solana scale, so the default tier is LARGE (not SMALL) and the upper tier on full-refresh is 2XL.

| Warehouse | Size | Use |
|-----------|------|-----|
| `NEXTGEN_NEAR_SMALL` | Small | Dev-only baseline (`--target dev` + `only_run_chains=['near']` with narrow filters). Not used in prod model configs. |
| `NEXTGEN_NEAR_LARGE` | Large | Default for incremental runs on NEAR bronze models. Used via `snowflake_warehouse='NEXTGEN_NEAR_LARGE'` and the lower arg of `dynamic_warehouse_prehook`. |
| `NEXTGEN_NEAR_XL` | X-Large | Mid-tier; available for ad-hoc large backfills via `override_warehouse`. |
| `NEXTGEN_NEAR_2XL` | 2X-Large | Upper arg of `dynamic_warehouse_prehook('NEXTGEN_NEAR_LARGE', 'NEXTGEN_NEAR_2XL')` — activated automatically on full-refresh runs via `flags.FULL_REFRESH`. Also available for legacy-parity tests. |

### EVM

Per-chain warehouses (`NEXTGEN_<CHAIN>_<SIZE>`) plus chain-agnostic pool (`NEXTGEN_EVM_<SIZE>`). Used via `dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')` by default. Chain-specific warehouses are used by per-chain models where the compute needs diverge from the EVM default. See `SHOW WAREHOUSES LIKE 'NEXTGEN_%'` for the current fleet.

### Tests (`NEXTGEN_TESTING_MEDIUM`)

Single Medium warehouse, auto-suspend 60s, single-cluster STANDARD. The project-wide default for every test in `artemis_nextgen` (set via `tests: +snowflake_warehouse:` in `nextgen_dbt/dbt_project.yml`).

Originally provisioned for the Sunday-only elementary truth-test job (Linear ART-7577). Now also carries the daily test fleet — ~2.5k tests previously fell through to the profile's `SMALL` warehouse, which has `MAX_CONCURRENCY_LEVEL=8` and no scaling, and caused the 2026-05-10/11 nextgen chain-job timeouts when 93.7% of test wall time queued behind 8 slots. If queue depth ever creeps back up here, escalate by making `NEXTGEN_TESTING_MEDIUM` multi-cluster rather than upsizing.

Tests on TB-scale chain tables (bronze/silver parity tests) should still pin to the chain's own warehouse via per-test `config:` — see "Tests on Chain Tables" below.

## Tests on Chain Tables

The project-level default for every nextgen test is `NEXTGEN_TESTING_MEDIUM` (see "Tests" warehouse tier above). That default is sized for the long tail of small-data tests — `not_null`, `recency`, `dbt_expectations.*`, and friends — that read tens of MB at most. It is **not** sized for the bronze/silver parity tests that scan full chain fact tables (billions of rows, TBs of data). Those tests will run on Medium but will be slow and may evict useful cache.

**Rule:** for tests on chain models (anything under `models/chains/`), do not rely on the project-level Medium default. Override per-test with both of these:

- `config.where: "<date_col> >= dateadd('day', -30, current_date)"` — scope to the recent partition. **The filter column must be the model's cluster key** (`set_clustering_key([...])` / `cluster_by`) or, if no cluster key is set, its `unique_key`. Otherwise Snowflake won't prune micro-partitions and the `where` is cosmetic. Almost always `block_date`; falls back to `block_timestamp` or `datetime` only when the model truly has no `block_date`.
- `config.snowflake_warehouse: <model's warehouse>` — pin the test to the same per-chain warehouse the model itself uses (read it from the model's `.sql` `config()` block). Per-test `config:` wins over the project-level default.

```yaml
# WRONG — full-table scan, falls back to NEXTGEN_TESTING_MEDIUM via project default
- name: transaction_hash
  tests:
    - unique
    - not_null

# RIGHT — 30-day window, pinned to the model's per-chain warehouse
- name: transaction_hash
  tests:
    - unique:
        config:
          where: "block_date >= dateadd('day', -30, current_date)"
          snowflake_warehouse: NEXTGEN_BASE_SMALL
    - not_null:
        config:
          where: "block_date >= dateadd('day', -30, current_date)"
          snowflake_warehouse: NEXTGEN_BASE_SMALL
```

Exception: `not_null` on the date column itself can stay bare — Snowflake metadata satisfies it cheaply, and the `where` filter would short-circuit the check anyway.

The same rule applies when introducing inline tests via `tests: [not_null, unique]` — expand to multi-line block form so each test carries its own `config.where` and `config.snowflake_warehouse`.

Non-chain tests (under `models/metrics/`, `models/dimensions/`, `models/equities/`, etc.) generally do not need a per-test warehouse override — the `NEXTGEN_TESTING_MEDIUM` default is appropriate for them.

## Long-Running Prod Runs

Snowflake external browser auth sessions can timeout during multi-hour runs. For runs expected to take >1 hour:

- **Re-authenticate immediately before starting**: `snow sql -c artemis -q "SELECT 1;"`
- **Consider splitting into smaller batches** via `only_run_chains` (2-3 chains per run)
- The staging table creation (`CreateTableAsSelect`) is the expensive step; if auth expires between staging and DELETE+INSERT, the run fails silently with no data change
- **Safe to retry**: failed runs leave the target table and watermarks untouched

## File Locations

| What | Where |
|------|-------|
| Chain config + enabled chains | `macros/config/evm_chains_config.sql` |
| Gold column definitions | `macros/config/gold_schema.sql` |
| Decoded events model | `models/core/evm/fact_evm_decoded_events.sql` |
| Token transfers model | `models/core/evm/fact_evm_token_transfers.sql` |
| Token transfer extraction rules | `macros/sql_operations/build_token_transfer_extraction.sql` |
| Metadata recency registry | `models/registries/int_metadata_recency.sql` |
| CTE filter macro | `macros/incremental/build_chain_event_date_cte_filter.sql` |
| Pred filter macro | `macros/incremental/build_chain_event_date_pred_filter.sql` |
| Recency post-hook macro | `macros/registries/update_metadata_recency.sql` |
| Validation reports | `documentation/migration_validation_reports/` |

