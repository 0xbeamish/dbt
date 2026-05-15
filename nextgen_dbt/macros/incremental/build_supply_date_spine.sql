{#
    build_supply_date_spine

    Generates a per-chain date axis for the supply cubes' cube-internal forward-fill
    join. Returns a SELECT expression yielding (chain, snapshot_date) tuples — the
    cube's interval JOIN uses both columns so each chain's intervals are matched
    against that chain's spine.

    Architectural pattern (per Chris tg 3645+3647 — cube-internal forward-fill —
    and Chris D2 lock tg 3805+3806 — per-chain anchoring):

      1. The cube's pre-hook materializes `_supply_chain_ranges` (chain, min_dt,
         max_dt) per chain via `create_supply_chain_ranges_bridge_prehook`.
      2. This macro emits (chain, snapshot_date) tuples by CROSS JOINing the
         bridge with a date generator — per-chain anchored, no hardcoded floor.
      3. Consumer cubes build inline [valid_from, valid_to_exclusive) intervals
         from vw_evm_address_balances_enriched via LEAD() in a CTE, then INNER
         JOIN this date_spine on (chain = chain) + (snapshot_date covers interval).

    Used by: agg_daily_evm_token_supply, agg_daily_evm_token_supply_chain,
    parity_agg_daily_evm_token_supply (all 3 cubes mirror the same source-CTE shape).

    The window of dates emitted is determined by (in priority order):

    1. Explicit window: if both backfill_start_date and backfill_end_date are set,
       emit (chain, snapshot_date) for chains in the bridge in
       [backfill_start_date, backfill_end_date]. Used for targeted historical
       backfills without rebuilding all-time.

    2. Per-chain all-time anchor: if `flags.FULL_REFRESH` is True or
       fully_backfill_chains is non-empty, emit (chain, snapshot_date) from each
       chain's bridge `min_dt` through its `max_dt`. Replaces the previous
       hardcoded 2017-01-01 global floor (Chris D2 lock tg 3805+3806). Each chain
       rolls out independently as its data lands; no out-of-range rows are emitted
       for chains that haven't started yet.

    3. Lookback window (default, incremental cadence): emit (chain, snapshot_date)
       for the last `lookback_days` days across all chains in the bridge.

    JINJA NONE-LEAK GUARD (Phase 1 ops failure 2026-05-14):
      Mode 3 applies `{%- set lookback_days = lookback_days or 7 -%}` defensively.
      Pre-fix, `get_lookback_days(default_days=7)` returned None on `--full-refresh`,
      which leaked into the SQL via `{{ lookback_days }}` literal → "None" identifier
      → Snowflake "invalid identifier 'NONE'" compile error. The Mode 4
      (flags.FULL_REFRESH) path now short-circuits to per-chain anchor (Mode 2/4
      pattern), but the guard keeps Mode 3 safe in any other future code path that
      lands a None caller.

    BRIDGE REQUIREMENT:
      Caller MUST register `create_supply_chain_ranges_bridge_prehook()` as a pre-
      hook on the consuming model. The bridge is referenced unconditionally across
      all 3 modes (Mode 1 + Mode 2/4 + Mode 3) — even Mode 3 (incremental lookback)
      cross-joins with the bridge to multiplex the spine per chain. The bridge
      CREATE OR REPLACE is metadata-cheap and runs on every cube invocation.

    Generator capacity: rowcount=5000 covers 13.6 years per chain. Safe through
    2030 for any chain anchored as far back as Tether USDT genesis (2017-11-28).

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

{% macro build_supply_date_spine(lookback_days, fully_backfill_chains=[], backfill_start_date=none, backfill_end_date=none, bridge_table_name='_supply_chain_ranges') %}
    {#- All modes emit (chain, snapshot_date) tuples by joining against the
        `_supply_chain_ranges` bridge — per Chris D2 lock tg 3805+3806. The bridge
        provides the chain list (and, in Mode 2/4, the per-chain min/max anchors).
        Caller must register `create_supply_chain_ranges_bridge_prehook()` as a
        pre-hook on the consuming model. -#}
    {#- Snowflake QUALIFY requires a window function in the SELECT, which the
        date-spine SELECT does not have. Wrap the date-generator in a subquery and
        filter via the outer WHERE. -#}
    {%- if backfill_start_date is not none and backfill_end_date is not none -%}
        {#- Mode 1: explicit window. Operator-provided dates apply to all chains
            in the bridge surface. -#}
        select chain, snapshot_date
        from (
            select
                cr.chain,
                dateadd(day, seq4(), date '{{ backfill_start_date }}') as snapshot_date
            from {{ bridge_table_name }} cr
            cross join table(generator(rowcount => 5000))
        )
        where snapshot_date <= date '{{ backfill_end_date }}'
          and snapshot_date <= current_date
    {%- elif flags.FULL_REFRESH or (fully_backfill_chains | length > 0) -%}
        {#- Mode 2/4: per-chain all-time anchor. Each chain's spine is bounded
            by its bridge (min_dt, max_dt) — the per-chain rollout semantic. -#}
        select chain, snapshot_date
        from (
            select
                cr.chain,
                cr.max_dt,
                dateadd(day, seq4(), cr.min_dt) as snapshot_date
            from {{ bridge_table_name }} cr
            cross join table(generator(rowcount => 5000))
        )
        where snapshot_date <= max_dt
          and snapshot_date <= current_date
    {%- else -%}
        {#- Mode 3: lookback window (default, incremental cadence). Cross-joined
            with the bridge to multiplex the same lookback window across chains. -#}
        {%- set lookback_days = lookback_days or 7 -%}
        select chain, snapshot_date
        from (
            select
                cr.chain,
                dateadd(day, seq4() - {{ lookback_days }}, current_date) as snapshot_date
            from {{ bridge_table_name }} cr
            cross join table(generator(rowcount => {{ lookback_days }} + 1))
        )
        where snapshot_date <= current_date
    {%- endif -%}
{% endmacro %}
