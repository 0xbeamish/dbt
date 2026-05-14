{#
    build_supply_date_spine

    Generates a one-row-per-day date axis for the supply cubes' cube-internal
    forward-fill join. Returns a SELECT expression yielding a single column
    `snapshot_date date`.

    Architectural pattern (per Chris tg 3645+3647): forward-fill is a calculation-
    time concern inside the cube SQL, NOT a view layer. Consumers build inline
    [valid_from, valid_to_exclusive) intervals from vw_evm_address_balances_enriched
    via LEAD() in a CTE, then INNER JOIN this date_spine against those intervals
    with the predicate `snapshot_date >= valid_from AND snapshot_date < valid_to_exclusive`.

    Used by: agg_daily_token_supply, agg_daily_token_supply_chain,
    parity_agg_daily_token_supply (all cubes mirror the same source-CTE shape).

    The window of dates emitted is determined by (in priority order):

    1. Explicit window: if backfill_start_date AND backfill_end_date are both set,
       emit one row per day in [backfill_start_date, backfill_end_date]. Used for
       targeted historical backfills without rebuilding all-time.

    2. All-time backfill: if fully_backfill_chains is non-empty, emit one row per
       day from 2017-01-01 to current_date. Pairs with the cube's pred filter
       widening so the DELETE+INSERT replaces all-time history for the named chains.

    3. Lookback window (default): emit one row per day from
       current_date - lookback_days to current_date. Used for the normal incremental
       cadence; pairs with the standard pred filter lookback.

    The 2017-01-01 floor matches Ethereum's earliest fact_evm_address_balances rows
    (Tether USDT deployed 2017-11-28; older test stablecoins are pre-genesis dust).

    Generator capacity: rowcount=5000 covers 13.6 years — safe through 2030 even
    with the 2017-01-01 floor.

    Usage (full cube-internal pattern):

        with enriched_intervals as (
            select
                ab.*,
                ab.block_date as valid_from,
                coalesce(
                    lead(ab.block_date) over (
                        partition by ab.artemis_chain_id, ab.address, ab.contract_address
                        order by ab.block_date
                    ),
                    date '9999-12-31'
                ) as valid_to_exclusive
            from {{ ref('vw_evm_address_balances_enriched') }} ab
            where ab.token_asset_class = 'stablecoin'  -- pre-filter to reduce LEAD surface
        ),

        date_spine as (
            {{ build_supply_date_spine(lookback_days, fully_backfill_chains,
                                       backfill_start_date, backfill_end_date) }}
        )

        select ds.snapshot_date, ei.*
        from date_spine ds
        inner join enriched_intervals ei
            on ds.snapshot_date >= ei.valid_from
            and ds.snapshot_date <  ei.valid_to_exclusive
        where ei.balance_native > 0;

    Use inside cube SQL only — not in views. View-layer forward-fill would not
    earn its materialization (Snowflake views are saved SQL, no compute benefit
    over inlining), and the cube-internal pattern keeps the date-axis concern
    scoped to where it's bounded.
#}

{% macro build_supply_date_spine(lookback_days, fully_backfill_chains=[], backfill_start_date=none, backfill_end_date=none) %}
    {#- Snowflake QUALIFY requires a window function in the SELECT, which we don't
        have here, so we wrap the generator in a subquery and filter via WHERE. -#}
    {%- if backfill_start_date is not none and backfill_end_date is not none -%}
        {#- Mode 1: explicit window -#}
        select snapshot_date
        from (
            select dateadd(day, seq4(), date '{{ backfill_start_date }}') as snapshot_date
            from table(generator(rowcount => 5000))
        )
        where snapshot_date <= date '{{ backfill_end_date }}'
          and snapshot_date <= current_date
    {%- elif fully_backfill_chains | length > 0 -%}
        {#- Mode 2: all-time backfill -#}
        select snapshot_date
        from (
            select dateadd(day, seq4(), date '2017-01-01') as snapshot_date
            from table(generator(rowcount => 5000))
        )
        where snapshot_date <= current_date
    {%- else -%}
        {#- Mode 3: lookback window (default) -#}
        select snapshot_date
        from (
            select dateadd(day, seq4() - {{ lookback_days }}, current_date) as snapshot_date
            from table(generator(rowcount => {{ lookback_days }} + 1))
        )
        where snapshot_date <= current_date
    {%- endif -%}
{% endmacro %}
