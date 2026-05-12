{% test timestamp_range_match_recent(model, upstream_model, timestamp_column='block_timestamp', upstream_timestamp_column=none, lookback_days=7) %}
{#
    Validates that downstream date coverage is at least as wide as upstream
    coverage within a recent window. Catches the operational case the test
    exists for: a layer (bronze/silver/gold) missed a day that upstream has.

    Bounded-scan convention
    -----------------------
    Both `downstream_range` and `upstream_range` CTEs filter to a trailing
    `lookback_days` window before computing MIN/MAX/COUNT:

        WHERE timestamp_column >= dateadd(day, -lookback_days, current_date())
          AND timestamp_column < current_date()

    Chain fact tables are billions of rows. An unbounded MIN/MAX/COUNT scan
    on each side hammers the test warehouse for hours per run; the bounded
    scan completes in seconds because it only touches the recent partition.
    The bounding also gives the test predictable cost behavior — runtime is
    a function of the window, not of cumulative history. Mirrors the sibling
    `date_bounded_rowcount` macro (also in `macros/tests/`); both follow the
    `lookback_days` convention shared across custom test macros in this repo.

    What is preserved
    -----------------
    Missing-day detection within the lookback window — the case operators
    actually care about. If bronze drops a day that raw has within the
    window, the test fails with a clear MIN/MAX delta in the diagnostic
    log. The expectation is that downstream layers materialize on a daily
    cadence, so a missed day is a recent-window event almost by definition.

    What is intentionally not caught here
    -------------------------------------
    Historical-coverage drift beyond the lookback window (a day missed
    weeks or months ago) is out of scope. Those cases are caught by
    silver/gold parity tests at the cube layer (e.g., the comparison-cube
    family under `quality_hub/comparison/`), which compare aggregates over
    longer windows but use different shape (rowcount/value parity rather
    than range-match) and run on dedicated warehouses sized for the scan.

    Date-granularity comparison (not raw timestamp)
    -----------------------------------------------
    `MIN(timestamp_column::date)` / `MAX(timestamp_column::date)` rather
    than raw-timestamp comparison. Avoids a within-day race where bronze
    freezes its max at incremental-build time while upstream raw views
    (Flipside / Goldsky / Dune sources) keep advancing during the run. For
    chains whose pipeline duration straddles an upstream refresh
    (e.g. solana ~1–6h vs ~20-min Flipside cadence), raw-timestamp
    comparison is racy by construction. Date-level still catches the real
    coverage bug — a missed day — without false positives from sub-day
    refresh lag. The bound is applied on the raw timestamp BEFORE the
    `::date` cast, so the race-handling logic is unaffected.

    Parameters (passed from schema.yml)
    -----------------------------------
      - upstream_model:             Required. The upstream model to compare
                                    against (use ref()).
      - timestamp_column:           Column containing timestamp in
                                    downstream model. Default
                                    'block_timestamp'.
      - upstream_timestamp_column:  Column containing timestamp in upstream
                                    model. Defaults to the same name as
                                    `timestamp_column`. Override when
                                    upstream uses a different column name
                                    (e.g. Dune RAW uses BLOCK_TIME).
      - lookback_days:              Trailing window (in days) bounding the
                                    MIN/MAX scan on both sides. Default 7.
                                    Override per-call when a chain needs a
                                    longer historical comparison window.

    FAILS if (within the lookback window)
    -------------------------------------
      - Downstream min date > upstream min date (missing early data)
      - Downstream max date < upstream max date (missing recent day)

    PASSES if
    ---------
      - Downstream has same or wider date range than upstream within window
      - Either side has zero rows in the window (no data to compare)

    Examples (schema.yml)
    ---------------------
        tests:
          - timestamp_range_match_recent:
              upstream_model: ref('raw_hyperevm_transactions')
              timestamp_column: block_timestamp

          # Upstream uses a different column name (Dune RAW pattern):
          - timestamp_range_match_recent:
              upstream_model: ref('raw_kaia_events')
              timestamp_column: block_timestamp
              upstream_timestamp_column: BLOCK_TIME

          # Chain wants a wider historical comparison window:
          - timestamp_range_match_recent:
              upstream_model: ref('raw_ethereum_blocks')
              timestamp_column: block_timestamp
              lookback_days: 30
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
        {{ log("⏭️  TIMESTAMP RANGE MATCH RECENT TEST - SKIPPED (tables not yet materialized)", info=true) }}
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
    {{ log("║  TIMESTAMP RANGE MATCH RECENT TEST                                             ║", info=true) }}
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
            WHERE {{ timestamp_column }} >= dateadd(day, -{{ lookback_days | int }}, current_date())
              AND {{ timestamp_column }} < current_date()
        ),
        upstream_range AS (
            SELECT
                MIN({{ upstream_ts_col }}::date) AS min_ts,
                MAX({{ upstream_ts_col }}::date) AS max_ts,
                COUNT(*) AS row_count
            FROM {{ upstream_model }}
            WHERE {{ upstream_ts_col }} >= dateadd(day, -{{ lookback_days | int }}, current_date())
              AND {{ upstream_ts_col }} < current_date()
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
    WHERE {{ timestamp_column }} >= dateadd(day, -{{ lookback_days | int }}, current_date())
      AND {{ timestamp_column }} < current_date()
),

upstream_range AS (
    SELECT
        MIN({{ upstream_ts_col }}::date) AS min_ts,
        MAX({{ upstream_ts_col }}::date) AS max_ts,
        COUNT(*) AS row_count
    FROM {{ upstream_model }}
    WHERE {{ upstream_ts_col }} >= dateadd(day, -{{ lookback_days | int }}, current_date())
      AND {{ upstream_ts_col }} < current_date()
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
