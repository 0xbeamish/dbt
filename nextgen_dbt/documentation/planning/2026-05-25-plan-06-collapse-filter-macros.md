# Plan 06 — Collapse 14+ filter macros into `build_incremental_filter`

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** Plan 05 (`create_session_bridge`) — strongly recommended; the unified filter contract assumes a uniform bridge schema interface. Plans 01 + 02 should land first so the new bridge shape (`_ab_upstream_changes`) is the live shape before this refactor freezes the new filter API.
**Blocks:** none.

---

## Executive summary

The `nextgen_dbt/macros/incremental/` directory contains **14 filter macros** that all emit the same SQL shape: `(date_window_clause OR backfill_scope_clauses OR bridge_subquery) AND only_run_chains`. The variations are entirely in scope columns, date columns, bridge table names, and `dbt_internal_dest` alias prefixes.

The macros today (verified via `find nextgen_dbt/macros/incremental -name "build_*_filter.sql"` + `wc -l`):

| Macro | Lines | Side | Scope columns | Bridge |
|-------|-------|------|---------------|--------|
| `build_chain_event_date_cte_filter` | 87 | CTE | chain | `_de`/`_tt_detected_events` (topic_zero, itc) |
| `build_chain_event_date_pred_filter` | 106 | PRED | chain | (same) |
| `build_chain_date_cte_filter` | 58 | CTE | chain | (none) |
| `build_chain_date_pred_filter` | ~60 | PRED | chain | (none) |
| `build_chain_date_range_pred_filter` | ~75 | PRED | chain, optional date range | (none) |
| `build_chain_contract_date_cte_filter` | 82 | CTE | chain, contract | `_tt_detected_events` |
| `build_chain_contract_date_pred_filter` | ~80 | PRED | chain, contract | (same) |
| `build_ab_cte_filter` | 76 | CTE | chain, contract, from/to_address | `_ab_backfill_targets` (post-Plan 01: `_ab_upstream_changes`) |
| `build_ab_pred_filter` | 74 | PRED | chain, contract, address | (same) |
| `build_date_cte_filter` | 46 | CTE | (none) | (none) |
| `build_date_pred_filter` | 61 | PRED | (none) | (none) |
| `build_hash_based_filter` | ~50 | (specialized) | hash-keyed bridge | content-hash detection |
| `build_stablecoin_contract_date_pred_filter` | ~110 | PRED | chain, contract | `_sc_detected_contracts` |
| `build_svm_stablecoin_pred_filter` | 39 | PRED | (delegates to `build_date_pred_filter`) | contract_address-only |

**Pred filters run ~20–40 lines longer than CTE filters** because of the +1 day buffer logic, the verbose parse-time-vs-execute-time comments, and the `dbt_internal_dest` alias plumbing.

**Note on `build_svm_stablecoin_pred_filter`:** despite the "svm" prefix, this macro contains **no VM-specific SQL** — it's a 39-line delegate that wraps `build_date_pred_filter` plus a single `OR dbt_internal_dest.contract_address IN (SELECT contract_address FROM {{ bridge_table }})` clause. The "SVM" qualifier marks its caller context (Solana stablecoin cubes), not the SQL it emits. Migrating it to `build_incremental_filter` is straightforward — pass `date_column='block_date'`, the bridge dict, and no chain columns.

**Note on `build_hash_based_filter`:** specialized for content-hash detection (RAW-layer dedup pattern). It's structurally adjacent to the other filters but uses a different semantic (hash equality rather than lookback OR bridge). Plan 06 includes it in the migration matrix but may keep its own thin wrapper because its emission shape differs enough that forcing it into the unified `(date OR backfill OR bridge) AND scope` template would add complexity. **Decision: migrate as a wrapper that calls `build_incremental_filter` with `lookback_days=none` + an `extra_clauses=['<hash equality clause>']` parameter.** See `extra_clauses` discussion below.

**Total: ~900 lines of filter boilerplate** that all encode the same `(lookback OR backfill OR bridge) AND scope` pattern with column-name and alias variations.

Goal: collapse into two macros, `build_incremental_cte_filter` and `build_incremental_pred_filter` (or one `build_incremental_filter(side='cte'|'pred', ...)`), parameterized by date column, scope columns, bridge reference, and table alias. Each existing macro becomes a 5-line wrapper that passes the right parameters. Net: ~900 lines → ~250 lines (one core macro + 14 wrappers).

---

## How they work today — the common skeleton

Every filter macro emits SQL of the form:

```sql
(
    <date_clause>                       -- block_date >= dateadd(day, -N, sysdate())
    [OR <backfill_scope_clauses>]       -- chain IN (...), contract IN (...), address IN (...)
    [OR <bridge_subquery>]              -- (topic_0, itc) IN (SELECT topic_zero, indexed_topic_count FROM <bridge>)
)
AND <only_run_chains_clause>            -- chain IN ('ethereum', ...)
```

For PRED-side filters, every column reference is prefixed `dbt_internal_dest.`. CTE-side filters can take an optional `table_alias` arg for `source_table.` prefix.

PRED filters also typically use a +1-day buffer on the date clause (`dateadd(day, -N-1, sysdate())`) vs CTE's exact `-N`. This handles full-day replacement under timezone skew.

The parenthesization is load-bearing — the outer parens prevent SQL precedence traps where `only_run_chains` binds only to the last OR branch. Tested at `macros/tests/test_pred_filter_parenthesization.sql`.

---

## Proposed design

### Macro signature

```jinja
{% macro build_incremental_filter(
    side,                          {# 'cte' or 'pred' #}
    date_column='block_date',
    lookback_days=3,
    lookback_buffer_days=none,     {# defaults to 0 for cte, 1 for pred #}
    only_run_chains=[],
    backfill_chains=[],            {# emits OR <chain_column> IN (...) #}
    backfill_contracts=[],         {# emits OR <contract_column> IN (...) #}
    backfill_addresses=[],         {# emits OR <address_columns> IN (...) — list because address can be from/to or unpivoted #}
    chain_column='chain',
    contract_column='contract_address',
    address_columns=['address'],   {# list — ['from_address', 'to_address'] for source CTE, ['address'] for post-unpivot #}
    bridge=none,                   {# dict: {table, projection, scope_columns} #}
    extra_clauses=[],              {# additional OR clauses, raw SQL strings #}
    table_alias=none,              {# 'dbt_internal_dest' for pred, or source CTE alias for cte #}
    start_date=none,               {# range-based filters (e.g. metrics cube backfill window) #}
    end_date=none
) %}
```

### `bridge` parameter shape

```python
{
    'table': '_de_detected_events',
    'projection': 'topic_zero, indexed_topic_count',
    'scope_columns': 'topic_0, indexed_topic_count'    # the LEFT side of the IN; matches projection types
}
```

Emit: `OR ({scope_columns}) IN (SELECT {projection} FROM {table})`

For multi-bridge cases (e.g., AB after Plan 01), accept a list:

```python
bridge=[
    {'table': '_ab_upstream_changes', 'projection': 'backfill_value', 'scope_columns': "chain", 'where': "backfill_type = 'chain'"},
    {'table': '_ab_upstream_changes', 'projection': 'backfill_value', 'scope_columns': "contract_address", 'where': "backfill_type = 'contract'"},
    {'table': '_ab_upstream_changes', 'projection': 'backfill_value', 'scope_columns': "address", 'where': "backfill_type = 'address'"},
    {'table': '_ab_upstream_changes', 'projection': 'artemis_chain_id, contract_address, block_date', 'scope_columns': 'artemis_chain_id, contract_address, block_date', 'where': "backfill_type = 'tuple'"}
]
```

Each bridge entry becomes an OR clause.

### Output

Returns a SQL string. The string is exactly what today's macros return, byte-identical modulo whitespace.

### Algorithm (macro body)

```jinja
{% set alias_prefix = (table_alias ~ '.') if table_alias else '' %}
{% set buffer = lookback_buffer_days if lookback_buffer_days is not none
                 else (1 if side == 'pred' else 0) %}

{# Date clause #}
{% if lookback_days is none %}
    {% set date_clause = '1=1' %}     {# full-refresh: match all rows #}
{% elif start_date is not none and end_date is not none %}
    {% set date_clause = alias_prefix ~ date_column ~ " BETWEEN '" ~ start_date ~ "' AND '" ~ end_date ~ "'" %}
{% else %}
    {% set date_clause = alias_prefix ~ date_column ~ " >= dateadd(day, -" ~ (lookback_days + buffer) ~ ", sysdate()::date)" %}
{% endif %}

{# OR-clauses #}
{% set or_clauses = [date_clause] %}

{% if backfill_chains | length > 0 %}
    {% do or_clauses.append(alias_prefix ~ chain_column ~ " IN (" ~ ... ~ ")") %}
{% endif %}
{% if backfill_contracts | length > 0 %}
    {% do or_clauses.append(alias_prefix ~ contract_column ~ " IN (" ~ ... ~ ")") %}
{% endif %}
{% if backfill_addresses | length > 0 %}
    {% for addr_col in address_columns %}
        {% do or_clauses.append(alias_prefix ~ addr_col ~ " IN (" ~ ... ~ ")") %}
    {% endfor %}
{% endif %}
{% if bridge is not none %}
    {% set bridge_list = bridge if bridge is iterable else [bridge] %}
    {% for b in bridge_list %}
        {% set where_clause = (' WHERE ' ~ b.where) if b.where is defined else '' %}
        {% do or_clauses.append(
            "(" ~ b.scope_columns ~ ") IN (SELECT " ~ b.projection
            ~ " FROM " ~ b.table ~ where_clause ~ ")"
        ) %}
    {% endfor %}
{% endif %}
{% for clause in extra_clauses %}
    {% do or_clauses.append(clause) %}
{% endfor %}

{# Assemble: (OR-group) AND only_run #}
{% if only_run_chains | length > 0 %}
    {{ "(" ~ or_clauses | join(" OR ") ~ ") AND " ~ alias_prefix ~ chain_column ~ " IN (" ~ ... ~ ")" }}
{% else %}
    {{ "(" ~ or_clauses | join(" OR ") ~ ")" }}
{% endif %}
{% endmacro %}
```

### Migration: 14 wrappers thinned

Each existing macro becomes a 3-10 line wrapper:

#### `build_chain_event_date_pred_filter`

```jinja
{% macro build_chain_event_date_pred_filter(
    lookback_days, fully_backfill_chains=[], only_run_chains=[], detected_events_table=none
) %}
    {{ build_incremental_filter(
        side='pred',
        lookback_days=lookback_days,
        only_run_chains=only_run_chains,
        backfill_chains=fully_backfill_chains,
        bridge=({'table': detected_events_table,
                 'projection': 'topic_zero, indexed_topic_count',
                 'scope_columns': 'topic_0, indexed_topic_count'}
                if detected_events_table else none),
        table_alias='dbt_internal_dest'
    ) }}
{% endmacro %}
```

#### `build_ab_pred_filter`

```jinja
{% macro build_ab_pred_filter(
    lookback_days, only_run_chains=[], backfill_targets_table=none
) %}
    {% set bridges = [] %}
    {% if backfill_targets_table %}
        {% do bridges.append({'table': backfill_targets_table, 'projection': 'backfill_value',
                              'scope_columns': 'chain', 'where': "backfill_type = 'chain'"}) %}
        {% do bridges.append({'table': backfill_targets_table, 'projection': 'backfill_value',
                              'scope_columns': 'contract_address', 'where': "backfill_type = 'contract'"}) %}
        {% do bridges.append({'table': backfill_targets_table, 'projection': 'backfill_value',
                              'scope_columns': 'address', 'where': "backfill_type = 'address'"}) %}
        {# Post-Plan 01 tuple scope #}
        {% do bridges.append({'table': backfill_targets_table,
                              'projection': 'artemis_chain_id, contract_address, block_date',
                              'scope_columns': 'artemis_chain_id, contract_address, block_date',
                              'where': "backfill_type = 'tuple'"}) %}
    {% endif %}
    {{ build_incremental_filter(
        side='pred',
        lookback_days=lookback_days,
        only_run_chains=only_run_chains,
        bridge=bridges,
        table_alias='dbt_internal_dest'
    ) }}
{% endmacro %}
```

And so on for the other 12 — each is the same pattern: pass the right parameters, get the right SQL out.

---

## Migration plan

| Step | Action | Notes |
|------|--------|-------|
| 1 | Implement `build_incremental_filter` in `nextgen_dbt/macros/incremental/build_incremental_filter.sql`. | Match the spec. |
| 2 | Implement private helper macros for: chain IN clause building, address-column expansion, parenthesization. Centralize the parens-discipline. | |
| 3 | Add unit tests at `nextgen_dbt/macros/tests/test_build_incremental_filter.sql` covering: cte vs pred side, lookback only, lookback + backfill_chains, lookback + bridge (single + multi), only_run_chains AND-wrap, start_date/end_date range, full-refresh (`lookback_days=none`), parenthesization (extend the existing `test_pred_filter_parenthesization.sql` matrix). | |
| 4 | Compare compiled SQL byte-equivalence per existing macro — see "Byte-equivalence verification workflow" below for the exact commands. | The single most important verification step. |
| 5 | Migrate wrappers in dependency order, starting with the simplest (`build_date_cte_filter`, `build_date_pred_filter`) and ending with the most complex (`build_ab_pred_filter` with Plan 01's tuple-scope additions). | One wrapper at a time. |
| 6 | After each wrapper migration, run the consuming model's tests + parity tests. | Catches semantic divergence early. |
| 7 | After all 14 wrappers migrated, run full nextgen_dbt test suite + a sample of EVM cube parity tests. | |
| 8 | Stage rollout in prod: rebuild one chain (`ethereum`) end-to-end (decoded_events → token_transfers → address_balances → supply cubes) with the new wrappers active. Validate via `QUERY_HISTORY` that DELETE SQL is byte-equivalent. | |
| 9 | (Optional, recommended for cleanup) Inline 2-3 of the simpler wrappers — replace caller `build_xxx_pred_filter(...)` invocations with direct `build_incremental_filter(side='pred', ...)`. Keep the more complex wrappers (AB, stablecoin) for readability. | |
| 10 | Update `nextgen_dbt/CLAUDE.md` to reference the new primitive. Tombstone the old macro names in a "deprecated" section. | |

---

## Byte-equivalence verification workflow

For each filter macro migrated, the implementer runs:

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# 1. Identify a consumer model for the macro under test.
#    Example: build_chain_event_date_pred_filter → fact_evm_decoded_events
MODEL=fact_evm_decoded_events

# 2. Compile against main (pre-migration) and capture the FULL compiled SQL
git stash
dbt compile -s $MODEL --target dev > /dev/null
cp target/compiled/artemis_nextgen/models/core/evm/${MODEL}.sql /tmp/${MODEL}_before.sql

# 3. Restore your migration change
git stash pop

# 4. Recompile and capture
dbt compile -s $MODEL --target dev > /dev/null
cp target/compiled/artemis_nextgen/models/core/evm/${MODEL}.sql /tmp/${MODEL}_after.sql

# 5. Verify byte-equivalence (whitespace-insensitive)
diff -w /tmp/${MODEL}_before.sql /tmp/${MODEL}_after.sql
# Exit code 0 = byte-equivalent. Non-zero = inspect the delta.

# 6. Repeat for each affected model. For pred filters specifically, the relevant
#    SQL block is the DELETE predicate. Grep for it:
grep -A 20 "DELETE FROM" /tmp/${MODEL}_after.sql | head -25
```

**Per-macro consumer model list** (for Step 1 above):

| Macro | Consumer model(s) to compile |
|-------|------------------------------|
| `build_chain_event_date_*_filter` | `fact_evm_decoded_events` |
| `build_chain_contract_date_*_filter` | `fact_evm_token_transfers` |
| `build_ab_*_filter` | `fact_evm_address_balances` |
| `build_chain_date_*_filter` | `agg_daily_evm_transfer_metrics_chain_asset_class` and siblings |
| `build_chain_date_range_pred_filter` | weekly/monthly rollup cubes (when re-enabled) |
| `build_date_*_filter` | coingecko silver/gold |
| `build_stablecoin_contract_date_pred_filter` | `agg_daily_evm_supply_metrics_chain_contract` and siblings |
| `build_svm_stablecoin_pred_filter` | `solana_token_transfers` and siblings |
| `build_hash_based_filter` | RAW-layer dedup models |

If `diff -w` finds deltas, classify:
- **Pure whitespace** — fine, but try to match formatting via Jinja whitespace controls (`{%- %}`).
- **Comment shift** — fine.
- **Token reordering inside parens** — verify SQL is semantically equivalent (Snowflake will optimize either form to the same plan).
- **Different operator or column** — STOP. This is a regression. Fix before proceeding.

## Acceptance criteria

1. `build_incremental_filter` exists, compiles, passes unit tests covering every documented branch.
2. All 14 existing filter macros either:
   - Delegate to `build_incremental_filter` (recommended for the load-bearing ones), OR
   - Have been deleted with callers updated to inline (for the simple ones).
3. Compiled SQL for every consumer model is byte-equivalent before and after migration. Verified via `diff` on `target/compiled/` output. Documented in PR description.
4. Parenthesization invariants hold. Lock test `macros/tests/test_pred_filter_parenthesization.sql` extended to cover the new macro and still passes.
5. No regressions in nextgen_dbt test suite.
6. No regressions in EVM cube parity tests.
7. No regressions in SVM/MOVEVM/NEARVM cube parity tests (the SVM-stablecoin filter is migrated).
8. `nextgen_dbt/CLAUDE.md` documents `build_incremental_filter` as the canonical primitive; tombstones the old macros.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/macros/incremental/build_incremental_filter.sql` (NEW) | Core macro. |
| `nextgen_dbt/macros/incremental/build_chain_event_date_{cte,pred}_filter.sql` | Thinned to wrapper. |
| `nextgen_dbt/macros/incremental/build_chain_date_{cte,pred}_filter.sql` | Thinned. |
| `nextgen_dbt/macros/incremental/build_chain_date_range_pred_filter.sql` | Thinned. |
| `nextgen_dbt/macros/incremental/build_chain_contract_date_{cte,pred}_filter.sql` | Thinned. |
| `nextgen_dbt/macros/incremental/build_ab_{cte,pred}_filter.sql` | Thinned (includes Plan 01's tuple-scope addition). |
| `nextgen_dbt/macros/incremental/build_date_{cte,pred}_filter.sql` | Thinned. |
| `nextgen_dbt/macros/incremental/build_stablecoin_contract_date_pred_filter.sql` | Thinned. |
| `nextgen_dbt/macros/incremental/build_svm_stablecoin_pred_filter.sql` | Thinned. |
| `nextgen_dbt/macros/tests/test_build_incremental_filter.sql` (NEW) | Unit-test matrix. |
| `nextgen_dbt/macros/tests/test_pred_filter_parenthesization.sql` | Extended to cover the new macro. |
| `nextgen_dbt/macros/tests/test_chain_date_range_pred_filter.sql` | Extended/superseded. |
| `nextgen_dbt/CLAUDE.md` | "Chain-Scope Conventions" + "Where the implementation lives" updated. |
| `nextgen_dbt/models/core/evm/CLAUDE.md` | "Parse-Time vs Execute-Time" detection table references updated. |

---

## Open implementation choices

1. **Single macro `build_incremental_filter(side='cte'|'pred', ...)` vs two macros (`build_incremental_cte_filter`, `build_incremental_pred_filter`).** Spec uses single macro for DRY; two macros may be clearer to call. Pick one. Recommendation: single macro with `side` arg.
2. **Bridge spec shape.** Dict vs object. Recommendation: dict with named keys (`table`, `projection`, `scope_columns`, optional `where`).
3. **`address_columns` plural form.** AB's source CTE references both `from_address` and `to_address` for address-based backfill; PRED references just `address` (post-unpivot). Plan exposes `address_columns` as a list. Some callers will pass `['from_address', 'to_address']`, others `['address']`. Implementer may prefer two separate args for clarity.
4. **Backwards-compat for old `detected_events_table='_de_detected_events'` arg shape.** Today's macros take a single `detected_events_table` string; the new macro takes a `bridge` dict. Wrappers translate. If implementer wants to also accept the old shape directly, that's optional sugar.
5. **Buffer-day default per side.** Spec defaults pred to `lookback_buffer_days=1` and cte to `0`. Some callers may want explicit override (e.g., `build_chain_date_range_pred_filter` may have its own buffer semantics). Make sure wrappers preserve existing buffer behavior.
6. **Treatment of `extra_clauses`.** Some macros emit ad-hoc OR clauses for specific scenarios. Concrete callers identified:
   - **`build_svm_stablecoin_pred_filter`** — emits `OR dbt_internal_dest.contract_address IN (SELECT contract_address FROM {{ bridge_table }})`. This is a bridge OR with a single-column subquery; not really "extra" — fits the `bridge` parameter cleanly.
   - **`build_hash_based_filter`** — emits hash-equality clauses (e.g., `OR md5_hash NOT IN (SELECT hash FROM <bridge>)`). Genuinely "extra" — doesn't fit the standard `(date OR backfill OR bridge) AND scope` shape. Use `extra_clauses=['<raw SQL>']`.
   - **`build_chain_date_range_pred_filter`** Mode C variants (per `test_chain_date_range_pred_filter.sql` cases 2–8) — when `start_date`/`end_date` are passed, the date clause becomes `BETWEEN`. Handle via `start_date`/`end_date` parameters in `build_incremental_filter` (already in the spec), not `extra_clauses`.

   Implementer may want `extra_clauses` typed (list of dicts with `{clause, parens}`) instead of raw SQL strings for testability. Recommendation: **raw strings for V1, with the contract that each entry is a complete OR-side fragment** (no leading `OR`, no trailing parens — the macro wraps them). Unit-test that single quotes inside `extra_clauses` strings are passed through verbatim (no escaping).

---

## Out of scope

- The chain-IN-clause builder (`build_chain_in_clause.sql`) — separate, fine as is.
- Changing semantic behavior of any filter (this is purely a refactor).
- Adding new filter shapes for cubes that don't have them yet (chain-grain bridge, per #5118 — that's separate).
- Changing the `dbt_internal_dest.` alias convention.
- Migrating coingecko silver/gold filters (they use `build_date_*_filter` which gets covered automatically).

---

## Risks

| Risk | Mitigation |
|------|------------|
| **Subtle SQL divergence causes parity-test failure** | Step 4 (byte-equivalent compile diff) catches this. Migrate one wrapper at a time and re-test. |
| **Parenthesization regression** | Lock test extended. Implementer instructed to never edit emitted parens without updating the test. |
| **Buffer-day off-by-one in some wrappers** | Audit each wrapper's existing behavior against the new defaults. Document any wrapper that needs a non-default `lookback_buffer_days`. |
| **SVM/NEARVM/MOVEVM filters subtly different from EVM** | The SVM/NEARVM/MOVEVM stablecoin filter wrappers must preserve their VM-specific clauses. Use `extra_clauses` parameter. |
| **`fully_backfill_addresses` from Plan 01 + #5115 has additional shape constraints** | Plan 01 + #5115 should land first. Wrapper for `build_ab_*_filter` honors the new validation. |
| **One macro signature is hard to type-check / reason about** | Helper docstring + unit tests serve as the contract. If the signature feels unwieldy, fall back to two side-specific macros (Open Choice #1). |
| **Migration is too risky to do all at once** | Plan recommends one-wrapper-at-a-time migration with parity-test gates. Worst case, abort the migration mid-way — the unmigrated wrappers continue to work. |
| **Dead code lingers** | Step 10 tombstones obsolete macros. Schedule a cleanup PR 1 month after migration to delete tombstones. |

---

## Related

- Parent: #5146
- Hard prerequisite: Plan 05 (`create_session_bridge`).
- Should land after: Plans 01 + 02 (so the new tuple-scope shape is the live shape).
- Reference: `nextgen_dbt/CLAUDE.md` "Chain-Scope Conventions" → "Where the implementation lives" table.
- Reference: `nextgen_dbt/macros/tests/test_pred_filter_parenthesization.sql` (the parens-invariant lock).
- Reference: `nextgen_dbt/macros/tests/test_chain_date_range_pred_filter.sql` (10-case test that the new macro must subsume).
