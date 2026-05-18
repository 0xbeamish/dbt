{#
    build_supply_date_spine

    Generates a per-chain date axis for the supply cubes' cube-internal forward-fill
    join. Returns a SELECT expression yielding (chain, snapshot_date) tuples — the
    cube's interval JOIN uses both columns so each chain's intervals are matched
    against that chain's spine.

    Architectural pattern (per Chris cube-internal forward-fill ratify + per-chain
    anchoring ratify + chains-dim supply_start_date ratify):

      1. Per-chain anchors live on `gold_chains_metadata.supply_start_date` —
         operator-controlled, declared once per chain in `chains_seed.csv`, propagated
         through the medallion SCD2 layers. NULL means "no stablecoin data yet"
         (chain not eligible for supply cube output).
      2. This macro emits (chain, snapshot_date) tuples by CROSS JOINing the chains
         dim with a date generator — per-chain anchored at `supply_start_date`,
         bounded above by `current_date`. No session-temp bridge; no derived
         registry table.
      3. Consumer cubes build inline [valid_from, valid_to_exclusive) intervals from
         `vw_evm_address_balances_enriched` via LEAD() in a CTE, then INNER JOIN this
         date_spine on (chain = chain) + (snapshot_date covers interval).

    Used by: agg_daily_evm_token_supply, agg_daily_evm_token_supply_chain,
    parity_agg_daily_evm_token_supply (all 3 cubes mirror the same source-CTE shape).

    The window of dates emitted is determined by (in priority order):

    1. Explicit window: if both backfill_start_date and backfill_end_date are set,
       emit (chain, snapshot_date) for chains with non-NULL supply_start_date in
       [backfill_start_date, backfill_end_date]. Used for targeted historical
       backfills without rebuilding all-time.

    2. Per-chain all-time anchor: if `flags.FULL_REFRESH` is True or
       fully_backfill_chains is non-empty, emit (chain, snapshot_date) from each
       chain's `supply_start_date` through `current_date`. Each chain rolls out
       independently as the operator sets its supply_start_date; no out-of-range
       rows are emitted for chains whose supply_start_date is NULL (not yet
       stablecoin-eligible).

    3. Lookback window (default, incremental cadence): emit (chain, snapshot_date)
       for the last `lookback_days` days across all chains with non-NULL
       supply_start_date.

    JINJA NONE-LEAK GUARD:
      Mode 3 applies `{%- set lookback_days = lookback_days or 7 -%}` defensively
      (Mode 4 short-circuits via flags.FULL_REFRESH; Mode 3 stays safe in any other
      future code path that lands a None caller).

    CHAINS DIM REQUIREMENT:
      All modes read `gold_chains_metadata` (filtered to is_current=TRUE) for the
      per-chain `supply_start_date` anchor. Consumer cubes inherit a `ref()`
      dependency on the chains dim transitively. The supply_start_date is operator-
      controlled via `chains_seed.csv`; population is enforced via a NOT NULL test
      on `gold_chains_metadata.supply_start_date` scoped to chains with observed
      stablecoin data.

    NEW-CHAIN ROLLOUT:
      Adding a new EVM chain that will host stablecoins requires populating the
      chain's `supply_start_date` in `chains_seed.csv` BEFORE the supply cubes can
      emit rows for it. Until populated, the chain stays NULL in the dim → drops
      from the spine via the NOT NULL filter → cube emits 0 rows for that chain.
      A NOT-NULL detective test catches the omission once stablecoin data appears
      upstream for the chain.

    Generator capacity: rowcount=5000 supports ~5000 days from any chain's
    supply_start_date. Verify horizon = min(supply_start_date) + 5000 days against
    gold_chains_metadata before relying on a specific year — the bound depends on
    the earliest anchor in the dim, which can shift as new chains are onboarded or
    existing anchors are re-set.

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
            on  ds.chain         = ei.chain
            and ds.snapshot_date >= ei.valid_from
            and ds.snapshot_date <  ei.valid_to_exclusive
        where ei.balance_native > 0;

    Use inside cube SQL only — not in views. View-layer forward-fill would not
    earn its materialization (Snowflake views are saved SQL, no compute benefit
    over inlining), and the cube-internal pattern keeps the date-axis concern
    scoped to where it's bounded.
#}

{% macro build_supply_date_spine(lookback_days, fully_backfill_chains=[], backfill_start_date=none, backfill_end_date=none) %}
    {#- All modes emit (chain, snapshot_date) tuples by joining against the
        gold_chains_metadata dim — the operator-controlled source of truth for
        per-chain supply_start_date. is_current=TRUE filters to the live SCD2
        slice. supply_start_date IS NOT NULL filters out chains that aren't yet
        stablecoin-eligible (no anchor declared).
        -#}
    {#- Snowflake QUALIFY requires a window function in the SELECT, which the
        date-spine SELECT does not have. Wrap the date-generator in a subquery and
        filter via the outer WHERE.

        seq4() emits a single monotonically-increasing value across the CROSS JOIN
        result, NOT per-chain 0..rowcount-1. Naively using `dateadd(day, seq4(),
        anchor)` makes each chain receive a sparse, ~rowcount/(N×rowcount)-density
        subset of seq4 values. For N chains × rowcount generator, each chain gets
        ~rowcount values scattered in [0, N×rowcount-1] — after `snapshot_date <=
        current_date` filter, each chain emits ~rowcount/N dates instead of the
        full daily span (N× under-emission for N chains). Switch to `row_number()
        over (partition by cd.chain order by seq4()) - 1` to anchor each chain at
        offset 0 and emit dense per-chain offsets 0..rowcount-1. Verified
        empirically: post-fix spine emits LEAST(current_date - supply_start_date
        + 1, rowcount) rows per chain. -#}
    {%- if backfill_start_date is not none and backfill_end_date is not none -%}
        {#- Mode 1: explicit window. Operator-provided dates apply to all chains
            with a non-NULL supply_start_date in the chains dim. -#}
        select chain, snapshot_date
        from (
            select
                cd.chain,
                dateadd(
                    day,
                    row_number() over (partition by cd.chain order by seq4()) - 1,
                    date '{{ backfill_start_date }}'
                ) as snapshot_date
            from {{ ref('gold_chains_metadata') }} cd
            cross join table(generator(rowcount => 5000))
            where cd.is_current = true
              and cd.supply_start_date is not null
        )
        where snapshot_date <= date '{{ backfill_end_date }}'
          and snapshot_date <= current_date
    {%- elif flags.FULL_REFRESH or (fully_backfill_chains | length > 0) -%}
        {#- Mode 2/4: per-chain all-time anchor. Each chain's spine is bounded
            below by supply_start_date and above by current_date — the per-chain
            rollout semantic, operator-declared. -#}
        select chain, snapshot_date
        from (
            select
                cd.chain,
                dateadd(
                    day,
                    row_number() over (partition by cd.chain order by seq4()) - 1,
                    cd.supply_start_date
                ) as snapshot_date
            from {{ ref('gold_chains_metadata') }} cd
            cross join table(generator(rowcount => 5000))
            where cd.is_current = true
              and cd.supply_start_date is not null
        )
        where snapshot_date <= current_date
    {%- else -%}
        {#- Mode 3: lookback window (default, incremental cadence). Cross-joined
            with the chains dim to multiplex the same lookback window across chains
            with a non-NULL supply_start_date. -#}
        {%- set lookback_days = lookback_days or 7 -%}
        select chain, snapshot_date
        from (
            select
                cd.chain,
                dateadd(
                    day,
                    (row_number() over (partition by cd.chain order by seq4()) - 1) - {{ lookback_days }},
                    current_date
                ) as snapshot_date
            from {{ ref('gold_chains_metadata') }} cd
            cross join table(generator(rowcount => {{ lookback_days }} + 1))
            where cd.is_current = true
              and cd.supply_start_date is not null
        )
        where snapshot_date <= current_date
    {%- endif -%}
{% endmacro %}
