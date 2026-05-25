{#
    Correction-detection bridge for the CoinGecko daily fact.

    Mirrors the `create_detected_events_bridge` idiom from the core/evm pipeline.
    Materializes (coingecko_token_id, price_date) pairs that the incremental
    DELETE+INSERT needs to reach beyond the lookback window — specifically rows
    whose bronze `price_feed_hash` (4 price columns) or bronze attribute
    `rollup_hash` (11 attribute columns) changed upstream (CoinGecko corrected a
    historical price or attribute snapshot) plus anything listed in
    `fully_backfill_coingecko_ids`. The bridge does NOT reference silver's
    canonical `price_observation_hash` — that hash includes forward-filled
    values and wouldn't byte-compare against bronze pre-rules inputs.

    Output convention: the bridge's `price_date` column is the daily rollup
    date key regardless of whether the drift was detected in the price feed or
    the attribute rollup — downstream predicates key on (token, date) uniformly.

    WHY THIS EXISTS:
      dbt's `incremental_predicates` is locked at parse time. In steady state the
      pred filter reduces to `price_date >= dateadd(day, -lookback_days, sysdate()::date)`.
      When an upstream correction lands outside that window, the DELETE cannot
      reach the stale row. This bridge lets detection feed the DELETE scope via
      a SQL subquery that Snowflake evaluates at query time.

    GATED: only runs when `enable_coingecko_correction_detection` is true — the
    unconditional path creates an EMPTY bridge so the subquery stays evaluable
    (classic "exists as no-op in steady state" pattern).

    Usage (in model pre-hook):
        {{ create_coingecko_correction_bridge('_cg_correction_bridge') }}

    Scale note: `fully_backfill_coingecko_ids` has no date predicate — listed
    tokens drive a full historical DELETE+re-INSERT per token. Small lists
    (< ~20 tokens) are fast; large lists (> 100 tokens) can make the downstream
    silver/gold DELETE scope O(tokens × days_history) — for bitcoin that's
    ~4k rows per token. Use `enable_coingecko_correction_detection` + the
    lookback window for routine corrections; reserve `fully_backfill_coingecko_ids`
    for targeted backfills of specific tokens with a known history window.
#}

{% macro create_coingecko_correction_bridge(table_name) %}
    {% set enable_detection = var('enable_coingecko_correction_detection', false) %}
    {% set manual_backfill = require_string_list(var('fully_backfill_coingecko_ids', []), 'fully_backfill_coingecko_ids') %}

    {% if enable_detection and execute %}
        {#
            Detect drift at the observation layer (pre-forward-fill): any token/date
            whose bronze price_feed_hash or attribute rollup_hash differs from what
            silver has stored. Using IS DISTINCT FROM so NULL↔non-NULL flips count
            as drift too (e.g., an attribute observation appearing for a date that
            previously had none).

            Note on forward-fill propagation: this catches drift at the observed
            source row. Silver's delete+insert re-runs the forward-fill on the
            dates flagged here; dates LATER than the flagged date that inherit
            forward-filled ATH/ATL from it may still carry stale values unless
            they're also in the lookback window. For out-of-lookback ATH/ATL
            corrections that must propagate forward, operators should use
            `fully_backfill_coingecko_ids` on the affected token.
        #}
        {% set detect_sql %}
            select distinct coingecko_token_id, price_date from (
                select
                    b.coingecko_token_id,
                    b.price_date
                from {{ ref('bronze_coingecko_daily_observations') }} b
                inner join {{ ref('silver_coingecko_daily_token_observations') }} s
                    on b.coingecko_token_id = s.coingecko_token_id
                    and b.price_date = s.price_date
                where b.price_feed_hash is distinct from s.price_feed_hash

                union all

                select
                    r.coingecko_token_id,
                    r.observation_date as price_date
                from {{ ref('bronze_coingecko_daily_attributes_rollup') }} r
                inner join {{ ref('silver_coingecko_daily_token_observations') }} s
                    on r.coingecko_token_id = s.coingecko_token_id
                    and r.observation_date = s.price_date
                where r.rollup_hash is distinct from s.rollup_hash
            )
        {% endset %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name ~ " AS " ~ detect_sql
        ) %}
    {% elif manual_backfill | length > 0 and execute %}
        {#
            SQL-injection guard: refuse any id containing a single quote. Listed
            values are interpolated directly into the IN-clause; a quoted value
            would break out of the string literal. Compile-time error is cleaner
            than silent escaping — caller must pass the literal CoinGecko token
            id (e.g., 'bitcoin', 'ethereum').
        #}
        {% for id_val in manual_backfill %}
            {% if "'" in id_val %}
                {{ exceptions.raise_compiler_error(
                    "fully_backfill_coingecko_ids value '" ~ id_val ~
                    "' contains a single quote — unsafe for SQL interpolation. "
                    "Use the literal CoinGecko token ID (e.g., 'bitcoin')."
                ) }}
            {% endif %}
        {% endfor %}
        {% set ids_quoted = manual_backfill | map('lower') | map('string') | list %}
        {% set ids_sql = "('" ~ (ids_quoted | join("','")) ~ "')" %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name ~ " AS "
            ~ "SELECT coingecko_token_id, price_date FROM "
            ~ ref('bronze_coingecko_daily_observations')
            ~ " WHERE coingecko_token_id IN " ~ ids_sql
        ) %}
    {% else %}
        {% if execute %}
            {% do run_query(
                "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
                ~ " (coingecko_token_id VARCHAR, price_date DATE)"
            ) %}
        {% endif %}
    {% endif %}
{% endmacro %}
