{% test compare_to_legacy(model, unique_key, include_columns=[], column_mappings={}, aggregate_columns=[], numeric_columns=[], timestamp_columns=[], variant_columns=[], legacy_table=none, lookback_days=3, join_override=none, chain_filter=none, extra_where=none, numeric_tolerance=none) %}
{#
    Generic test to compare gold/core models vs legacy fact tables.

    Auto-detects chain and model_type from model name (gold_{chain}_{model_type}).

    Parameters (passed from schema.yml):
      - unique_key: Required. Column(s) to join on (used for display and default join).
      - include_columns: Columns to compare (if empty, no row-level comparison is done).
      - column_mappings: Maps new column names to legacy names WHERE THEY DIFFER ONLY.
                        Columns with same name in both tables don't need mapping.
      - aggregate_columns: Columns to compare via daily SUM (must be in include_columns or have same name).
      - numeric_columns: Columns to compare as numbers. Strict equality by default,
                        or within relative tolerance if numeric_tolerance is set.
      - numeric_tolerance: Relative tolerance for numeric columns (e.g., 1e-6 = 0.0001%).
                          When set, numeric comparison uses ABS(a-b)/NULLIF(GREATEST(ABS(a),ABS(b)),0) > tolerance
                          instead of IS DISTINCT FROM. Catches material issues (wrong decimals, missing data)
                          while allowing FLOAT vs NUMBER precision differences.
      - timestamp_columns: Columns to compare as timestamps (exact match, no varchar cast).
      - variant_columns: Columns to compare via HASH() (order-independent VARIANT comparison).
      - legacy_table: Override auto-derived legacy table name.
      - lookback_days: Number of days to look back (default: 3). Set to 0 or null for full scan.
      - join_override: Custom SQL join condition (use 'n.' for new table, 'l.' for legacy).
      - chain_filter: Filter nextgen model to a specific chain (e.g., 'tempo'). Adds
                      AND artemis_chain_id = '<value>' to all nextgen-side WHERE clauses.
      - extra_where: Additional WHERE clause for the nextgen model (e.g., contract_address filter).
                     Applied with no prefix in standalone queries, 'n.' prefix in joined queries.

    FAILS on:
      - Row-level data mismatches for rows that exist in BOTH tables
      - Aggregate mismatches (daily SUM differs) for overlapping rows

    Type-Aware Comparison:
      - numeric_columns: Compared as numbers (strict equality)
      - timestamp_columns: Compared as timestamps (exact match)
      - variant_columns: Compared via HASH() (content-aware, order-independent)
      - All others: VARCHAR comparison with NULL/empty string normalization

    NULL/Empty String Handling (for varchar columns):
      - NULL and empty string ('') are treated as equivalent
      - 'value' vs 'other_value' → FAIL
      - NULL vs NULL → OK
      - '' vs '' → OK
      - NULL vs '' → OK
#}

{# Get model identifier and derive legacy table name #}
{% set model_identifier = model.identifier %}

{# Parse chain and model_type from legacy_table if provided, otherwise from model name #}
{% if legacy_table %}
    {% set legacy_table_name = legacy_table %}
    {% set name_parts = legacy_table.replace('fact_', '').split('_') %}
    {% set chain = name_parts[0] if name_parts|length > 0 else 'unknown' %}
    {% set model_type = name_parts[1] if name_parts|length > 1 else 'unknown' %}
{% else %}
    {% set name_parts = model_identifier.replace('gold_', '').replace('fact_', '').split('_') %}
    {% set chain = name_parts[0] if name_parts|length > 0 else 'unknown' %}
    {% set model_type = name_parts[1] if name_parts|length > 1 else 'unknown' %}
    {% set legacy_table_name = 'fact_' ~ chain ~ '_' ~ model_type %}
{% endif %}

{# Get legacy source reference for FQN resolution #}
{% set legacy_source_ref = source('LEGACY_PROD', legacy_table_name) %}

{# Convert unique_key to list if it's a string #}
{% set unique_key_list = [unique_key] if unique_key is string else unique_key %}

{# Convert include_columns to list if it's a string #}
{% set include_columns_list = [include_columns] if include_columns is string else include_columns %}

{# Convert aggregate_columns to list if it's a string #}
{% set agg_columns = [aggregate_columns] if aggregate_columns is string else aggregate_columns %}

{# Convert numeric_columns to list if it's a string #}
{% set numeric_columns_list = [numeric_columns] if numeric_columns is string else numeric_columns %}

{# Convert timestamp_columns to list if it's a string #}
{% set timestamp_columns_list = [timestamp_columns] if timestamp_columns is string else timestamp_columns %}

{# Convert variant_columns to list if it's a string #}
{% set variant_columns_list = [variant_columns] if variant_columns is string else variant_columns %}

{# Build reusable filter clauses for chain_filter + extra_where #}
{# Three prefix variants: none (standalone), n. (joined as n), g. (debug queries) #}
{% set _cf = chain_filter %}
{% set _ew = extra_where %}
{% set model_filter = '' %}
{% set model_filter_n = '' %}
{% set model_filter_g = '' %}
{% if _cf %}
    {% set model_filter = model_filter ~ " AND chain = '" ~ _cf ~ "'" %}
    {% set model_filter_n = model_filter_n ~ " AND n.chain = '" ~ _cf ~ "'" %}
    {% set model_filter_g = model_filter_g ~ " AND g.chain = '" ~ _cf ~ "'" %}
{% endif %}
{% if _ew %}
    {% set model_filter = model_filter ~ " AND (" ~ _ew ~ ")" %}
    {% set model_filter_n = model_filter_n ~ " AND (n." ~ _ew ~ ")" %}
    {% set model_filter_g = model_filter_g ~ " AND (g." ~ _ew ~ ")" %}
{% endif %}

{# Build join condition from unique key or use override #}
{% if join_override %}
    {% set join_condition = join_override %}
{% else %}
    {% set join_conditions = [] %}
    {% for key in unique_key_list %}
        {% set legacy_key = column_mappings.get(key, key) %}
        {% do join_conditions.append('n.' ~ key ~ ' = l.' ~ legacy_key) %}
    {% endfor %}
    {% set join_condition = join_conditions | join(' AND ') %}
{% endif %}

{# Build comparison columns list from include_columns #}
{# Each column gets its legacy name from column_mappings (if different) or assumes same name #}
{% set compare_columns = [] %}
{% for col in include_columns_list %}
    {% if col not in unique_key_list %}
        {% set legacy_col = column_mappings.get(col, col) %}
        {% set col_type = ('numeric_tolerant' if numeric_tolerance is not none else 'numeric') if col in numeric_columns_list else ('timestamp' if col in timestamp_columns_list else ('variant' if col in variant_columns_list else 'varchar')) %}
        {% do compare_columns.append({'new': col, 'legacy': legacy_col, 'type': col_type}) %}
    {% endif %}
{% endfor %}

{# Build aggregate columns list - must reference valid columns #}
{% set valid_agg_columns = [] %}
{% for col in agg_columns %}
    {% set legacy_col = column_mappings.get(col, col) %}
    {% do valid_agg_columns.append({'new': col, 'legacy': legacy_col}) %}
{% endfor %}

{# Determine if we're using lookback or full scan #}
{% set use_lookback = lookback_days is not none and lookback_days > 0 %}

{# Track aggregate mismatches for final test result #}
{% set has_aggregate_mismatch = namespace(value=false) %}
{% set aggregate_mismatch_details = namespace(value=[]) %}

{% if execute and flags.WHICH in ('run', 'test', 'build') %}
    {# Log test header #}
    {{ log("", info=true) }}
    {{ log("╔════════════════════════════════════════════════════════════════════════════════╗", info=true) }}
    {{ log("║  " ~ (chain | upper ~ " " ~ model_type | upper ~ " - DAILY COMPARISON").center(76) ~ "  ║", info=true) }}
    {{ log("║  " ~ ("New: " ~ model_identifier ~ " vs Legacy: " ~ legacy_table_name).center(76) ~ "  ║", info=true) }}
    {% if use_lookback %}
    {{ log("║  " ~ ("Lookback: " ~ lookback_days ~ " days").center(76) ~ "  ║", info=true) }}
    {% else %}
    {{ log("║  " ~ "Lookback: FULL SCAN".center(76) ~ "  ║", info=true) }}
    {% endif %}
    {% if _cf %}
    {{ log("║  " ~ ("Chain filter: " ~ _cf).center(76) ~ "  ║", info=true) }}
    {% endif %}
    {% if _ew %}
    {{ log("║  " ~ ("Extra filter: " ~ _ew[:60]).center(76) ~ "  ║", info=true) }}
    {% endif %}
    {{ log("╚════════════════════════════════════════════════════════════════════════════════╝", info=true) }}
    {{ log("", info=true) }}
    
    {# Log columns being compared #}
    {% if compare_columns | length > 0 %}
        {{ log("📋 COLUMNS BEING COMPARED (row-level):", info=true) }}
        {% for col in compare_columns %}
            {% set type_indicator = " [numeric]" if col['type'] == 'numeric' else (" [timestamp]" if col['type'] == 'timestamp' else (" [variant/HASH]" if col['type'] == 'variant' else "")) %}
            {% if col['new'] == col['legacy'] %}
                {{ log("   • " ~ col['new'] ~ type_indicator, info=true) }}
            {% else %}
                {{ log("   • " ~ col['new'] ~ " → " ~ col['legacy'] ~ " (legacy)" ~ type_indicator, info=true) }}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}
    {% else %}
        {{ log("⚠️  No columns in include_columns - no row-level comparison will be done.", info=true) }}
        {{ log("", info=true) }}
    {% endif %}
    
    {% if valid_agg_columns | length > 0 %}
        {{ log("📊 AGGREGATE COLUMNS (daily sums - STRICT matching):", info=true) }}
        {% for col in valid_agg_columns %}
            {% if col['new'] == col['legacy'] %}
                {{ log("   • " ~ col['new'], info=true) }}
            {% else %}
                {{ log("   • " ~ col['new'] ~ " → " ~ col['legacy'] ~ " (legacy)", info=true) }}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}
    {% endif %}
    
    {# Get comprehensive daily stats #}
    {% set daily_stats_query %}
        WITH 
        {% if use_lookback %}
        new_range AS (
            SELECT 
                DATEADD(day, -{{ lookback_days }}, CURRENT_DATE()) AS min_date,
                CURRENT_DATE() AS max_date
        ),
        {% else %}
        new_range AS (
            SELECT
                MIN(DATE(block_timestamp)) AS min_date,
                MAX(DATE(block_timestamp)) AS max_date
            FROM {{ model }}
            WHERE 1=1 {{ model_filter }}
        ),
        {% endif %}
        daily_new AS (
            SELECT
                DATE(block_timestamp) AS block_date,
                COUNT(*) AS row_count
                {% for col in valid_agg_columns %}
                , SUM({{ col['new'] }}) AS sum_{{ col['new'] }}
                {% endfor %}
            FROM {{ model }}
            WHERE DATE(block_timestamp) >= (SELECT min_date FROM new_range)
              AND DATE(block_timestamp) <= (SELECT max_date FROM new_range)
              {% if use_lookback %}
              AND block_date >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
              AND block_date <= CURRENT_DATE()
              {% endif %}
              {{ model_filter }}
            GROUP BY DATE(block_timestamp)
        ),
        daily_legacy AS (
            SELECT 
                DATE(block_timestamp) AS block_date, 
                COUNT(*) AS row_count
                {% for col in valid_agg_columns %}
                , SUM({{ col['legacy'] }}) AS sum_{{ col['new'] }}
                {% endfor %}
            FROM {{ legacy_source_ref }}
            WHERE DATE(block_timestamp) >= (SELECT min_date FROM new_range)
              AND DATE(block_timestamp) <= (SELECT max_date FROM new_range)
            GROUP BY DATE(block_timestamp)
        ),
        daily_overlap AS (
            SELECT
                DATE(n.block_timestamp) AS block_date,
                COUNT(*) AS overlap_count
                {% for col in valid_agg_columns %}
                , SUM(n.{{ col['new'] }}) AS new_sum_{{ col['new'] }}
                , SUM(l.{{ col['legacy'] }}) AS legacy_sum_{{ col['new'] }}
                {% endfor %}
            FROM {{ model }} n
            INNER JOIN {{ legacy_source_ref }} l
                ON {{ join_condition }}
            WHERE DATE(n.block_timestamp) >= (SELECT min_date FROM new_range)
              AND DATE(n.block_timestamp) <= (SELECT max_date FROM new_range)
              {% if use_lookback %}
              AND n.block_date >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
              AND n.block_date <= CURRENT_DATE()
              AND DATE(l.block_timestamp) >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
              AND DATE(l.block_timestamp) <= CURRENT_DATE()
              {% endif %}
              {{ model_filter_n }}
            GROUP BY 1
        )
        SELECT 
            COALESCE(dn.block_date, dl.block_date) AS block_date,
            COALESCE(dn.row_count, 0) AS new_rows,
            COALESCE(dl.row_count, 0) AS legacy_rows,
            COALESCE(do.overlap_count, 0) AS overlap_rows
            {% for col in valid_agg_columns %}
            , COALESCE(do.new_sum_{{ col['new'] }}, 0) AS new_{{ col['new'] }}
            , COALESCE(do.legacy_sum_{{ col['new'] }}, 0) AS legacy_{{ col['new'] }}
            {% endfor %}
        FROM daily_new dn
        FULL OUTER JOIN daily_legacy dl ON dn.block_date = dl.block_date
        LEFT JOIN daily_overlap do ON COALESCE(dn.block_date, dl.block_date) = do.block_date
        ORDER BY block_date
    {% endset %}
    
    {% set daily_results = run_query(daily_stats_query) %}
    
    {# Row Counts Table #}
    {{ log("📊 ROW COUNTS", info=true) }}
    {{ log("┌──────────────┬──────────┬──────────┬──────────┬──────────┐", info=true) }}
    {{ log("│     DATE     │    NEW   │  LEGACY  │  OVERLAP │  STATUS  │", info=true) }}
    {{ log("├──────────────┼──────────┼──────────┼──────────┼──────────┤", info=true) }}
    
    {% set total_new = namespace(value=0) %}
    {% set total_legacy = namespace(value=0) %}
    {% set total_overlap = namespace(value=0) %}
    
    {% if daily_results and daily_results.rows %}
        {% for row in daily_results.rows %}
            {% set block_date = row[0]|string %}
            {% set new_rows = row[1]|int %}
            {% set legacy_rows = row[2]|int %}
            {% set overlap_rows = row[3]|int %}
            
            {% set total_new.value = total_new.value + new_rows %}
            {% set total_legacy.value = total_legacy.value + legacy_rows %}
            {% set total_overlap.value = total_overlap.value + overlap_rows %}
            
            {% if new_rows == legacy_rows %}
                {% set status = "✓" %}
            {% elif new_rows > legacy_rows %}
                {% set status = "+" ~ (new_rows - legacy_rows)|string %}
            {% else %}
                {% set status = (new_rows - legacy_rows)|string %}
            {% endif %}
            
            {{ log("│ " ~ block_date|center(12) ~ " │ " ~ (new_rows|string).rjust(8) ~ " │ " ~ (legacy_rows|string).rjust(8) ~ " │ " ~ (overlap_rows|string).rjust(8) ~ " │ " ~ status|center(8) ~ " │", info=true) }}
        {% endfor %}
    {% endif %}
    
    {{ log("├──────────────┼──────────┼──────────┼──────────┼──────────┤", info=true) }}
    {{ log("│    TOTAL     │ " ~ (total_new.value|string).rjust(8) ~ " │ " ~ (total_legacy.value|string).rjust(8) ~ " │ " ~ (total_overlap.value|string).rjust(8) ~ " │          │", info=true) }}
    {{ log("└──────────────┴──────────┴──────────┴──────────┴──────────┘", info=true) }}
    
    {{ log("", info=true) }}
    
    {# Aggregate Comparisons for each column - STRICT (will fail test) #}
    {% for col in valid_agg_columns %}
        {% set col_idx = loop.index0 %}
        {{ log("📊 " ~ col['new'] | upper ~ " (overlapping rows only) - STRICT", info=true) }}
        {{ log("┌──────────────┬──────────────────┬──────────────────┬──────────┐", info=true) }}
        {{ log("│     DATE     │       NEW        │      LEGACY      │  MATCH?  │", info=true) }}
        {{ log("├──────────────┼──────────────────┼──────────────────┼──────────┤", info=true) }}
        
        {% if daily_results and daily_results.rows %}
            {% for row in daily_results.rows %}
                {% set block_date = row[0]|string %}
                {# Column indices: 0=date, 1=new_rows, 2=legacy_rows, 3=overlap, then pairs of new/legacy for each agg col #}
                {% set col_offset = 4 + (col_idx * 2) %}
                {% set new_val = row[col_offset]|int %}
                {% set legacy_val = row[col_offset + 1]|int %}
                {% set match = "✓" if new_val == legacy_val else "❌ FAIL" %}
                
                {# Track aggregate mismatches #}
                {% if new_val != legacy_val %}
                    {% set has_aggregate_mismatch.value = true %}
                    {% do aggregate_mismatch_details.value.append({'date': block_date, 'column': col['new'], 'new': new_val, 'legacy': legacy_val}) %}
                {% endif %}
                
                {{ log("│ " ~ block_date|center(12) ~ " │ " ~ (new_val|string).rjust(16) ~ " │ " ~ (legacy_val|string).rjust(16) ~ " │ " ~ match|center(8) ~ " │", info=true) }}
            {% endfor %}
        {% endif %}
        {{ log("└──────────────┴──────────────────┴──────────────────┴──────────┘", info=true) }}
        {{ log("", info=true) }}
    {% endfor %}
    
    {# Report aggregate mismatch summary if any #}
    {% if has_aggregate_mismatch.value %}
        {{ log("❌ AGGREGATE MISMATCH DETECTED - Test will FAIL", info=true) }}
        {{ log("   The following aggregate columns have mismatches on overlapping rows:", info=true) }}
        {% for detail in aggregate_mismatch_details.value %}
            {{ log("   • " ~ detail['date'] ~ " | " ~ detail['column'] ~ ": new=" ~ detail['new'] ~ ", legacy=" ~ detail['legacy'], info=true) }}
        {% endfor %}
        {{ log("", info=true) }}
    {% endif %}
    
    {# Get row-level mismatch details with ALL mismatched columns per row #}
    {% if compare_columns | length > 0 %}
        {% set mismatch_stats_query %}
            WITH 
            {% if use_lookback %}
            new_range AS (
                SELECT 
                    DATEADD(day, -{{ lookback_days }}, CURRENT_DATE()) AS min_date,
                    CURRENT_DATE() AS max_date
            ),
            {% else %}
            new_range AS (
                SELECT MIN(DATE(block_timestamp)) AS min_date, MAX(DATE(block_timestamp)) AS max_date
                FROM {{ model }}
                WHERE 1=1 {{ model_filter }}
            ),
            {% endif %}
            mismatches AS (
                SELECT
                    DATE(n.block_timestamp) AS block_date,
                    {% for key in unique_key_list %}
                    n.{{ key }},
                    {% endfor %}
                    {# Count how many columns mismatch per row #}
                    (
                        {% for col in compare_columns %}
                        {% if not loop.first %} + {% endif %}
                        CASE WHEN {% if col['type'] == 'numeric' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'numeric_tolerant' %}(n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }} AND ABS(COALESCE(n.{{ col['new'] }}, 0) - COALESCE(l.{{ col['legacy'] }}, 0)) / NULLIF(GREATEST(ABS(COALESCE(n.{{ col['new'] }}, 0)), ABS(COALESCE(l.{{ col['legacy'] }}, 0))), 0) > {{ numeric_tolerance }}){% elif col['type'] == 'timestamp' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'variant' %}HASH(n.{{ col['new'] }}) IS DISTINCT FROM HASH(l.{{ col['legacy'] }}){% else %}COALESCE(n.{{ col['new'] }}::varchar, '') != COALESCE(l.{{ col['legacy'] }}::varchar, ''){% endif %} THEN 1 ELSE 0 END
                        {% endfor %}
                    ) AS mismatch_count,
                    {# Build list of mismatched column names #}
                    ARRAY_TO_STRING(ARRAY_COMPACT(ARRAY_CONSTRUCT(
                        {% for col in compare_columns %}
                        {% if not loop.first %}, {% endif %}
                        CASE WHEN {% if col['type'] == 'numeric' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'numeric_tolerant' %}(n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }} AND ABS(COALESCE(n.{{ col['new'] }}, 0) - COALESCE(l.{{ col['legacy'] }}, 0)) / NULLIF(GREATEST(ABS(COALESCE(n.{{ col['new'] }}, 0)), ABS(COALESCE(l.{{ col['legacy'] }}, 0))), 0) > {{ numeric_tolerance }}){% elif col['type'] == 'timestamp' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'variant' %}HASH(n.{{ col['new'] }}) IS DISTINCT FROM HASH(l.{{ col['legacy'] }}){% else %}COALESCE(n.{{ col['new'] }}::varchar, '') != COALESCE(l.{{ col['legacy'] }}::varchar, ''){% endif %} THEN '{{ col['new'] }}' ELSE NULL END
                        {% endfor %}
                    )), ', ') AS mismatched_columns
                    {# For numeric/numeric_tolerant columns, include values and relative delta (cast to varchar for Jinja rendering) #}
                    {% for col in compare_columns %}
                    {% if col['type'] in ('numeric', 'numeric_tolerant') %}
                    , COALESCE(n.{{ col['new'] }}::varchar, 'NULL') AS new_{{ col['new'] }}
                    , COALESCE(l.{{ col['legacy'] }}::varchar, 'NULL') AS legacy_{{ col['new'] }}
                    , COALESCE(ROUND(100.0 * ABS(COALESCE(n.{{ col['new'] }}, 0) - COALESCE(l.{{ col['legacy'] }}, 0)) / NULLIF(GREATEST(ABS(COALESCE(n.{{ col['new'] }}, 0)), ABS(COALESCE(l.{{ col['legacy'] }}, 0))), 0), 4)::varchar, 'N/A') AS delta_pct_{{ col['new'] }}
                    {% endif %}
                    {% endfor %}
                FROM {{ model }} n
                INNER JOIN {{ legacy_source_ref }} l
                    ON {{ join_condition }}
                WHERE DATE(n.block_timestamp) >= (SELECT min_date FROM new_range)
                  AND DATE(n.block_timestamp) <= (SELECT max_date FROM new_range)
                  {% if use_lookback %}
                  AND n.block_date >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
                  AND n.block_date <= CURRENT_DATE()
                  AND DATE(l.block_timestamp) >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
                  AND DATE(l.block_timestamp) <= CURRENT_DATE()
                  {% endif %}
                  {{ model_filter_n }}
                  AND (
                    {% for col in compare_columns %}
                    {% if not loop.first %}OR {% endif %}
                    {% if col['type'] == 'numeric' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'numeric_tolerant' %}(n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }} AND ABS(COALESCE(n.{{ col['new'] }}, 0) - COALESCE(l.{{ col['legacy'] }}, 0)) / NULLIF(GREATEST(ABS(COALESCE(n.{{ col['new'] }}, 0)), ABS(COALESCE(l.{{ col['legacy'] }}, 0))), 0) > {{ numeric_tolerance }}){% elif col['type'] == 'timestamp' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'variant' %}HASH(n.{{ col['new'] }}) IS DISTINCT FROM HASH(l.{{ col['legacy'] }}){% else %}COALESCE(n.{{ col['new'] }}::varchar, '') != COALESCE(l.{{ col['legacy'] }}::varchar, ''){% endif %}
                    {% endfor %}
                  )
            )
            SELECT
                block_date,
                {% for key in unique_key_list %}
                {{ key }},
                {% endfor %}
                mismatch_count,
                mismatched_columns
                {% for col in compare_columns %}
                {% if col['type'] in ('numeric', 'numeric_tolerant') %}
                , new_{{ col['new'] }}
                , legacy_{{ col['new'] }}
                , delta_pct_{{ col['new'] }}
                {% endif %}
                {% endfor %}
            FROM mismatches
            ORDER BY block_date, {% for key in unique_key_list %}{{ key }}{% if not loop.last %}, {% endif %}{% endfor %}
            LIMIT 10
        {% endset %}
        
        {% set mismatch_results = run_query(mismatch_stats_query) %}
        
        {# Identify which numeric columns exist for delta reporting #}
        {% set numeric_compare_columns = [] %}
        {% for col in compare_columns %}
            {% if col['type'] in ('numeric', 'numeric_tolerant') %}
                {% do numeric_compare_columns.append(col) %}
            {% endif %}
        {% endfor %}

        {{ log("📊 ROW-LEVEL MISMATCHES (up to 10 example rows)", info=true) }}
        {% if mismatch_results and mismatch_results.rows | length > 0 %}
            {{ log("┌──────────────┬──────────────────────────────┬───────────┬────────────────────────────────────────┐", info=true) }}
            {{ log("│     DATE     │          UNIQUE KEY          │ # COLUMNS │         MISMATCHED COLUMNS             │", info=true) }}
            {{ log("├──────────────┼──────────────────────────────┼───────────┼────────────────────────────────────────┤", info=true) }}
            {% for row in mismatch_results.rows %}
                {% set unique_key_display = row[1]|string %}
                {% if unique_key_list | length > 1 %}
                    {% set unique_key_display = row[1]|string ~ ', ' ~ row[2]|string %}
                {% endif %}
                {% set col_count_idx = unique_key_list | length + 1 %}
                {% set col_names_idx = unique_key_list | length + 2 %}
                {% set col_names = row[col_names_idx]|string if row[col_names_idx] else '' %}
                {{ log("│ " ~ (row[0]|string)|center(12) ~ " │ " ~ unique_key_display.ljust(28)[:28] ~ " │ " ~ (row[col_count_idx]|string).center(9) ~ " │ " ~ col_names.ljust(38)[:38] ~ " │", info=true) }}
            {% endfor %}
            {{ log("└──────────────┴──────────────────────────────┴───────────┴────────────────────────────────────────┘", info=true) }}

            {# Show numeric deltas if any numeric columns exist #}
            {% if numeric_compare_columns | length > 0 %}
                {{ log("", info=true) }}
                {{ log("📐 NUMERIC DELTAS (first 10 mismatched rows):", info=true) }}
                {# Delta columns start after: block_date(1) + unique_keys(N) + mismatch_count(1) + mismatched_columns(1) #}
                {% set delta_base_idx = unique_key_list | length + 3 %}
                {% for row in mismatch_results.rows %}
                    {% set unique_key_display = row[1]|string %}
                    {% if unique_key_list | length > 1 %}
                        {% set unique_key_display = row[1]|string ~ ',' ~ row[2]|string %}
                    {% endif %}
                    {% for col in numeric_compare_columns %}
                        {% set col_offset = delta_base_idx + (loop.index0 * 3) %}
                        {{ log("   " ~ unique_key_display[:30] ~ " | " ~ col['new'] ~ ": new=" ~ (row[col_offset]|string)[:18] ~ " legacy=" ~ (row[col_offset + 1]|string)[:18] ~ " delta=" ~ (row[col_offset + 2]|string) ~ "%", info=true) }}
                    {% endfor %}
                {% endfor %}
            {% endif %}
            
            {# Print debug queries for investigating failures #}
            {{ log("", info=true) }}
            {{ log("🔍 DEBUG QUERIES (run in Snowflake to investigate):", info=true) }}
            {{ log("", info=true) }}
            
            {# Get resolved table names using source metadata #}
            {% set new_table_fqn = model.database ~ '.' ~ model.schema ~ '.' ~ model.identifier %}
            {% set legacy_table_fqn = legacy_source_ref.database ~ '.' ~ legacy_source_ref.schema ~ '.' ~ legacy_source_ref.identifier %}
            
            {# Build column select list for debug queries #}
            {% set debug_columns = [] %}
            {% for key in unique_key_list %}
                {% do debug_columns.append('g.' ~ key) %}
            {% endfor %}
            {% do debug_columns.append('g.block_timestamp') %}
            {% for col in compare_columns %}
                {% do debug_columns.append('g.' ~ col['new'] ~ ' AS gold_' ~ col['new']) %}
                {% do debug_columns.append('l.' ~ col['legacy'] ~ ' AS legacy_' ~ col['legacy']) %}
                {% if col['type'] == 'numeric' %}
                    {% do debug_columns.append("CASE WHEN g." ~ col['new'] ~ " IS DISTINCT FROM l." ~ col['legacy'] ~ " THEN '❌' ELSE '✓' END AS " ~ col['new'] ~ "_match") %}
                {% elif col['type'] == 'numeric_tolerant' %}
                    {% do debug_columns.append("CASE WHEN (g." ~ col['new'] ~ " IS DISTINCT FROM l." ~ col['legacy'] ~ " AND ABS(COALESCE(g." ~ col['new'] ~ ", 0) - COALESCE(l." ~ col['legacy'] ~ ", 0)) / NULLIF(GREATEST(ABS(COALESCE(g." ~ col['new'] ~ ", 0)), ABS(COALESCE(l." ~ col['legacy'] ~ ", 0))), 0) > " ~ numeric_tolerance ~ ") THEN '❌' ELSE '✓' END AS " ~ col['new'] ~ "_match") %}
                {% elif col['type'] == 'timestamp' %}
                    {% do debug_columns.append("CASE WHEN g." ~ col['new'] ~ " IS DISTINCT FROM l." ~ col['legacy'] ~ " THEN '❌' ELSE '✓' END AS " ~ col['new'] ~ "_match") %}
                {% elif col['type'] == 'variant' %}
                    {% do debug_columns.append("CASE WHEN HASH(g." ~ col['new'] ~ ") IS DISTINCT FROM HASH(l." ~ col['legacy'] ~ ") THEN '❌' ELSE '✓' END AS " ~ col['new'] ~ "_match") %}
                {% else %}
                    {% do debug_columns.append("CASE WHEN COALESCE(g." ~ col['new'] ~ "::varchar, '') != COALESCE(l." ~ col['legacy'] ~ "::varchar, '') THEN '❌' ELSE '✓' END AS " ~ col['new'] ~ "_match") %}
                {% endif %}
            {% endfor %}
            
            {# Build join condition for debug queries - respects join_override #}
            {% set debug_join_parts = [] %}
            {% if join_override %}
                {# Replace n. with g. for debug queries #}
                {% set debug_join_condition = join_override | replace('n.', 'g.') %}
                {% do debug_join_parts.append(debug_join_condition) %}
            {% else %}
                {% for key in unique_key_list %}
                    {% set legacy_key = column_mappings.get(key, key) %}
                    {% do debug_join_parts.append('g.' ~ key ~ ' = l.' ~ legacy_key) %}
                {% endfor %}
            {% endif %}
            
            {# Get example keys from first few mismatch rows #}
            {% set example_keys = [] %}
            {% for row in mismatch_results.rows[:10] %}
                {% do example_keys.append(row[1]|string) %}
            {% endfor %}
            {% set example_date = mismatch_results.rows[0][0] %}
            
            {{ log("-- 1. DIRECT LOOKUP (first 10 failing rows with mismatch flags):", info=true) }}
            {{ log("SELECT", info=true) }}
            {% for col in debug_columns %}
                {{ log("    " ~ col ~ ("," if not loop.last else ""), info=true) }}
            {% endfor %}
            {{ log("FROM " ~ new_table_fqn ~ " g", info=true) }}
            {{ log("JOIN " ~ legacy_table_fqn ~ " l ON " ~ debug_join_parts | join(' AND '), info=true) }}
            {% if _cf or _ew %}
            {{ log("WHERE 1=1" ~ model_filter_g, info=true) }}
            {{ log("  AND g." ~ unique_key_list[0] ~ " IN ('" ~ example_keys | join("', '") ~ "');", info=true) }}
            {% else %}
            {{ log("WHERE g." ~ unique_key_list[0] ~ " IN ('" ~ example_keys | join("', '") ~ "');", info=true) }}
            {% endif %}
            {{ log("", info=true) }}
            
            {{ log("-- 2. ALL MISMATCHES on " ~ example_date ~ " (with mismatch flags):", info=true) }}
            {{ log("SELECT", info=true) }}
            {% for col in debug_columns %}
                {{ log("    " ~ col ~ ("," if not loop.last else ""), info=true) }}
            {% endfor %}
            {{ log("FROM " ~ new_table_fqn ~ " g", info=true) }}
            {{ log("JOIN " ~ legacy_table_fqn ~ " l ON " ~ debug_join_parts | join(' AND '), info=true) }}
            {% set where_conditions = [] %}
            {% for col in compare_columns %}
                {% if col['type'] == 'numeric' %}
                    {% do where_conditions.append("g." ~ col['new'] ~ " IS DISTINCT FROM l." ~ col['legacy']) %}
                {% elif col['type'] == 'numeric_tolerant' %}
                    {% do where_conditions.append("(g." ~ col['new'] ~ " IS DISTINCT FROM l." ~ col['legacy'] ~ " AND ABS(COALESCE(g." ~ col['new'] ~ ", 0) - COALESCE(l." ~ col['legacy'] ~ ", 0)) / NULLIF(GREATEST(ABS(COALESCE(g." ~ col['new'] ~ ", 0)), ABS(COALESCE(l." ~ col['legacy'] ~ ", 0))), 0) > " ~ numeric_tolerance ~ ")") %}
                {% elif col['type'] == 'timestamp' %}
                    {% do where_conditions.append("g." ~ col['new'] ~ " IS DISTINCT FROM l." ~ col['legacy']) %}
                {% elif col['type'] == 'variant' %}
                    {% do where_conditions.append("HASH(g." ~ col['new'] ~ ") IS DISTINCT FROM HASH(l." ~ col['legacy'] ~ ")") %}
                {% else %}
                    {% do where_conditions.append("COALESCE(g." ~ col['new'] ~ "::varchar, '') != COALESCE(l." ~ col['legacy'] ~ "::varchar, '')") %}
                {% endif %}
            {% endfor %}
            {{ log("WHERE DATE(g.block_timestamp) = '" ~ example_date ~ "'", info=true) }}
            {{ log("  AND (" ~ where_conditions | join(' OR ') ~ ")", info=true) }}
            {{ log("LIMIT 10;", info=true) }}
            {{ log("", info=true) }}
        {% else %}
            {# Build list of verified column names #}
            {% set verified_cols = [] %}
            {% for col in compare_columns %}
                {% do verified_cols.append(col['new']) %}
            {% endfor %}
            {{ log("╔════════════════════════════════════════════════════════════════════════════════╗", info=true) }}
            {{ log("║  ✅ ALL ROW-LEVEL DATA MATCHES!                                                ║", info=true) }}
            {{ log("╚════════════════════════════════════════════════════════════════════════════════╝", info=true) }}
            {{ log("", info=true) }}
            {{ log("✅ VERIFIED: " ~ verified_cols | join(', ') ~ " columns across the same unique keys", info=true) }}
            {{ log("   (" ~ unique_key_list | join(', ') ~ ") in legacy and new tables have been verified and are correct.", info=true) }}
        {% endif %}
    {% else %}
        {{ log("⚠️  No columns in include_columns - skipping row-level comparison.", info=true) }}
    {% endif %}
    
    {{ log("", info=true) }}
{% endif %}

-- Main test query: Return failures (row-level mismatches OR aggregate mismatches)
WITH 
{% if use_lookback %}
new_range AS (
    SELECT 
        DATEADD(day, -{{ lookback_days }}, CURRENT_DATE()) AS min_date,
        CURRENT_DATE() AS max_date
),
{% else %}
new_range AS (
    SELECT MIN(DATE(block_timestamp)) AS min_date, MAX(DATE(block_timestamp)) AS max_date
    FROM {{ model }}
    WHERE 1=1 {{ model_filter }}
),
{% endif %}

{% if compare_columns | length > 0 %}
{# Row-level data mismatches #}
data_mismatches AS (
    SELECT
        {% for key in unique_key_list %}
        n.{{ key }},
        {% endfor %}
        DATE(n.block_timestamp) AS block_date,
        'DATA_MISMATCH' AS error_type,
        {# Count mismatched columns — IS DISTINCT FROM catches NULL vs value #}
        (
            {% for col in compare_columns %}
            {% if not loop.first %} + {% endif %}
            CASE WHEN {% if col['type'] == 'numeric' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'numeric_tolerant' %}(n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }} AND ABS(COALESCE(n.{{ col['new'] }}, 0) - COALESCE(l.{{ col['legacy'] }}, 0)) / NULLIF(GREATEST(ABS(COALESCE(n.{{ col['new'] }}, 0)), ABS(COALESCE(l.{{ col['legacy'] }}, 0))), 0) > {{ numeric_tolerance }}){% elif col['type'] == 'timestamp' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'variant' %}HASH(n.{{ col['new'] }}) IS DISTINCT FROM HASH(l.{{ col['legacy'] }}){% else %}COALESCE(n.{{ col['new'] }}::varchar, '') != COALESCE(l.{{ col['legacy'] }}::varchar, ''){% endif %} THEN 1 ELSE 0 END
            {% endfor %}
        ) AS mismatched_column_count,
        n.block_timestamp AS new_timestamp,
        l.block_timestamp AS legacy_timestamp
    FROM {{ model }} n
    INNER JOIN {{ legacy_source_ref }} l
        ON {{ join_condition }}
    WHERE DATE(n.block_timestamp) >= (SELECT min_date FROM new_range)
      AND DATE(n.block_timestamp) <= (SELECT max_date FROM new_range)
      {% if use_lookback %}
      AND n.block_date >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
      AND n.block_date <= CURRENT_DATE()
      {% endif %}
      {{ model_filter_n }}
      AND (
        {% for col in compare_columns %}
        {% if not loop.first %}OR {% endif %}
        {% if col['type'] == 'numeric' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'numeric_tolerant' %}(n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }} AND ABS(COALESCE(n.{{ col['new'] }}, 0) - COALESCE(l.{{ col['legacy'] }}, 0)) / NULLIF(GREATEST(ABS(COALESCE(n.{{ col['new'] }}, 0)), ABS(COALESCE(l.{{ col['legacy'] }}, 0))), 0) > {{ numeric_tolerance }}){% elif col['type'] == 'timestamp' %}n.{{ col['new'] }} IS DISTINCT FROM l.{{ col['legacy'] }}{% elif col['type'] == 'variant' %}HASH(n.{{ col['new'] }}) IS DISTINCT FROM HASH(l.{{ col['legacy'] }}){% else %}COALESCE(n.{{ col['new'] }}::varchar, '') != COALESCE(l.{{ col['legacy'] }}::varchar, ''){% endif %}
        {% endfor %}
      )
),
{% else %}
data_mismatches AS (
    SELECT 
        NULL::VARCHAR AS dummy_key,
        NULL::DATE AS block_date,
        NULL::VARCHAR AS error_type,
        NULL::NUMBER AS mismatched_column_count,
        NULL::TIMESTAMP AS new_timestamp,
        NULL::TIMESTAMP AS legacy_timestamp
    WHERE 1=0
),
{% endif %}

{% if valid_agg_columns | length > 0 %}
{# Aggregate mismatches on overlapping rows - STRICT comparison #}
daily_overlap_agg AS (
    SELECT
        DATE(n.block_timestamp) AS block_date
        {% for col in valid_agg_columns %}
        , SUM(n.{{ col['new'] }}) AS new_sum_{{ col['new'] }}
        , SUM(l.{{ col['legacy'] }}) AS legacy_sum_{{ col['new'] }}
        {% endfor %}
    FROM {{ model }} n
    INNER JOIN {{ legacy_source_ref }} l
        ON {{ join_condition }}
    WHERE DATE(n.block_timestamp) >= (SELECT min_date FROM new_range)
      AND DATE(n.block_timestamp) <= (SELECT max_date FROM new_range)
      {% if use_lookback %}
      AND n.block_date >= DATEADD(day, -{{ lookback_days }}, CURRENT_DATE())
      AND n.block_date <= CURRENT_DATE()
      {% endif %}
      {{ model_filter_n }}
    GROUP BY 1
),
aggregate_mismatches AS (
    SELECT 
        block_date,
        'AGGREGATE_MISMATCH' AS error_type,
        {% for col in valid_agg_columns %}
        {% if not loop.first %}, {% endif %}
        '{{ col['new'] }}' AS column_{{ loop.index }},
        new_sum_{{ col['new'] }} AS new_value_{{ loop.index }},
        legacy_sum_{{ col['new'] }} AS legacy_value_{{ loop.index }}
        {% endfor %}
    FROM daily_overlap_agg
    WHERE 
        {% for col in valid_agg_columns %}
        {% if not loop.first %} OR {% endif %}
        new_sum_{{ col['new'] }} != legacy_sum_{{ col['new'] }}
        {% endfor %}
),
{% else %}
aggregate_mismatches AS (
    SELECT 
        NULL::DATE AS block_date,
        NULL::VARCHAR AS error_type
    WHERE 1=0
),
{% endif %}

{# Combine both types of failures #}
all_failures AS (
    SELECT 
        {% for key in unique_key_list %}
        {{ key }}::VARCHAR AS unique_key_{{ loop.index }},
        {% endfor %}
        block_date,
        error_type,
        mismatched_column_count::VARCHAR AS details,
        new_timestamp,
        legacy_timestamp
    FROM data_mismatches
    
    UNION ALL
    
    SELECT 
        {% for key in unique_key_list %}
        'N/A' AS unique_key_{{ loop.index }},
        {% endfor %}
        block_date,
        error_type,
        {% if valid_agg_columns | length > 0 %}
        {% for col in valid_agg_columns %}{% if not loop.first %} || ', ' || {% endif %}'{{ col['new'] }}: ' || COALESCE(new_value_{{ loop.index }}::VARCHAR, 'null') || ' vs ' || COALESCE(legacy_value_{{ loop.index }}::VARCHAR, 'null'){% endfor %}
        {% else %}
        'N/A'
        {% endif %} AS details,
        NULL AS new_timestamp,
        NULL AS legacy_timestamp
    FROM aggregate_mismatches
)

SELECT * FROM all_failures
ORDER BY error_type, block_date
LIMIT 100

{% endtest %}
