{% test timestamp_range_match(model, upstream_model, timestamp_column='block_timestamp', upstream_timestamp_column=none) %}
{#
    Test that validates date boundaries are consistent between layers.
    Ensures downstream doesn't have a narrower date range than upstream.

    Comparison is at *date* granularity (timestamp_column::date), not raw timestamp.
    This avoids a within-day race where bronze freezes its max at incremental
    build time while upstream raw views (Flipside source) keep advancing during
    the run. For chains whose pipeline duration straddles an upstream refresh
    (e.g. solana, ~1-6h vs ~20-min Flipside cadence), the timestamp-precision
    version of this test is racy by construction. Date-level comparison still
    catches the real coverage bug — a missed day — without false positives
    from sub-day refresh lag.

    Parameters (passed from schema.yml):
      - upstream_model: Required. The upstream model to compare against (use ref()).
      - timestamp_column: Column containing timestamp in downstream model (default: 'block_timestamp').
      - upstream_timestamp_column: Column containing timestamp in upstream model (default: same as timestamp_column).
                                   Use this when upstream has a different column name (e.g., Dune RAW uses BLOCK_TIME).

    FAILS if:
      - Downstream min date > upstream min date (missing early data)
      - Downstream max date < upstream max date (missing recent day)

    PASSES if:
      - Downstream has same or wider date range than upstream
      - Either table is empty (no data to compare)

    Example usage in schema.yml:
      tests:
        - timestamp_range_match:
            upstream_model: ref('raw_hyperevm_transactions')
            timestamp_column: block_timestamp

      # When upstream uses different column name (e.g., Dune RAW layer):
        - timestamp_range_match:
            upstream_model: ref('raw_kaia_events')
            timestamp_column: block_timestamp
            upstream_timestamp_column: BLOCK_TIME
#}

{# Default upstream_timestamp_column to timestamp_column if not provided #}
{% set upstream_ts_col = upstream_timestamp_column if upstream_timestamp_column else timestamp_column %}

{# Check if both relations exist before querying - handles new chains pre-first-build #}
{% set downstream_relation = adapter.get_relation(
    database=model.database,
    schema=model.schema,
    identifier=model.identifier
) %}
{% set upstream_relation = adapter.get_relation(
    database=upstream_model.database,
    schema=upstream_model.schema,
    identifier=upstream_model.identifier
) %}

{% if not downstream_relation or not upstream_relation %}
    {# One or both tables don't exist yet - skip gracefully #}
    {% if needs_warehouse_data() %}
        {{ log("", info=true) }}
        {{ log("⏭️  TIMESTAMP RANGE MATCH TEST - SKIPPED (tables not yet materialized)", info=true) }}
        {{ log("   Downstream: " ~ model.identifier ~ " — " ~ ("exists" if downstream_relation else "NOT FOUND"), info=true) }}
        {{ log("   Upstream:   " ~ upstream_model.identifier ~ " — " ~ ("exists" if upstream_relation else "NOT FOUND"), info=true) }}
        {{ log("", info=true) }}
    {% endif %}

    -- Tables don't exist yet (new chain pre-first-build) - return empty result (test passes)
    SELECT NULL AS check_result WHERE 1=0

{% else %}

{% if needs_warehouse_data() %}
    {{ log("", info=true) }}
    {{ log("╔════════════════════════════════════════════════════════════════════════════════╗", info=true) }}
    {{ log("║  TIMESTAMP RANGE MATCH TEST                                                    ║", info=true) }}
    {{ log("║  Downstream: " ~ model.identifier.ljust(60) ~ "  ║", info=true) }}
    {{ log("║  Upstream:   " ~ upstream_model.identifier.ljust(60) ~ "  ║", info=true) }}
    {{ log("╚════════════════════════════════════════════════════════════════════════════════╝", info=true) }}
    {{ log("", info=true) }}

    {# Run diagnostic query to log results - self-contained query.
       Compare on date granularity to avoid intra-day race when upstream is a
       streaming/frequently-refreshed view (Flipside, Goldsky, etc). #}
    {% set diag_query %}
        WITH downstream_range AS (
            SELECT
                MIN({{ timestamp_column }}::date) AS min_ts,
                MAX({{ timestamp_column }}::date) AS max_ts,
                COUNT(*) AS row_count
            FROM {{ model }}
        ),
        upstream_range AS (
            SELECT
                MIN({{ upstream_ts_col }}::date) AS min_ts,
                MAX({{ upstream_ts_col }}::date) AS max_ts,
                COUNT(*) AS row_count
            FROM {{ upstream_model }}
        )
        SELECT
            d.min_ts AS downstream_min,
            d.max_ts AS downstream_max,
            d.row_count AS downstream_rows,
            u.min_ts AS upstream_min,
            u.max_ts AS upstream_max,
            u.row_count AS upstream_rows,
            CASE
                WHEN d.row_count = 0 OR u.row_count = 0 THEN 'SKIP'
                WHEN d.min_ts > u.min_ts THEN 'FAIL_MIN'
                WHEN d.max_ts < u.max_ts THEN 'FAIL_MAX'
                ELSE 'PASS'
            END AS check_result,
            CASE
                WHEN d.row_count = 0 OR u.row_count = 0 THEN 'One or both tables empty - skipping check'
                WHEN d.min_ts > u.min_ts THEN 'Downstream min (' || d.min_ts::VARCHAR || ') > Upstream min (' || u.min_ts::VARCHAR || ')'
                WHEN d.max_ts < u.max_ts THEN 'Downstream max (' || d.max_ts::VARCHAR || ') < Upstream max (' || u.max_ts::VARCHAR || ')'
                ELSE 'Ranges match: ' || d.min_ts::VARCHAR || ' to ' || d.max_ts::VARCHAR
            END AS details
        FROM downstream_range d
        CROSS JOIN upstream_range u
    {% endset %}

    {% set results = run_query(diag_query) %}

    {% if results and results.rows | length > 0 %}
        {% set row = results.rows[0] %}
        {{ log("📊 DATE RANGE COMPARISON:", info=true) }}
        {{ log("┌──────────────┬────────────────────────────────┬────────────────────────────────┐", info=true) }}
        {{ log("│    SOURCE    │           MIN BLOCK_DATE       │           MAX BLOCK_DATE       │", info=true) }}
        {{ log("├──────────────┼────────────────────────────────┼────────────────────────────────┤", info=true) }}
        {{ log("│ Upstream     │ " ~ (row[3]|string).ljust(30) ~ " │ " ~ (row[4]|string).ljust(30) ~ " │", info=true) }}
        {{ log("│ Downstream   │ " ~ (row[0]|string).ljust(30) ~ " │ " ~ (row[1]|string).ljust(30) ~ " │", info=true) }}
        {{ log("└──────────────┴────────────────────────────────┴────────────────────────────────┘", info=true) }}
        {{ log("", info=true) }}
        {{ log("Row counts: Upstream=" ~ row[5] ~ ", Downstream=" ~ row[2], info=true) }}
        {{ log("Result: " ~ row[6], info=true) }}
        {{ log("Details: " ~ row[7], info=true) }}
        {{ log("", info=true) }}
    {% endif %}
{% endif %}

-- Main test query: Return failing rows (if any).
-- Compares on date granularity (timestamp_column::date) to avoid the within-day
-- race between bronze's incremental snapshot and an upstream view that keeps
-- advancing during the run.
WITH downstream_range AS (
    SELECT
        MIN({{ timestamp_column }}::date) AS min_ts,
        MAX({{ timestamp_column }}::date) AS max_ts,
        COUNT(*) AS row_count
    FROM {{ model }}
),

upstream_range AS (
    SELECT
        MIN({{ upstream_ts_col }}::date) AS min_ts,
        MAX({{ upstream_ts_col }}::date) AS max_ts,
        COUNT(*) AS row_count
    FROM {{ upstream_model }}
),

range_comparison AS (
    SELECT
        d.min_ts AS downstream_min,
        d.max_ts AS downstream_max,
        d.row_count AS downstream_rows,
        u.min_ts AS upstream_min,
        u.max_ts AS upstream_max,
        u.row_count AS upstream_rows,
        CASE
            WHEN d.row_count = 0 OR u.row_count = 0 THEN 'SKIP'
            WHEN d.min_ts > u.min_ts THEN 'FAIL_MIN'
            WHEN d.max_ts < u.max_ts THEN 'FAIL_MAX'
            ELSE 'PASS'
        END AS check_result,
        CASE
            WHEN d.row_count = 0 OR u.row_count = 0 THEN 'One or both tables empty - skipping check'
            WHEN d.min_ts > u.min_ts THEN 'Downstream min (' || d.min_ts::VARCHAR || ') > Upstream min (' || u.min_ts::VARCHAR || ')'
            WHEN d.max_ts < u.max_ts THEN 'Downstream max (' || d.max_ts::VARCHAR || ') < Upstream max (' || u.max_ts::VARCHAR || ')'
            ELSE 'Ranges match: ' || d.min_ts::VARCHAR || ' to ' || d.max_ts::VARCHAR
        END AS details
    FROM downstream_range d
    CROSS JOIN upstream_range u
)

SELECT
    check_result,
    details,
    downstream_min,
    downstream_max,
    upstream_min,
    upstream_max
FROM range_comparison
WHERE check_result LIKE 'FAIL%'

{% endif %}

{% endtest %}
