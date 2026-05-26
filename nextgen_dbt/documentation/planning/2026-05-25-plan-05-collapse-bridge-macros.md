# Plan 05 — Collapse 4 bridge macros into `create_session_bridge`

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** none.
**Blocks:** Plan 04 (and indirectly Plans 01 + 02 once they refactor onto the unified primitive). Plan 06 (the filter macros want to address bridges by name uniformly).

---

## Executive summary

Four sibling bridge-creation macros live in `nextgen_dbt/macros/incremental/`:

| Macro | Lines | Schema | Special handling |
|-------|-------|--------|------------------|
| `create_detected_events_bridge.sql` | 51 | `(topic_zero VARCHAR, indexed_topic_count NUMBER)` | none |
| `create_backfill_targets_bridge.sql` | 65 | `(backfill_type VARCHAR, backfill_value VARCHAR)` | `preserve_case=true` for case-sensitive VMs |
| `create_stablecoin_detection_bridge.sql` | 65 | `(contract_address VARCHAR)` | always lowercased |
| `create_coingecko_correction_bridge.sql` | 121 | `(coingecko_token_id VARCHAR, price_date DATE)` | gated detection + SQL injection guard + manual override path |

All four share an identical structural skeleton: build a list of value tuples from input items, emit `CREATE OR REPLACE TEMPORARY TABLE` either with `AS SELECT … FROM VALUES (...)` (when items exist) or with bare column definitions (when empty). The variations are entirely parameter-shaped: column names, types, value normalization, and whether the data source is a Jinja list or a Snowflake SELECT.

Goal: extract a single `create_session_bridge` macro that subsumes all four. The four existing call sites become thin wrappers (or are replaced by direct calls). Net result: ~302 lines of bridge boilerplate → ~80 lines of macro + thin wrappers.

---

## How they work today — side by side

### 1. `create_detected_events_bridge` (51 lines)

```jinja
{% macro create_detected_events_bridge(table_name, manual_backfill_events, detected_events) %}
    {% set all_events = manual_backfill_events + (detected_events | list) %}
    {% if all_events | length > 0 %}
        {% set values_list = [] %}
        {% for evt in all_events %}
            {% do values_list.append("('" ~ evt.topic_zero ~ "', " ~ evt.itc ~ ")") %}
        {% endfor %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT column1::VARCHAR AS topic_zero, column2::NUMBER AS indexed_topic_count"
            ~ " FROM VALUES " ~ values_list | join(", ")
        ) %}
    {% else %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (topic_zero VARCHAR, indexed_topic_count NUMBER)"
        ) %}
    {% endif %}
{% endmacro %}
```

### 2. `create_backfill_targets_bridge` (65 lines)

Same skeleton + a `(backfill_type, backfill_value)` projection + `preserve_case=false` arg controlling whether contract/address values are lowercased.

### 3. `create_stablecoin_detection_bridge` (65 lines)

Same skeleton + single-column `(contract_address)` projection + always-lowercase normalization.

### 4. `create_coingecko_correction_bridge` (121 lines)

Two variants depending on the `enable_coingecko_correction_detection` var:
- **Detection path:** `CREATE TABLE AS <SELECT SQL>` where the SELECT JOINs bronze/silver coingecko observations to detect drift.
- **Manual path:** `CREATE TABLE AS SELECT … FROM ref('bronze_coingecko_daily_observations') WHERE coingecko_token_id IN (<values>)` with a SQL-injection guard.
- **Empty path:** bare column-definition CREATE.

Three branches, but each one is one of two patterns: SELECT-driven or VALUES-driven.

### The common skeleton

```
1. Build the row source — either VALUES (items list) or a SELECT SQL string.
2. Build the projection — list of (col_name, snowflake_type) tuples + per-column normalization.
3. Emit CREATE OR REPLACE TEMPORARY TABLE <name> AS SELECT … or with bare column defs.
```

---

## Proposed design

### Macro signature

```jinja
{% macro create_session_bridge(
    table_name,
    columns,                {# list of {name, type} dicts or (name, type) tuples #}
    items=none,             {# list of dicts matching column names; values-based path #}
    from_select_sql=none,   {# raw SELECT SQL; SQL-based path (mutually exclusive with items) #}
    normalize=none,         {# dict mapping col_name → 'lower' | callable | none #}
    sql_injection_guard=false  {# enable single-quote check on string values #}
) %}
```

Exactly one of `items` / `from_select_sql` is required.

### `sql_injection_guard` default + per-wrapper policy

**Review feedback 2026-05-25:** Defaulting `sql_injection_guard=false` is a regression vs. the current per-macro state where each bridge wrapper can validate its own inputs. To preserve safety, **the four thin wrappers must each pass `sql_injection_guard=true` when their items originate from `--vars` user input**:

| Wrapper | Source of items | `sql_injection_guard` value |
|---------|-----------------|------------------------------|
| `create_detected_events_bridge` | `fully_backfill_events` var (user-supplied) + Phase 1b detection (trusted dim) | **`true`** — guard the user-input path; detection rows pass through harmlessly (no quotes in hex topic_zero or numeric itc) |
| `create_backfill_targets_bridge` | `fully_backfill_chains/contracts/addresses` vars (all user-supplied) | **`true`** — every item comes from `--vars` |
| `create_stablecoin_detection_bridge` | `fully_backfill_contracts` var + detection (trusted) | **`true`** — same reason as detected_events_bridge |
| `create_coingecko_correction_bridge` | `fully_backfill_coingecko_ids` var (user-supplied) — but this macro already has its own SQL-injection guard inline (`create_coingecko_correction_bridge.sql:95-103`). | Either rely on the existing inline guard (skip `sql_injection_guard=true`) or migrate to the unified guard (cleaner). Pick one; document the choice. |

The wrapper migrations in §"Migration: four wrappers thinned" above should be updated to pass `sql_injection_guard=true` accordingly. The `false` default exists only for internal callers (e.g., Plan 04's `run_upstream_change_detection`) that pass items sourced from trusted upstream queries — never `--vars`. **Each `false` use must justify why the input is trusted, in the calling macro's docstring.**

### Algorithm

```jinja
{% macro create_session_bridge(
    table_name, columns, items=none, from_select_sql=none,
    normalize=none, sql_injection_guard=false
) %}
    {# 1. Validate mutual exclusion #}
    {% if items is not none and from_select_sql is not none %}
        {{ exceptions.raise_compiler_error("create_session_bridge: cannot specify both items and from_select_sql") }}
    {% endif %}

    {# 2. Normalize columns to canonical [(name, type), ...] tuples #}
    {% set col_specs = _normalize_columns(columns) %}

    {# 3. from_select_sql path #}
    {% if from_select_sql is not none %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name ~ " AS " ~ from_select_sql
        ) %}
        {{ return(none) }}
    {% endif %}

    {# 4. VALUES path (non-empty items) #}
    {% if items is not none and items | length > 0 %}
        {% set rows = [] %}
        {% for item in items %}
            {% set row_values = [] %}
            {% for col_spec in col_specs %}
                {% set col_name = col_spec[0] %}
                {% set col_type = col_spec[1] %}
                {% set raw_value = item[col_name] %}
                {% set normalized = _apply_normalize(raw_value, normalize, col_name) %}
                {% if sql_injection_guard and normalized is string and "'" in normalized %}
                    {{ exceptions.raise_compiler_error(
                        "create_session_bridge: value '" ~ normalized ~ "' in column '" ~ col_name ~ "' contains a single quote — unsafe for SQL interpolation."
                    ) }}
                {% endif %}
                {% do row_values.append(_format_value(normalized, col_type)) %}
            {% endfor %}
            {% do rows.append("(" ~ row_values | join(", ") ~ ")") %}
        {% endfor %}

        {% set cast_projection = [] %}
        {% for i in range(col_specs | length) %}
            {% do cast_projection.append(
                "column" ~ (i + 1) ~ "::" ~ col_specs[i][1] ~ " AS " ~ col_specs[i][0]
            ) %}
        {% endfor %}

        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT " ~ cast_projection | join(", ")
            ~ " FROM VALUES " ~ rows | join(", ")
        ) %}
    {% else %}
        {# 5. Empty path #}
        {% set col_defs = [] %}
        {% for col_spec in col_specs %}
            {% do col_defs.append(col_spec[0] ~ " " ~ col_spec[1]) %}
        {% endfor %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (" ~ col_defs | join(", ") ~ ")"
        ) %}
    {% endif %}
{% endmacro %}
```

### Helper macros — full signatures

```jinja
{# nextgen_dbt/macros/incremental/bridge_helpers.sql #}

{% macro _normalize_columns(columns) %}
    {#- Accepts either tuple-form [(name, type), ...] or dict-form [{name, type}, ...].
        Returns canonical list of (name, type) tuples. -#}
    {%- set result = [] -%}
    {%- for c in columns -%}
        {%- if c is mapping -%}
            {%- do result.append((c.name, c.type)) -%}
        {%- elif c is iterable and c is not string -%}
            {# tuple or list #}
            {%- do result.append((c[0], c[1])) -%}
        {%- else -%}
            {{ exceptions.raise_compiler_error("_normalize_columns: column entries must be (name, type) tuples or {name, type} dicts. Got: " ~ c) }}
        {%- endif -%}
    {%- endfor -%}
    {{- return(result) -}}
{% endmacro %}

{% macro _apply_normalize(value, normalize, col_name) %}
    {#- Apply per-column normalization. `normalize` is a dict mapping col_name → strategy.
        Strategies for V1: 'lower' (string lowercasing). Unknown strategies → compile error. -#}
    {%- if normalize is none or col_name not in normalize -%}
        {{- return(value) -}}
    {%- endif -%}
    {%- set strategy = normalize[col_name] -%}
    {%- if strategy == 'lower' -%}
        {{- return(value | lower if value is string else value) -}}
    {%- else -%}
        {{ exceptions.raise_compiler_error("_apply_normalize: unknown strategy '" ~ strategy ~ "' for column '" ~ col_name ~ "'. Supported: 'lower'.") }}
    {%- endif -%}
{% endmacro %}

{% macro _format_value(value, col_type) %}
    {#- Format a value for SQL VALUES (...) emission.

        CONTRACT (review feedback 2026-05-25):
        - VARCHAR: accepts plain UTF-8 strings. Embedded single quotes are
          doubled per ANSI SQL. DOES NOT handle:
            * binary data (BLOB / VARBINARY) — convert at the call site
              (e.g., HEX_ENCODE) before passing
            * dollar-quoted literals ($$...$$) — Snowflake's alternate
              quoting is not recognized; passing strings containing $$
              breaks the emission. Caller responsibility: don't pass
              dollar-quoted values via this path.
            * backslash-escaped sequences — Snowflake's default ANSI mode
              does not interpret \n / \t inside single-quoted strings,
              so they pass through harmlessly. If a future caller uses
              ESCAPE_BACKSLASH session settings, this macro is unsafe.
        - NUMBER / INTEGER / FLOAT: passed via `value | string`. Caller
          must ensure values are numeric; non-numeric strings (e.g.,
          'NaN', 'Infinity') will produce SQL errors at run time.
        - DATE / TIMESTAMP_NTZ: cast at emit time. Value must be in
          ISO-8601 format (YYYY-MM-DD or YYYY-MM-DD HH:MM:SS).
        - NULL: emitted unquoted regardless of col_type.

        If you need to extend the type set, update both this macro and
        `_type_for` in Plan 04's helpers (consistent type vocabulary). -#}
    {%- if value is none -%}
        {{- "NULL" -}}
    {%- elif col_type in ('NUMBER', 'INTEGER', 'FLOAT') -%}
        {{- value | string -}}
    {%- elif col_type == 'DATE' -%}
        {{- "'" ~ value | string ~ "'::DATE" -}}
    {%- elif col_type == 'TIMESTAMP_NTZ' -%}
        {{- "'" ~ value | string ~ "'::TIMESTAMP_NTZ" -}}
    {%- else -%}
        {#- VARCHAR — escape embedded single quotes by doubling. See contract above. -#}
        {{- "'" ~ (value | string | replace("'", "''")) ~ "'" -}}
    {%- endif -%}
{% endmacro %}
```

These three helpers live in `nextgen_dbt/macros/incremental/bridge_helpers.sql` (one file, not three). They're private to `create_session_bridge`; callers should not invoke them directly.

### Migration: four wrappers thinned

Each of the 4 existing macros becomes a thin call site (or is replaced by direct `create_session_bridge` calls; both options listed):

#### 1. `create_detected_events_bridge`

⚠️ **Correction from V0:** the V0 draft used a non-existent `attribute_alias` Jinja filter. Jinja2 has `map(attribute=...)` (extracts) but no rename filter. The correct approach is a manual loop:

```jinja
{% macro create_detected_events_bridge(table_name, manual_backfill_events, detected_events) %}
    {# Normalize the input shape: callers use `.itc` for the indexed_topic_count field
       (see fact_evm_decoded_events.sql:186-189). Project to the bridge's canonical
       column names before delegating to create_session_bridge. #}
    {% set normalized_items = [] %}
    {% for evt in (manual_backfill_events + (detected_events | list)) %}
        {% do normalized_items.append({
            'topic_zero': evt.topic_zero,
            'indexed_topic_count': evt.itc
        }) %}
    {% endfor %}

    {{ create_session_bridge(
        table_name,
        columns=[('topic_zero', 'VARCHAR'), ('indexed_topic_count', 'NUMBER')],
        items=normalized_items
    ) }}
{% endmacro %}
```

**Alternative (cleaner long-term):** rename `evt.itc` to `evt.indexed_topic_count` at the Phase 1b construction site in `fact_evm_decoded_events.sql:186-189` and `fact_evm_token_transfers.sql:185-190`. Then the wrapper can pass `items=(manual_backfill_events + (detected_events | list))` directly without normalization. Implementer chooses; document the decision in the wrapper docstring.

#### 2. `create_backfill_targets_bridge`

```jinja
{% macro create_backfill_targets_bridge(
    table_name, chains=[], contracts=[], addresses=[], preserve_case=false
) %}
    {% set items = [] %}
    {% for c in chains %}
        {% do items.append({'backfill_type': 'chain', 'backfill_value': c | lower}) %}
    {% endfor %}
    {% for c in contracts %}
        {% do items.append({
            'backfill_type': 'contract',
            'backfill_value': (c if preserve_case else c | lower)
        }) %}
    {% endfor %}
    {% for a in addresses %}
        {% do items.append({
            'backfill_type': 'address',
            'backfill_value': (a if preserve_case else a | lower)
        }) %}
    {% endfor %}

    {{ create_session_bridge(
        table_name,
        columns=[('backfill_type', 'VARCHAR'), ('backfill_value', 'VARCHAR')],
        items=items
    ) }}
{% endmacro %}
```

#### 3. `create_stablecoin_detection_bridge`

```jinja
{% macro create_stablecoin_detection_bridge(
    table_name, manual_backfill_contracts, detected_contracts
) %}
    {% set items = [] %}
    {% for c in (manual_backfill_contracts + (detected_contracts | list)) %}
        {% do items.append({'contract_address': c | lower}) %}
    {% endfor %}

    {{ create_session_bridge(
        table_name,
        columns=[('contract_address', 'VARCHAR')],
        items=items
    ) }}
{% endmacro %}
```

#### 4. `create_coingecko_correction_bridge`

```jinja
{% macro create_coingecko_correction_bridge(table_name) %}
    {% set enable_detection = var('enable_coingecko_correction_detection', false) %}
    {% set manual_backfill = var('fully_backfill_coingecko_ids', []) %}

    {% if enable_detection and execute %}
        {% set detect_sql %}
            SELECT DISTINCT coingecko_token_id, price_date FROM (
                ... existing SELECT body ...
            )
        {% endset %}
        {{ create_session_bridge(
            table_name,
            columns=[('coingecko_token_id', 'VARCHAR'), ('price_date', 'DATE')],
            from_select_sql=detect_sql
        ) }}
    {% elif manual_backfill | length > 0 and execute %}
        {# SQL-injection guard runs at the caller for this path because the macro doesn't see the var-level type #}
        ...
        {% set lookup_sql %}
            SELECT coingecko_token_id, price_date FROM {{ ref('bronze_coingecko_daily_observations') }}
            WHERE coingecko_token_id IN ({{ ids_quoted | map('tojson') | join(', ') }})
        {% endset %}
        {{ create_session_bridge(
            table_name,
            columns=[('coingecko_token_id', 'VARCHAR'), ('price_date', 'DATE')],
            from_select_sql=lookup_sql
        ) }}
    {% elif execute %}
        {{ create_session_bridge(
            table_name,
            columns=[('coingecko_token_id', 'VARCHAR'), ('price_date', 'DATE')]
            {# items omitted → empty path #}
        ) }}
    {% endif %}
{% endmacro %}
```

The 121-line coingecko macro thins to ~40 lines, mostly the detection SELECT body.

---

## Migration plan

| Step | Action | Notes |
|------|--------|-------|
| 1 | Implement `create_session_bridge` in `nextgen_dbt/macros/incremental/create_session_bridge.sql`. | Match the spec above. |
| 2 | Implement `_normalize_columns`, `_apply_normalize`, `_format_value` helpers (private; prefix with `_` per convention if any). | Keep them in the same file or a `bridge_helpers.sql` sibling. |
| 3 | Unit tests at `nextgen_dbt/macros/tests/test_create_session_bridge.sql` covering: empty path, values path (single col, multi col), SELECT-SQL path, normalize lower, SQL-injection guard, dict + tuple column form, mixed column types (VARCHAR, NUMBER, DATE), `both items and from_select_sql → error`. | |
| 4 | Migrate each of the 4 wrappers in dependency order: stablecoin_detection_bridge first (simplest), then backfill_targets_bridge, then detected_events_bridge, then coingecko_correction_bridge (most complex). | Test compiled SQL byte-equivalence per the verification workflow below. |
| 5 | Run full nextgen_dbt test suite. Verify no failures. | |
| 6 | Stage rollout in prod. Run decoded_events, token_transfers, address_balances, supply cubes, and coingecko silver/gold one full cycle each. Verify bridge contents match pre-migration in `QUERY_HISTORY`. | |
| 7 | (Optional) Inline the 4 wrappers — replace caller's `create_xxx_bridge(...)` invocations with direct `create_session_bridge(...)` calls. Aggressive cleanup — only do this if call sites are few and readable in inline form. | Recommended: keep wrappers for readability + future flexibility. |
| 8 | Document the macro in `nextgen_dbt/CLAUDE.md` "Detection Bridge Pattern" section. | |

---

## Byte-equivalence verification workflow

The single most important verification step. For each wrapper migration, the implementer runs:

```bash
cd ~/dbt/nextgen_dbt
source ../syncenv

# 1. Pick a consumer model that uses the wrapper. Example: detected_events_bridge → fact_evm_decoded_events
# 2. Compile against main (pre-migration) and capture the bridge SQL
git stash
dbt compile -s fact_evm_decoded_events --target dev > /dev/null
cp target/compiled/artemis_nextgen/models/core/evm/fact_evm_decoded_events.sql /tmp/before.sql

# 3. Pop your migration change
git stash pop

# 4. Re-compile and capture
dbt compile -s fact_evm_decoded_events --target dev > /dev/null
cp target/compiled/artemis_nextgen/models/core/evm/fact_evm_decoded_events.sql /tmp/after.sql

# 5. Diff. Expected: empty diff (or whitespace-only deltas).
diff /tmp/before.sql /tmp/after.sql
# Strict whitespace-equivalent check:
diff -w /tmp/before.sql /tmp/after.sql

# 6. The bridge CREATE happens at run time (Phase 1b execute block), not compile time.
#    To verify the run-time CREATE is identical, run the model in dev with --threads 1 and
#    inspect QUERY_HISTORY for the temp-table CREATE statement.
dbt run -s fact_evm_decoded_events --target dev --threads 1 \
  --vars '{"enable_event_detection": true, "only_run_chains": ["ethereum"]}'

# Then in Snowflake:
# SELECT query_id, query_text FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER(RESULT_LIMIT => 50))
# WHERE query_text ILIKE '%_de_detected_events%' ORDER BY start_time DESC;
```

The compile-time diff covers the inline SQL of the consumer model. The QUERY_HISTORY inspection covers the execute-time bridge CREATE (which is what changes when you migrate the bridge macro). Both must show no semantic change.

## Acceptance criteria

1. `nextgen_dbt/macros/incremental/create_session_bridge.sql` exists, compiles, passes unit tests.
2. All 4 existing bridge wrappers delegate to `create_session_bridge` (or are deleted with callers updated to inline).
3. Compiled SQL for every consumer (decoded_events, token_transfers, address_balances, supply cubes, coingecko silver/gold) is functionally equivalent before and after migration. Verify via Snowflake `QUERY_HISTORY` on bridge `CREATE OR REPLACE TEMPORARY TABLE` text.
4. No regressions in nextgen_dbt test suite.
5. SQL-injection guard prevents bad values: a `--vars '{"fully_backfill_coingecko_ids": ["bad'value"]}'` payload fails loud at compile time.
6. Normalization works correctly: contract addresses are lowercased; case-sensitive scopes (TVM/XRPL/Stellar) honor `preserve_case=true`.
7. SELECT-driven path supports arbitrary SQL bodies (verify via coingecko detection path).
8. `nextgen_dbt/CLAUDE.md` "Detection Bridge Pattern" references the new primitive.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/macros/incremental/create_session_bridge.sql` (NEW) | Core macro. |
| `nextgen_dbt/macros/incremental/bridge_helpers.sql` (NEW, optional) | Private helpers if extracted. |
| `nextgen_dbt/macros/incremental/create_detected_events_bridge.sql` | Thinned to wrapper. |
| `nextgen_dbt/macros/incremental/create_backfill_targets_bridge.sql` | Thinned to wrapper. |
| `nextgen_dbt/macros/incremental/create_stablecoin_detection_bridge.sql` | Thinned to wrapper. |
| `nextgen_dbt/macros/incremental/create_coingecko_correction_bridge.sql` | Thinned to wrapper. |
| `nextgen_dbt/macros/tests/test_create_session_bridge.sql` (NEW) | Unit-test matrix. |
| `nextgen_dbt/CLAUDE.md` | "Detection Bridge Pattern" updated. |
| `nextgen_dbt/models/core/evm/CLAUDE.md` | Detection Bridge Pattern section updated. |

---

## Open implementation choices

1. **Column-form syntax (dict vs tuple).** Spec accepts both `[('topic_zero', 'VARCHAR'), ('itc', 'NUMBER')]` and `[{'name': 'topic_zero', 'type': 'VARCHAR'}, ...]`. Implementer chooses one canonical form for callers; the other becomes optional sugar. Recommendation: tuple form (less verbose).
2. **Normalize via callable.** The `normalize` parameter accepts `'lower'` as a string. Implementer may also support arbitrary Jinja callables for forward flexibility. Recommendation: only `'lower'` for V1; revisit when a second case emerges.

   **Collision handling:** if a column appears in multiple bridge calls with different normalization rules, that's a bug at the caller — each `create_session_bridge` call is independent and only normalizes its own items. Document this in the macro docstring.
3. **SQL-injection guard scope.** When `from_select_sql` is given, the macro can't enforce SQL-injection guards on values inside the SELECT — that's the caller's responsibility. Document this clearly.
4. **Deleting the 4 wrappers vs keeping them.** Wrappers add ~15 lines each (totalling ~60 line vs ~302 today). Keep them as named entry points for code readability; alternatively delete them and have callers invoke `create_session_bridge` directly with the per-shape boilerplate inlined. Recommendation: **keep wrappers** for now.
5. **Type inference.** Optional sugar: if `columns` is omitted but `items` is provided, infer types from the first item's values. Adds complexity; recommend deferring.

---

## Out of scope

- Bridge consumer logic (the CTE/pred filter macros) — Plan 06.
- Detection algorithm extraction — Plan 03.
- Watermark advance logic — already covered by `update_metadata_recency`.
- Persistent bridges (e.g., the metadata_recency table itself). This plan is for session-scoped temp tables only.

---

## Risks

| Risk | Mitigation |
|------|------------|
| Macro behavior diverges from existing wrappers in edge cases (e.g., empty list handling, NULL items) | Unit test matrix covers every branch. Migrate one wrapper at a time and verify each. |
| `VALUES (…)` syntax for many columns is verbose; long bridges (10k+ rows) produce huge SQL strings | Existing macros already have this issue — no regression. Future optimization: use Snowflake bind variables for very large bridges. Out of scope for this plan. |
| Coingecko detection's `IS DISTINCT FROM` semantics depend on Snowflake-specific behavior that may not transfer cleanly to other warehouses | This macro is Snowflake-only by design (matches the rest of nextgen_dbt). Document. |
| Wrappers kept "for readability" become dead weight if all callers inline | Re-evaluate after migration: if no caller uses a wrapper for 6 months, delete it. |
| Helper macros (`_normalize_columns`, etc.) shadowed by other macros with similar names | Use a clear prefix (`_bridge_*`) or namespace via folder. |

---

## Related

- Parent: #5146
- Required by: Plan 04 (`run_upstream_change_detection` calls `create_session_bridge`).
- Required by: Plan 06 (the filter macros want to address bridges by name uniformly — knowing they all have the same shape simplifies the filter contract).
- Reference: all four existing bridge macros under `nextgen_dbt/macros/incremental/`.
- Reference: `nextgen_dbt/models/core/evm/CLAUDE.md` "Detection Bridge Pattern" section.
