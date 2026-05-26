# Plan 04 — `run_upstream_change_detection` primitive (used by Plans 01 + 02)

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** Plan 05 (`create_session_bridge`) — recommended, not strictly required. Can be implemented inline if Plan 05 lags.
**Blocks:** consumed by Plans 01 + 02 once both land.

---

## Executive summary

Plans 01 and 02 add upstream-change detection to AB and the supply cubes. Both follow the same pattern:

1. Read watermark on the upstream fact's data-change column (`md_processed_at`)
2. Query the upstream for `(scope_columns) WHERE change_column > watermark`
3. Apply a safety cap
4. Materialize into a session-scoped bridge
5. Advance watermark via post-hook

This is the **upstream-change** analog of Plan 03's **dim-change** detection. The two are structurally similar but distinct: dim detection compares SCD2 prev/curr versions; upstream-change detection compares a row-level timestamp column to a watermark. Both feed bridges; both gate on a `--vars` flag; both advance the watermark in a post-hook.

This plan extracts the upstream-change primitive into a single macro so both Plans 01 and 02 use the same implementation. Without it, the same ~80 lines get copy-pasted into AB + each consuming cube. With it, each call site is ~10 lines.

---

## Today

No equivalent macro exists. The closest precedents are:
- `nextgen_dbt/macros/incremental/run_stablecoin_detection.sql` — dim-change detection (Plan 03 generalizes)
- `nextgen_dbt/macros/incremental/apply_metrics_chain_presence_detection.sql` — chain-presence detection on the same fact (no watermark, just diff against `{{ this }}`)

Neither covers the case "what tuples in upstream fact F have changed since I last ran." That's the gap Plans 01 + 02 introduce, and Plan 04 standardizes the primitive.

---

## Proposed design

### Macro signature

```jinja
{% macro run_upstream_change_detection(
    consumer_model,
    upstream_dimension,             {# 'token_transfers_data', 'address_balances_data' #}
    upstream_ref,                   {# ref('fact_evm_token_transfers'), ref('fact_evm_address_balances') #}
    upstream_change_column,         {# 'md_processed_at' #}
    bridge_table,
    bridge_columns,                 {# ['artemis_chain_id', 'contract_address', 'block_date'] #}
    bridge_create_macro=none,       {# defaults to create_session_bridge once Plan 05 lands #}
    only_run_chains=[],
    safety_cap=100000,
    enable_var,                     {# REQUIRED — 'enable_token_transfers_change_detection', etc. #}
    log_header=none,                {# defaults to consumer_model.upper() #}
    detected_list=none,             {# REQUIRED — caller-passed list, mutated in-place #}
    lookback_join_hint_days=none    {# optional — add `AND block_date >= dateadd(day, -X, sysdate())`
                                       to the fetch query for partition pruning. Use when the upstream
                                       fact is huge (token_transfers @ 66B rows). Recommended: 30. #}
) %}
```

**Output contract (matches Plan 03's `run_dim_detection`):**
- `detected_list` is required (not optional). Caller passes a Jinja list; the macro mutates it via `.append()` with one dict per detected tuple. Keys match `bridge_columns`.
- The macro **returns a status dict**: `{skip_reason, change_count, watermark}` for callers that want to log results.
- `detected_list = none` raises a compiler error — there is no alternative path. (This differs from V0 of the spec which said "optional"; the validation pass surfaced that ambiguity, so the contract is now strict.)

```jinja
{# Canonical caller pattern #}
{% set ab_changes = [] %}
{% set status = run_upstream_change_detection(
    consumer_model='address_balances',
    upstream_dimension='token_transfers_data',
    upstream_ref=ref('fact_evm_token_transfers'),
    upstream_change_column='md_processed_at',
    bridge_table='_ab_upstream_changes',
    bridge_columns=['artemis_chain_id', 'contract_address', 'block_date'],
    only_run_chains=only_run_chains,
    enable_var='enable_token_transfers_change_detection',
    detected_list=ab_changes,
    lookback_join_hint_days=30
) %}
```

### Algorithm (the macro body)

```jinja
{% set enable = var(enable_var, false) %}
{% if not (enable and is_incremental() and needs_model_build()) %}
    {# bridge always created empty so downstream subqueries don't fail #}
    {{ create_session_bridge(bridge_table, _columns_for(bridge_columns)) }}
    {% if execute %}
      {{ log("  " ~ (log_header or consumer_model.upper()) ~ ": upstream change detection DISABLED (enable_var=" ~ enable_var ~ ")", info=true) }}
    {% endif %}
    {{ return(none) }}
{% endif %}

{# 1. Read watermark #}
{%- set watermark_query -%}
    SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
    FROM CORE.REGISTRY.metadata_recency
    WHERE dimension_name = '{{ upstream_dimension }}'
      AND consumer_model = '{{ consumer_model }}'
      AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
      {%- if only_run_chains | length > 0 %}
      AND {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
{%- endset -%}
{%- set watermark = run_query(watermark_query).columns[0].values()[0] -%}

{# 2. Epoch skip — no baseline to detect against #}
{%- if watermark == '1970-01-01' or watermark | string == '1970-01-01 00:00:00' -%}
    {{ create_session_bridge(bridge_table, _columns_for(bridge_columns)) }}
    {{ log("  " ~ (log_header or consumer_model.upper()) ~ ": upstream change detection SKIPPED (epoch watermark — first run)", info=true) }}
    {{ return(none) }}
{%- endif -%}

{# 3. Count check (safety cap) #}
{%- set count_query -%}
    SELECT COUNT(*)
    FROM (
        SELECT DISTINCT {{ bridge_columns | join(', ') }}
        FROM {{ upstream_ref }}
        WHERE {{ upstream_change_column }} > '{{ watermark }}'
          {%- if lookback_join_hint_days is not none %}
          AND block_date >= dateadd(day, -{{ lookback_join_hint_days }}, sysdate()::date)
          {%- endif %}
          {%- if only_run_chains | length > 0 %}
          AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
          {%- endif %}
    )
{%- endset -%}
{%- set change_count = run_query(count_query).columns[0].values()[0] | int -%}

{%- if change_count > safety_cap -%}
    {{ create_session_bridge(bridge_table, _columns_for(bridge_columns)) }}
    {{ log("  ⚠ " ~ (log_header or consumer_model.upper()) ~ ": upstream change detection SKIPPED (" ~ change_count ~ " > safety cap " ~ safety_cap ~ "). Falling back to lookback-only.", info=true) }}
    {{ return(none) }}
{%- endif -%}

{%- if change_count == 0 -%}
    {{ create_session_bridge(bridge_table, _columns_for(bridge_columns)) }}
    {{ log("  " ~ (log_header or consumer_model.upper()) ~ ": upstream change detection — no changes since " ~ watermark, info=true) }}
    {{ return(none) }}
{%- endif -%}

{# 4. Fetch tuples — mirror the same predicates as the count query (including lookback hint) #}
{%- set fetch_query -%}
    SELECT DISTINCT {{ bridge_columns | join(', ') }}
    FROM {{ upstream_ref }}
    WHERE {{ upstream_change_column }} > '{{ watermark }}'
      {%- if lookback_join_hint_days is not none %}
      AND block_date >= dateadd(day, -{{ lookback_join_hint_days }}, sysdate()::date)
      {%- endif %}
      {%- if only_run_chains | length > 0 %}
      AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
      {%- endif %}
{%- endset -%}
{%- set fetch_result = run_query(fetch_query) -%}

{%- if detected_list is not none -%}
    {%- for i in range(fetch_result.rows | length) -%}
        {%- do detected_list.append(
            {col: fetch_result.columns[loop.index0].values()[i] for col in bridge_columns}
        ) -%}
    {%- endfor -%}
{%- endif -%}

{# 5. Materialize into bridge #}
{{ create_session_bridge(
    bridge_table,
    _columns_for(bridge_columns),
    items=detected_list or []
) }}

{{ log("  " ~ (log_header or consumer_model.upper()) ~ ": upstream change detection — " ~ change_count ~ " tuples detected since " ~ watermark, info=true) }}
{% endmacro %}
```

### `_columns_for` helper (TEMPORARY — remove once Plan 05's `create_session_bridge` lands)

```jinja
{# Maps a list of column names to (name, snowflake_type) tuples for create_session_bridge.
   ONLY used as a stopgap if Plan 05 hasn't landed. After Plan 05, callers pass `columns=...`
   to create_session_bridge directly. #}
{% macro _columns_for(bridge_columns) %}
    {%- set result = [] -%}
    {%- for col in bridge_columns -%}
        {%- do result.append((col, _type_for(col))) -%}
    {%- endfor -%}
    {{- return(result) -}}
{% endmacro %}

{% macro _type_for(col) %}
    {%- if col == 'block_date' -%}DATE
    {%- elif col == 'block_timestamp' or col.endswith('_at') or col.endswith('_ts') -%}TIMESTAMP_NTZ
    {%- elif col == 'amount_raw' or col == 'indexed_topic_count' or col.endswith('_count') -%}NUMBER
    {%- else -%}VARCHAR
    {%- endif -%}
{% endmacro %}
```

**Edge cases (decided):**
- Unknown column name → defaults to `VARCHAR`. No compile error. Rationale: defensive — a stray bridge column should not block compile.
- Column with suffix `_at` / `_ts` → `TIMESTAMP_NTZ` (matches `md_processed_at`, `block_timestamp`, `effective_start_ts`).
- Column with suffix `_count` → `NUMBER` (matches `indexed_topic_count`, `transfer_count`).

After Plan 05 lands, delete `_columns_for` + `_type_for`. `create_session_bridge` accepts an explicit `columns=[(name, type), ...]` list; the caller of `run_upstream_change_detection` provides it.

### Post-hook (caller's responsibility)

After the model runs, the caller invokes `update_metadata_recency` with `advance_column=upstream_change_column` (the extension Plan 01 adds):

```jinja
post_hook=[
    update_metadata_recency(
        'token_transfers_data', 'address_balances',
        'GOLD.EVM.TOKEN_TRANSFERS',
        only_run_chains,
        enable_var='enable_token_transfers_change_detection',
        advance_column='md_processed_at'
    )
]
```

This is identical to how dim-detection callers invoke `update_metadata_recency` today.

---

## Migration plan

| Step | Action | Notes |
|------|--------|-------|
| 1 | Implement `run_upstream_change_detection` in `nextgen_dbt/macros/incremental/run_upstream_change_detection.sql`. | Match the spec above exactly. |
| 2 | If Plan 05 has not landed, implement `_columns_for` + `_type_for` helpers locally. Mark them as removable once Plan 05 lands. | |
| 3 | Add unit tests at `nextgen_dbt/macros/tests/test_run_upstream_change_detection.sql` — enumerated matrix below. | |
| 4 | Migrate any inline implementations from Plans 01 + 02 (if they landed first) to call this macro. | If Plans 01/02 haven't landed, they call this directly. |
| 5 | Update `nextgen_dbt/CLAUDE.md` "Detection System" section to document `run_upstream_change_detection` alongside `run_dim_detection`. | |
| 6 | Add a `project_upstream_change_detection.md` memory file documenting the two-macro pattern (dim + upstream). | |

---

## Unit test matrix (concrete)

| # | Scenario | Setup | Assertion |
|---|----------|-------|-----------|
| 1 | Disabled-var skip | `enable_var='enable_x'`, var unset | Empty bridge; `status.skip_reason = 'disabled'`; no queries fire. |
| 2 | Epoch watermark skip | Watermark = `'1970-01-01'` | Empty bridge; `status.skip_reason = 'epoch'`. |
| 3 | No-changes path | Watermark > epoch, count = 0 | Empty bridge; `status.change_count = 0`. |
| 4 | Normal detection | Count = 5, under cap | Bridge has 5 rows; `detected_list` has 5 dicts matching `bridge_columns`. |
| 5 | Safety-cap skip | Count > `safety_cap=100` | Empty bridge; `status.skip_reason = 'too_many'`. |
| 6 | `only_run_chains` scope | Chain filter set, mock upstream has other chains | Detected tuples only from named chains. |
| 7 | `lookback_join_hint_days=30` | Mock upstream has rows older than 30d with changed md_processed_at | Detected tuples exclude rows older than 30d. |
| 8 | Multi-column bridge | `bridge_columns=['artemis_chain_id', 'contract_address', 'block_date']` | Bridge correctly creates 3-column schema. |
| 9 | Caller forgot `detected_list` | `detected_list=none` (or omitted) | Compiler error with corrective message. |
| 10 | Upstream has no `chain` column | Caller passes `only_run_chains=[]` (no chain scope) | Macro emits no `AND chain IN (...)` predicate. |
| 11 | Status dict shape | Any successful run | Returned dict has keys `{skip_reason, change_count, watermark}`. |
| 12 | `bridge_columns` includes timestamp | Column ends in `_at` | `_type_for` returns `TIMESTAMP_NTZ`. |

## Acceptance criteria

1. `nextgen_dbt/macros/incremental/run_upstream_change_detection.sql` exists, compiles, and passes unit tests.
2. The bridge is always created (empty if no detection happens) — downstream subqueries never fail.
3. The macro respects `enable_var` — when false, only the empty bridge is created; no other SQL fires.
4. The macro is callable from any model that wants to detect upstream changes from a fact table.
5. Plans 01 + 02 use this macro (or inline the logic identically until this lands, then refactor).
6. Documentation in `nextgen_dbt/CLAUDE.md` references both `run_dim_detection` and `run_upstream_change_detection` as the canonical detection primitives.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/macros/incremental/run_upstream_change_detection.sql` (NEW) | Core macro. |
| `nextgen_dbt/macros/tests/test_run_upstream_change_detection.sql` (NEW) | Unit-test matrix. |
| `nextgen_dbt/CLAUDE.md` | "Detection System" updated. |
| `nextgen_dbt/macros/snowflake/hooks/update_metadata_recency.sql` | (If Plan 01 hasn't already done this) Accept `advance_column` arg. |
| `nextgen_dbt/macros/incremental/_columns_for.sql` (NEW, temporary) | Bridge-type helper; remove once Plan 05's `create_session_bridge` lands. |
| Plans 01 + 02 model files | Call this macro instead of inline duplicates. |

---

## Open implementation choices

1. **Return-value vs list-by-ref.** Same question as Plan 03 — recommendation is list-by-ref for symmetry.
2. **Type inference for bridge columns.** The `_type_for` helper hardcodes a small set of column names. Either expand the table or require callers to pass an explicit type list. Plan 05 makes this moot — `create_session_bridge` infers from item values.
3. **Whether to ratio-guard like `run_dim_detection`.** Upstream-change detection doesn't have a natural "rebuild" concept (no SCD2). The safety cap alone should be sufficient. Implementer may add a ratio guard if production data suggests it.
4. **Pagination for very large change sets.** If `change_count > safety_cap` is common in production, consider chunked detection that processes the bridge in batches. Out of scope for V1.
5. **Whether to expose `lookback_join_hint` parameter** that adds `AND block_date >= dateadd(day, -X, sysdate())` to the fetch query for partition pruning. Useful when the upstream fact is huge (token_transfers is 66B rows). Recommend including this as an optional arg.

---

## Out of scope

- Dim-change detection (covered by Plan 03).
- Chain-presence detection (existing `apply_metrics_chain_presence_detection` is fine).
- Bridge creation primitive (Plan 05).

---

## Risks

| Risk | Mitigation |
|------|------------|
| Query against upstream fact is expensive (66B rows) | `only_run_chains` predicate + cluster-pruned by `artemis_chain_id`. Add `lookback_join_hint` per Open Choice #5 if needed. |
| Safety cap too low → frequent skip | Initial cap 100k matches Plan 01's choice. Tune after one prod cycle. |
| Safety cap too high → IN clause overflow in pred filter | Tuple subquery in pred filter, not IN clause — Snowflake handles large subqueries fine. Validate up to 1M-row bridge. |
| Bridge column type mismatch (e.g., `block_date` cast as VARCHAR) | `_columns_for` helper centralizes; Plan 05's `create_session_bridge` makes this self-typing. |
| Macro reused for non-EVM contexts assumes `chain` column on upstream | `only_run_chains` predicate emits `chain IN (...)` — caller must ensure the upstream ref has a `chain` column. Plan documents this. |

---

## Related

- Parent: #5146
- Hard dependency: Plan 05 (recommended) for `create_session_bridge`.
- Direct callers: Plans 01 + 02.
- Sibling: Plan 03 (`run_dim_detection`) — same shape, different watermark source.
- Reference: `nextgen_dbt/macros/incremental/apply_metrics_chain_presence_detection.sql` (the chain-presence sibling) for the in-place list mutation pattern.
