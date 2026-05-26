# Plan 07 — Glue macros: `full_refresh_protected_lookback`, `emit_detection_summary`, `read_chain_var`, `bridge_subquery`

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** none — these can be extracted opportunistically as you touch each model.
**Blocks:** none directly. Plans 03 + 04 reference `emit_detection_summary` and `bridge_subquery` as recommended targets, so they integrate cleanly if landed in either order.

---

## Executive summary

Four small idioms are open-coded across 20+ models in the EVM facts + cubes layer. None is load-bearing enough to warrant its own ticket today, but together they account for ~400 lines of duplicated boilerplate that's tedious to read past and easy to drift.

| Helper | Open-coded today in | Why it's worth extracting |
|--------|---------------------|---------------------------|
| `full_refresh_protected_lookback` | 4 fact models (`fact_evm_{decoded_events,token_transfers,address_balances,native_transfers}.sql`) Phase 1a (lines ~38–45 each) | The full-refresh guard is the load-bearing safety mechanism; a copy-paste mutation here would silently drop tables. Centralize it. |
| `emit_detection_summary` | Phase 1c of every model with detection (decoded_events lines 224–270; token_transfers lines 224–270; address_balances lines 75–100; each cube via `run_stablecoin_detection`'s inline log block) | Log format is 80% identical, 20% drift. Operators reading the log expect a consistent shape. |
| `read_chain_var` | Every `--vars` read site for `only_run_chains` / `fully_backfill_chains` / `fully_backfill_contracts` — 20+ call sites across cubes + facts + tests | Combines two macros (`require_chain_list` + `validate_chain_names`) that ALWAYS get called as a pair. One call instead of two. |
| `bridge_subquery` | Inside every filter macro that consumes a bridge — hardcoded in each per the bridge table name + column projection | Centralizes the `OR (cols) IN (SELECT projection FROM table)` SQL emit. Plan 06 uses this internally; exposing it as a public helper lets other call sites (e.g., ad-hoc DELETE post-hooks) reuse it. |

Goal: extract these as small, focused macros. Each is independently useful even if the others don't land. Migrate opportunistically.

---

## How they work today — the four idioms

### 1. Full-refresh protected lookback (4 call sites)

`fact_evm_decoded_events.sql:43–45`:

```jinja
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_decoded_events", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
```

`fact_evm_token_transfers.sql:39–41`, `fact_evm_address_balances.sql:25–27`, `fact_evm_native_transfers.sql` (similar lines): same shape, only the var name differs.

The pattern: when `--full-refresh` is passed but the per-model `allow_full_refresh_*` var is `false`, downgrade the run to a 3-day incremental instead of dropping the table. Critical safety mechanism — without it, a stray `--full-refresh` on the production daily cron would obliterate token_transfers (66B rows, multi-day rebuild).

### 2. Detection summary log block (everywhere with detection)

`fact_evm_decoded_events.sql:224–270`:

```jinja
{{ log("", info=true) }}
{{ log("============================================================", info=true) }}
{{ log("DECODED EVENTS: Detection Summary", info=true) }}
{{ log("============================================================", info=true) }}
{%- if only_run_chains | length > 0 %}
{{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
{%- endif %}
{%- if enable_chain_detection %}
  {%- if detected_new_chains | length > 0 %}
{{ log("  NEW CHAINS DETECTED: " ~ detected_new_chains | join(", "), info=true) }}
  {%- else %}
{{ log("  Chain detection: No new chains", info=true) }}
  {%- endif %}
{%- else %}
{{ log("  Chain detection: DISABLED", info=true) }}
{%- endif %}
... ~45 more lines of identical pattern variants per model ...
```

`fact_evm_token_transfers.sql:224–270`: same skeleton with `event_subtype` references instead of `event_info`.
`fact_evm_address_balances.sql:75–100`: shorter (no event detection) but same shape.

The shape: header → chain detection result → event/upstream detection result → backfill summary → footer. Every model emits this; differences are which sections fire and what fields show up.

### 3. Chain/contract var reading

Every var-read site (e.g., `fact_evm_decoded_events.sql:47–51`):

```jinja
{% set fully_backfill_chains = require_chain_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_chain_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}
```

Four lines per chain var, two lines per contract var. ~20 call sites. The two `require_chain_list` + `validate_chain_names` calls always come as a pair — never one without the other.

### 4. Bridge subquery emit

Inside `build_chain_event_date_pred_filter.sql` (and every sibling pred/cte filter):

```sql
OR (topic_0, indexed_topic_count) IN (SELECT topic_zero, indexed_topic_count FROM {{ detected_events_table }})
```

Inside `build_ab_pred_filter.sql`:

```sql
OR chain IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'chain')
OR contract_address IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'contract')
OR address IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'address')
```

Same shape — `OR (scope_cols) IN (SELECT projection FROM table [WHERE clause])` — composed by hand each time. Plan 06 lifts these into one filter macro; this plan exposes the bridge-subquery composer as a public helper for any non-filter site (e.g., a post-hook DELETE that wants to scope to the bridge).

---

## Proposed designs

### 1. `full_refresh_protected_lookback`

```jinja
{# nextgen_dbt/macros/incremental/full_refresh_protected_lookback.sql #}
{% macro full_refresh_protected_lookback(allow_var_name, default_lookback=3) %}
    {#-
        Returns lookback_days that respects full-refresh protection.

        Returns:
          - var('lookback_days') if explicitly set (any --vars override wins)
          - None on full-refresh when allow_var is true (signals "scan all")
          - default_lookback on full-refresh when allow_var is false (downgrades the flag)
          - default_lookback otherwise

        Use:
          {% set lookback_days = full_refresh_protected_lookback('allow_full_refresh_evm_decoded_events') %}
    -#}
    {%- set raw = get_lookback_days() -%}
    {%- set protected = flags.FULL_REFRESH and not var(allow_var_name, false) -%}
    {{- return(default_lookback if (protected and raw is none) else raw) -}}
{% endmacro %}
```

Caller migration (decoded_events lines 43–45):

```jinja
{# Before #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_decoded_events", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}

{# After #}
{% set lookback_days = full_refresh_protected_lookback('allow_full_refresh_evm_decoded_events') %}
```

3 lines → 1.

### 2. `emit_detection_summary`

```jinja
{# nextgen_dbt/macros/incremental/emit_detection_summary.sql #}
{% macro emit_detection_summary(
    model_label,
    only_run_chains=[],
    enable_chain_detection=true,
    detected_new_chains=[],
    enable_dim_detection=false,
    dim_detection_label='Event detection',
    detected_items=[],
    skip_reason=none,
    detected_count=0,
    total_dim_count=0,
    distinct_ts_count=0,
    synced_through=none,
    orphan_count=0,
    enable_upstream_detection=false,
    upstream_detection_label='Upstream change detection',
    upstream_detected_count=0,
    upstream_safety_cap=none,
    upstream_watermark=none,
    backfill_chains=[],
    backfill_events=[],
    backfill_contracts=[],
    backfill_addresses=[]
) %}
    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log(model_label ~ ": Detection Summary", info=true) }}
    {{ log("============================================================", info=true) }}

    {%- if only_run_chains | length > 0 %}
    {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
    {%- endif %}

    {%- if enable_chain_detection %}
        {%- if detected_new_chains | length > 0 %}
    {{ log("  NEW CHAINS DETECTED: " ~ detected_new_chains | join(", "), info=true) }}
        {%- else %}
    {{ log("  Chain detection: No new chains", info=true) }}
        {%- endif %}
    {%- else %}
    {{ log("  Chain detection: DISABLED", info=true) }}
    {%- endif %}

    {%- if enable_dim_detection %}
        {%- if skip_reason == 'dim_rebuild' %}
    {{ log("  ⚠ " ~ dim_detection_label ~ " SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows (" ~ (detected_count * 100 / total_dim_count) | round(0) ~ "%) changed — dim rebuild detected.", info=true) }}
    {{ log("    Timestamps: " ~ distinct_ts_count ~ " distinct. Proceeding with lookback-only. Post-hook will advance watermarks.", info=true) }}
        {%- elif skip_reason == 'too_many' %}
    {{ log("  ⚠ " ~ dim_detection_label ~ " SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " items detected (safety cap exceeded). Falling back to lookback-only.", info=true) }}
        {%- elif detected_items | length > 0 %}
    {{ log("  DETECTED ITEMS: " ~ detected_items | length ~ " since " ~ synced_through, info=true) }}
        {%- else %}
    {{ log("  " ~ dim_detection_label ~ ": None (synced through: " ~ synced_through ~ ")", info=true) }}
        {%- endif %}

        {%- if orphan_count > 0 %}
    {{ log("  ORPHAN CLEANUP: " ~ orphan_count ~ " items reclassified", info=true) }}
        {%- endif %}
    {%- else %}
    {{ log("  " ~ dim_detection_label ~ ": DISABLED", info=true) }}
    {%- endif %}

    {%- if enable_upstream_detection %}
        {%- if upstream_detected_count == 0 %}
    {{ log("  " ~ upstream_detection_label ~ ": No changes since " ~ upstream_watermark, info=true) }}
        {%- elif upstream_safety_cap is not none and upstream_detected_count > upstream_safety_cap %}
    {{ log("  ⚠ " ~ upstream_detection_label ~ " SKIPPED: " ~ upstream_detected_count ~ " tuples exceeds cap " ~ upstream_safety_cap, info=true) }}
        {%- else %}
    {{ log("  " ~ upstream_detection_label ~ ": " ~ upstream_detected_count ~ " tuples since " ~ upstream_watermark, info=true) }}
        {%- endif %}
    {%- endif %}

    {%- if backfill_chains | length > 0 %}
    {{ log("  BACKFILL CHAINS: " ~ backfill_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if backfill_events | length > 0 %}
    {{ log("  BACKFILL EVENTS: " ~ backfill_events | length ~ " entries", info=true) }}
    {%- endif %}
    {%- if backfill_contracts | length > 0 %}
    {{ log("  BACKFILL CONTRACTS: " ~ backfill_contracts | length ~ " entries", info=true) }}
    {%- endif %}
    {%- if backfill_addresses | length > 0 %}
    {{ log("  BACKFILL ADDRESSES: " ~ backfill_addresses | length ~ " entries", info=true) }}
    {%- endif %}

    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endmacro %}
```

Caller migration (decoded_events lines 224–270):

```jinja
{# Before — ~45 lines of inline log block #}

{# After — one call #}
{{ emit_detection_summary(
    model_label='DECODED EVENTS',
    only_run_chains=only_run_chains,
    enable_chain_detection=enable_chain_detection,
    detected_new_chains=detected_new_chains,
    enable_dim_detection=enable_event_detection,
    dim_detection_label='Event detection',
    detected_items=detected_event_topics,
    skip_reason=detection_skipped_reason,
    detected_count=detected_count or 0,
    total_dim_count=total_dim_count or 0,
    distinct_ts_count=distinct_ts_count or 0,
    synced_through=synced_through,
    backfill_chains=fully_backfill_chains,
    backfill_events=fully_backfill_events
) }}
```

~45 lines → 14 (and the 14 can be repacked further once Plan 03's `run_dim_detection` returns a single dict).

### 3. `read_chain_var` (also handles contracts)

⚠️ **Correction from V0:** the V0 draft referenced `require_chain_list`, which is a deprecated name. The current code uses `require_string_list` (generic list validator, used for both chains and contracts). Update the macro accordingly:

```jinja
{# nextgen_dbt/macros/utils/read_chain_var.sql #}
{% macro read_chain_var(var_name, default=[]) %}
    {#-
        Read a chain-name list var with shape + enum validation in one call.
        Wraps require_string_list (shape) + validate_chain_names (enum).
        Returns a NEW list — callers that need in-place mutation
        (e.g. apply_metrics_chain_presence_detection) take the returned list
        and pass it onward. See "Important caveat" below.
    -#}
    {%- set raw = var(var_name, default) -%}
    {%- set normalized = require_string_list(raw, var_name) -%}
    {%- do validate_chain_names(normalized, var_name) -%}
    {{- return(normalized) -}}
{% endmacro %}

{% macro read_contract_var(var_name, default=[]) %}
    {#- Same shape, but validates against protocol_contracts_seed.csv. -#}
    {%- set raw = var(var_name, default) -%}
    {%- set normalized = require_string_list(raw, var_name) -%}
    {%- do validate_contract_addresses(normalized, var_name) -%}
    {{- return(normalized) -}}
{% endmacro %}
```

Caller migration (decoded_events lines 47–51):

```jinja
{# Before — 4 lines per chain var, 2 calls each #}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# After — 2 lines #}
{% set fully_backfill_chains = read_chain_var('fully_backfill_chains') %}
{% set only_run_chains = read_chain_var('only_run_chains') %}
```

**Concrete correct + incorrect usage examples:**

✅ **Correct** — read at the var-read site, then pass to the mutating macro:

```jinja
{# top of agg_daily_evm_*.sql #}
{% set only_run_chains = read_chain_var('only_run_chains', default=metrics_enabled_chains()) %}
{% set fully_backfill_chains = read_chain_var('fully_backfill_chains') %}

{# THEN call the mutating macro — it receives the already-normalized list and
   mutates it via .append() to add auto-detected new chains. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}
```

❌ **Incorrect** — calling inside the mutating macro:

```jinja
{# DON'T DO THIS. read_chain_var returns a NEW list, breaking the in-place
   mutation contract documented at apply_metrics_chain_presence_detection.sql:30-40. #}
{% macro apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) %}
    {% set _normalized = read_chain_var(...) %}  {# BAD — drops the caller's reference #}
    {% do _normalized.append(...) %}             {# mutates the local copy, not the caller's #}
{% endmacro %}
```

The mutation contract in `apply_metrics_chain_presence_detection.sql:30-40` documents this exact constraint. `read_chain_var` is for var-read sites; never put it inside a macro that relies on in-place list mutation.

### 4. `bridge_subquery`

⚠️ **Correction from V0:** the V0 draft used `map('regex_replace', '^', alias_prefix)` for column prefixing. **`regex_replace` is not a valid Jinja2 or dbt Jinja filter.** Replace with a manual loop:

```jinja
{# nextgen_dbt/macros/incremental/bridge_subquery.sql #}
{% macro bridge_subquery(table, projection, scope_columns, where=none, table_alias=none) %}
    {#-
        Emits a bridge OR-clause:
            (<scope_columns>) IN (SELECT <projection> FROM <table> [WHERE <where>])

        Args:
            table:          bridge table name (e.g. '_de_detected_events')
            projection:     SELECT projection (e.g. 'topic_zero, indexed_topic_count')
            scope_columns:  caller-side columns — either a single column name (string)
                            or comma-separated list 'col1, col2' (string)
            where:          optional filter on the bridge table (raw SQL, no leading WHERE)
            table_alias:    prefix for caller-side columns (e.g. 'dbt_internal_dest')

        Returns SQL fragment (caller wraps in OR / AND as needed).
        Always paren-wraps the LHS for safety, even on single-column scopes.
    -#}
    {%- set alias_prefix = (table_alias ~ '.') if table_alias else '' -%}

    {#- Build the aliased LHS. Handle both single-column ('topic_0') and multi-column
        ('topic_0, indexed_topic_count') cases via manual loop. Do NOT use regex_replace —
        not a valid Jinja filter in dbt's runtime. -#}
    {%- if ',' in scope_columns -%}
        {%- set raw_cols = scope_columns.split(',') -%}
        {%- set aliased = [] -%}
        {%- for col in raw_cols -%}
            {%- do aliased.append(alias_prefix ~ col.strip()) -%}
        {%- endfor -%}
        {%- set qualified_scope = aliased | join(', ') -%}
    {%- else -%}
        {%- set qualified_scope = alias_prefix ~ scope_columns -%}
    {%- endif -%}

    {%- set where_clause = (' WHERE ' ~ where) if where else '' -%}
    ({{ qualified_scope }}) IN (SELECT {{ projection }} FROM {{ table }}{{ where_clause }})
{% endmacro %}
```

**Unit test cases** (test file `nextgen_dbt/macros/tests/test_bridge_subquery.sql`):

| # | Input | Expected output |
|---|-------|-----------------|
| 1 | `bridge_subquery('_de', 'topic_zero', 'topic_0')` | `(topic_0) IN (SELECT topic_zero FROM _de)` |
| 2 | `bridge_subquery('_de', 'topic_zero, itc', 'topic_0, indexed_topic_count')` | `(topic_0, indexed_topic_count) IN (SELECT topic_zero, itc FROM _de)` |
| 3 | `bridge_subquery('_ab', 'backfill_value', 'chain', where="backfill_type = 'chain'")` | `(chain) IN (SELECT backfill_value FROM _ab WHERE backfill_type = 'chain')` |
| 4 | `bridge_subquery('_de', 'topic_zero, itc', 'topic_0, indexed_topic_count', table_alias='dbt_internal_dest')` | `(dbt_internal_dest.topic_0, dbt_internal_dest.indexed_topic_count) IN (SELECT topic_zero, itc FROM _de)` |
| 5 | `bridge_subquery('_ab', 'backfill_value', 'chain', where="backfill_type = 'chain'", table_alias='dbt_internal_dest')` | `(dbt_internal_dest.chain) IN (SELECT backfill_value FROM _ab WHERE backfill_type = 'chain')` |

Usage at any caller site:

```jinja
OR {{ bridge_subquery(
    table='_de_detected_events',
    projection='topic_zero, indexed_topic_count',
    scope_columns='topic_0, indexed_topic_count',
    table_alias='dbt_internal_dest'
) }}
```

Inside `build_incremental_filter` from Plan 06, this macro is the helper that emits each bridge's OR clause. Plan 06 references it; this plan extracts it as a public helper for ad-hoc callers (e.g., a post-hook that wants to scope a DELETE to the bridge).

---

## Migration plan

Each of the four is independent — implement and migrate opportunistically. Suggested order (simplest first):

| Step | Action | Notes |
|------|--------|-------|
| 1 | Implement `full_refresh_protected_lookback`. Add unit test covering: explicit lookback, no flag, flag with allow_var true, flag with allow_var false. | 1-day. Smallest blast radius. |
| 2 | Migrate the 4 fact models' Phase 1a to call it. Spot-check compiled SQL is byte-identical. | Quick wins. |
| 3 | Implement `read_chain_var` + `read_contract_var`. Unit tests. | |
| 4 | Migrate the ~20 var-read sites. Bulk find/replace, but verify each — `apply_metrics_chain_presence_detection` callers must still pass the result list, not call `read_chain_var` inside the macro. | |
| 5 | Implement `bridge_subquery`. Unit tests covering: single-col scope, multi-col scope, with/without where, with/without table_alias. | |
| 6 | If Plan 06 has landed, use `bridge_subquery` inside `build_incremental_filter`. If not, leave the helper standalone for future use. | |
| 7 | Implement `emit_detection_summary`. Unit tests covering: dim detection only, upstream detection only, both, neither, all skip-reason branches. | Largest macro of the four; ~80 lines. |
| 8 | Migrate the 3 fact models' Phase 1c log blocks. Compare logs before/after — operators expect consistent format. | Slowest migration; verify log output side by side. |
| 9 | Migrate `run_stablecoin_detection`'s inline log block. | This means `run_stablecoin_detection` no longer emits logs directly; the cube caller does. Adjust the call sites. |
| 10 | Update `nextgen_dbt/CLAUDE.md` to reference the new helpers. | |

---

## Acceptance criteria

1. All four macros exist at the paths above; each has a unit-test file with full branch coverage.
2. The 4 fact models call `full_refresh_protected_lookback` instead of inlining the 3-line guard.
3. All chain/contract var-read sites call `read_chain_var` / `read_contract_var` instead of the pair of `require_*_list` + `validate_*` calls.
4. All detection-emitting models call `emit_detection_summary` instead of inlining the 45-line log block.
5. `bridge_subquery` is documented as a public helper. Plan 06's `build_incremental_filter` uses it internally; ad-hoc callers can also use it.
6. Compiled SQL across all migrated models is byte-equivalent before and after (modulo whitespace). Verified per-model.
7. Log output for an EVM facts run is functionally identical pre/post-migration. Verified by running `fact_evm_decoded_events` with `enable_event_detection=true` in dev and diffing logs.
8. No regressions in nextgen_dbt test suite.
9. `nextgen_dbt/CLAUDE.md` "Detection System" + "Incremental Variables" sections reference the new helpers.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/macros/incremental/full_refresh_protected_lookback.sql` (NEW) | Macro. |
| `nextgen_dbt/macros/incremental/emit_detection_summary.sql` (NEW) | Macro. |
| `nextgen_dbt/macros/utils/read_chain_var.sql` (NEW) | Macro pair (`read_chain_var` + `read_contract_var`). |
| `nextgen_dbt/macros/incremental/bridge_subquery.sql` (NEW) | Macro. |
| `nextgen_dbt/macros/tests/test_full_refresh_protected_lookback.sql` (NEW) | Unit tests. |
| `nextgen_dbt/macros/tests/test_emit_detection_summary.sql` (NEW) | Unit tests. |
| `nextgen_dbt/macros/tests/test_read_chain_var.sql` (NEW) | Unit tests. |
| `nextgen_dbt/macros/tests/test_bridge_subquery.sql` (NEW) | Unit tests. |
| `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql` | Phase 1a + 1c migrated. |
| `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql` | Phase 1a + 1c migrated. |
| `nextgen_dbt/models/core/evm/fact_evm_address_balances.sql` | Phase 1a + 1c migrated. |
| `nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql` | Phase 1a migrated. |
| `nextgen_dbt/macros/incremental/run_stablecoin_detection.sql` | Inline log block replaced. |
| ~20 cubes + various test files | `require_chain_list`/`validate_chain_names` pairs replaced with `read_chain_var`. |
| `nextgen_dbt/CLAUDE.md` | Helpers documented. |
| `nextgen_dbt/models/core/evm/CLAUDE.md` | "Detection System" log-format reference updated. |

---

## Open implementation choices

1. **`emit_detection_summary` signature.** ~20 named args is a lot. Alternative: accept a single `state` dict (returned by Plan 03's `run_dim_detection` if it returns a dict). Recommendation: name explicit args for now; if Plan 03 lands first and uses dict-return, refactor to single-dict input.
2. **`read_chain_var` vs `read_chain_list_var`.** The current name shadows `var()` slightly. Some readers might prefer `chain_var()` or `chain_list_var()`. Pick a convention.
3. **`bridge_subquery` parens.** The macro emits `(scope_cols) IN (...)`. Some callers may want bare `scope IN (...)` for single-column scopes. Either always paren (safe) or check column count and paren only multi-col. Recommendation: always paren — defensive, indistinguishable performance, matches existing code.
4. **`full_refresh_protected_lookback` default.** Today, every model defaults to `3`. If a future model wants a different default, it passes `default_lookback=N`. Spec keeps `3` as the default for compatibility.
5. **Migration in one PR vs four PRs.** All four are small and independent. Spec suggests they can land separately. Implementer may bundle for review efficiency. Recommendation: separate PRs per macro for cleaner reviewability + bisectability if issues surface.

---

## Out of scope

- Detection algorithm extraction (Plan 03).
- Filter macro collapse (Plan 06).
- Bridge creation primitive (Plan 05).
- Watermark advance (existing `update_metadata_recency`).
- The chain-presence detection (`apply_metrics_chain_presence_detection`) — separate macro, separate purpose.
- Centralizing post-hook compositions (e.g., `[set_clustering_key, update_metadata_recency]` pattern) — likely fine as inline.

---

## Risks

| Risk | Mitigation |
|------|------------|
| `emit_detection_summary` signature drifts as new detection sources are added | Accept `state` dict in V2; for V1 keep explicit args. |
| `read_chain_var` breaks `apply_metrics_chain_presence_detection` if used inside the macro | Plan documents the caveat; rule is "use at var-read site, BEFORE invoking apply_metrics_chain_presence_detection." Lock test at `macros/tests/test_apply_metrics_chain_presence_detection.sql` continues to pass — that test specifically locks the mutation contract. |
| Log format change breaks any downstream parser of dbt logs (Dagster, custom alerting) | Diff log output side-by-side during migration. If Dagster/alerting parses specific log lines, document the contract before migrating. |
| `bridge_subquery` aliasing handles edge cases incorrectly (e.g., column names with reserved keywords, embedded spaces) | Unit test matrix covers documented cases. Edge cases (reserved words) currently don't appear in any bridge — defer hardening until they do. |
| Implementer extracts a 5th glue helper as they go | Encouraged — document it, add tests, treat as a separate PR. |

---

## Related

- Parent: #5146
- Companion: Plan 03 (`run_dim_detection`) — would call `emit_detection_summary` internally OR return a state dict for the caller to pass in.
- Companion: Plan 04 (`run_upstream_change_detection`) — same.
- Companion: Plan 06 (`build_incremental_filter`) — uses `bridge_subquery` internally.
- Reference: `nextgen_dbt/macros/utils/require_chain_list.sql`, `validate_chain_names.sql` (the pair `read_chain_var` collapses).
- Reference: `nextgen_dbt/macros/tests/test_apply_metrics_chain_presence_detection.sql` (the mutation contract that constrains where `read_chain_var` can and cannot be used).
- Reference: `nextgen_dbt/CLAUDE.md` "Validation — fail-loud on misuse (PR #4944)" — the canonical caller pattern that this plan replaces with a one-liner.
