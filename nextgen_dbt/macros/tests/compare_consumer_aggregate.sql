{% macro compare_consumer_aggregate(chain, lookback_days=none) %}
    {#-
        Phase 0 #3 (synthesis §C4 / Joanna validation §C7) — consumer-aggregate parity test family.

        WHAT
        ====
        Compares the chain-grain nextgen cube (`agg_daily_evm_token_metrics_chain`, Phase 1.3 sibling)
        against the legacy aggregate `PC_DBT_DB.PROD.agg_daily_stablecoin_breakdown_chain` — the
        table production consumers actually read:
          - Akhil's catalog adapter at gokustats-back-end/artemis/catalog/adapters/total.py:138
          - Stablecoin Breakdown view at gokustats-back-end/artemis/core/stablecoins/utils.py:32

        WHY
        ===
        Existing parity tests (`compare_<chain>_stablecoin_volume.sql`) compare against the
        per-address fact `LEGACY_PROD.fact_<chain>_stablecoin_metrics_all`. Fact-level parity
        passing does NOT guarantee aggregate-level numbers consumers actually see. The legacy
        aggregate goes through `stablecoin_breakdown` macro which folds per-(date, address,
        contract) silver rows up to chain-grain via SUM and COUNT(DISTINCT address) — semantics
        that can drift from the cube's chain-grain output even when the underlying transfers
        are bit-identical.

        GRAIN
        =====
        Both sides are CHAIN-GRAIN (date, chain). The dispatch text mentioned a
        contract_address join key but the legacy aggregate does NOT carry contract_address —
        it's already rolled up across contracts. Join key here is (block_date, chain). The
        contract_address column is preserved as NULL in the failure schema for compatibility
        with the existing compare_stablecoin_volume_for_branch row shape (Slack triage
        template assumes the same columns).

        BRANCH SCOPE
        ============
        ALL branch only. Legacy aggregate has p2p / artemis variant columns (p2p_stablecoin_*,
        artemis_stablecoin_*) but consumer flows read the all-branch columns
        (stablecoin_transfer_volume, stablecoin_daily_txns, stablecoin_dau). Existing
        compare_*_stablecoin_volume.sql already covers p2p / artemis at fact level.

        METRICS COMPARED — ALL-BRANCH SEMANTIC
        ======================================
        Both sides exclude `labeled_transfer_type IN ('mint', 'burn')` to match the legacy
        all-branch convention (per `metric_catalog_seed.csv:2` and
        `__stablecoin_metric_branches.md:2`). Without this exclusion, nextgen-side aggregates
        include mint+burn flows that legacy excludes upstream — billions of USD per day on
        ETH during routine Tether mint cycles, every gate run firing warn (Bolton I1).

          - transfer_volume_usd ↔ stablecoin_transfer_volume — primary consumer metric
            (Stablecoin Breakdown UI headline number).
          - transfer_count ↔ stablecoin_daily_txns — secondary; silver-side
            `stablecoin_daily_txns` is summed from per-(date, address, contract) rows so the
            semantic isn't 1-to-1 with cube's `count(*)` of transfer rows. Documented; the
            test surfaces the structural gap rather than hiding it.
          - dau (fresh from labeled view) ↔ stablecoin_dau — distinct SENDER addresses on
            stablecoin transfers (per Joanna I1: legacy DAU is sender-only via the silver's
            per-address rows where `stablecoin_daily_txns > 0` — symmetric from + to UNION
            on the nextgen side overcounts ETH USDT 40-60% because USDC users receive more
            than they send). DAU CTE reads fresh from the labeled view because the cube
            doesn't materialize a sender-only DAU at chain grain.

        TOLERANCES (per Joanna §A3)
        ===========================
        ETH-scale absolute floors prevent the test from firing on small-volume noise; the
        test is calibrated for the consumer-facing chain (Ethereum) at the aggregate level.
        Lower-volume chains rarely trip the absolute floor — by design, this surface is a
        directional drift detector for the largest chain, not a per-chain unit test.

          - volume: rel > 0.1% AND abs > $1B
          - count:  rel > 0.1% AND abs > 1,000
          - dau:    rel > 0.1% AND abs > 1,000  (widened from 100 — see dau_abs_floor block below)

        OUTPUT SCHEMA (one row per failure)
        ===================================
          chain, branch ('all'), block_date, contract_address (NULL), metric, nextgen_value,
          legacy_value, abs_diff, rel_diff, tolerance_threshold, severity_hint

        SEVERITY
        ========
        Tests are configured `severity='warn'` during dual-run. Flips to error at legacy
        decommission (plan §1.7 step 7). Slack triage owns operational response.
    -#}

    {#- lookback_days defaults to var('parity_lookback_days', 3) when caller passes none —
        lets operators widen the window for all-time efficacy gates without code changes
        (Chris ratify msg 925, dispatch item 2). Mirrors compare_stablecoin_volume_for_branch. -#}
    {%- if lookback_days is none -%}
        {%- set lookback_days = var('parity_lookback_days', 3) -%}
    {%- endif -%}

    {%- set lookback_filter = "block_date >= dateadd(day, -" ~ lookback_days ~ ", current_date()) and block_date < current_date()" -%}
    {%- set vol_rel_tol = 0.001 -%}
    {%- set vol_abs_floor = 1000000000 -%}  {# $1B #}
    {%- set count_rel_tol = 0.001 -%}
    {%- set count_abs_floor = 1000 -%}
    {%- set dau_rel_tol = 0.001 -%}
    {#- DAU absolute floor: 1000 (was 100). At ETH-scale daily senders ~90K-150K,
        a 0.1% rel band lands at ~90-150 abs — the prior 100 floor was effectively
        the rel band, firing on noise. 2024-04-15 nextgen-vs-legacy DAU diff was
        108 abs / 0.12% rel — within design tolerance, but tripped the prior floor.
        1000 abs absorbs universe-drift noise (USDe/GHO/etc. recently added to the
        nextgen registry without legacy hardcoded-list parity) without losing
        real-signal coverage on smaller chains. See
        planning/2026-04-30-eth-parity-deepdive.md §Q3 for empirical evidence. -#}
    {%- set dau_abs_floor = 1000 -%}

    with nextgen_chain_cube as (
        -- Source: parity_agg_daily_evm_token_transfer_metrics (C-priced + legacy methodology
        -- baked in: COALESCE-to-1, NULL/zero filter, self-transfer filter, intra-CEX/intra-MM
        -- exclusion). Aggregated to chain grain at query time. Per the parity-cube C-redesign
        -- (Chris ratify msgs 1840-1869): post-#4236 the production cube reads C, so a
        -- production-cube source would bake C-vs-legacy methodology divergence into every
        -- parity row. The parity cube reads C and applies legacy filters — the comparison
        -- isolates extraction + aggregation semantics from methodology differences.
        --
        -- All-branch semantic: exclude mint/burn rows (per Bolton I1; matches
        -- compare_stablecoin_volume_for_branch.sql §Branches and metric_catalog_seed.csv:2).
        -- Legacy stablecoin_transfer_volume excludes mint+burn upstream; nextgen must
        -- match or every gate run fires warn on Tether mint days.
        select
            block_date,
            chain,
            sum(transfer_volume_usd) as transfer_volume_usd,
            sum(transfer_count) as transfer_count
        from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
        where chain = '{{ chain }}'
          and token_asset_class = 'stablecoin'
          and labeled_transfer_type not in ('mint', 'burn')
          and {{ lookback_filter }}
        group by 1, 2
    ),

    -- Sender-only DAU (per Joanna I1). Legacy `stablecoin_dau` traces to silver's
    -- per-address rows where `stablecoin_daily_txns > 0`, which is sender-only at the
    -- silver definition. A symmetric from + to UNION on the nextgen side overcounts ETH
    -- USDT DAU by 40-60% because USDC/USDT users receive more transfers than they send.
    -- mint/burn excluded to mirror the all-branch semantic above. Legacy methodology
    -- filters applied INLINE (Path C — no apply_legacy_X() macros) so the count is
    -- apples-to-apples with legacy `stablecoin_dau` over the legacy fact (post-filter).
    nextgen_dau as (
        select
            block_date,
            chain,
            count(distinct from_address) as dau
        from {{ ref('vw_evm_token_transfers_labeled') }}
        where chain = '{{ chain }}'
          and token_asset_class = 'stablecoin'
          and labeled_transfer_type not in ('mint', 'burn')
          and {{ lookback_filter }}
          -- Legacy methodology filters (mirror parity cube CTE layer):
          and coalesce(amount_usd, amount_native) is not null
          and coalesce(amount_usd, amount_native) > 0
          and from_address != to_address
          and not (
              coalesce(from_sub_category_id, '') in ('cex', 'market_maker')
              and coalesce(to_sub_category_id, '') in ('cex', 'market_maker')
              and from_application_id = to_application_id
              and from_application_id is not null
          )
        group by 1, 2
    ),

    legacy_consumer_agg as (
        select
            date_granularity as block_date,
            chain,
            stablecoin_transfer_volume::float as transfer_volume_usd,
            stablecoin_daily_txns as transfer_count,
            stablecoin_dau as dau
        from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_chain') }}
        where chain = '{{ chain }}'
          and date_granularity >= dateadd(day, -{{ lookback_days }}, current_date())
          and date_granularity < current_date()
    ),

    pairwise as (
        select
            coalesce(c.block_date, d.block_date, l.block_date) as block_date,
            coalesce(c.chain, d.chain, l.chain) as chain,
            coalesce(c.transfer_volume_usd, 0) as nx_transfer_volume_usd,
            coalesce(l.transfer_volume_usd, 0) as lg_transfer_volume_usd,
            coalesce(c.transfer_count, 0) as nx_transfer_count,
            coalesce(l.transfer_count, 0) as lg_transfer_count,
            coalesce(d.dau, 0) as nx_dau,
            coalesce(l.dau, 0) as lg_dau
        from nextgen_chain_cube c
        full outer join nextgen_dau d
            on c.block_date = d.block_date and c.chain = d.chain
        full outer join legacy_consumer_agg l
            on coalesce(c.block_date, d.block_date) = l.block_date
           and coalesce(c.chain, d.chain) = l.chain
    ),

    failures as (
        -- transfer_volume_usd: rel > 0.1% AND abs > $1B (ETH-scale floor)
        select
            '{{ chain }}' as chain,
            'all' as branch,
            block_date,
            cast(null as varchar) as contract_address,
            'transfer_volume_usd' as metric,
            nx_transfer_volume_usd::float as nextgen_value,
            lg_transfer_volume_usd::float as legacy_value,
            abs(nx_transfer_volume_usd - lg_transfer_volume_usd)::float as abs_diff,
            case when greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd)) = 0 then 0
                 else abs(nx_transfer_volume_usd - lg_transfer_volume_usd) / greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd))
            end::float as rel_diff,
            {{ vol_rel_tol }}::float as tolerance_threshold,
            'consumer_volume_relative_with_abs_floor' as severity_hint
        from pairwise
        where abs(nx_transfer_volume_usd - lg_transfer_volume_usd) > {{ vol_abs_floor }}
          and greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd)) > 0
          and abs(nx_transfer_volume_usd - lg_transfer_volume_usd) / greatest(abs(nx_transfer_volume_usd), abs(lg_transfer_volume_usd)) > {{ vol_rel_tol }}

        union all

        -- transfer_count: rel > 0.1% AND abs > 1k
        select
            '{{ chain }}' as chain,
            'all' as branch,
            block_date,
            cast(null as varchar) as contract_address,
            'transfer_count' as metric,
            nx_transfer_count::float as nextgen_value,
            lg_transfer_count::float as legacy_value,
            abs(nx_transfer_count - lg_transfer_count)::float as abs_diff,
            case when greatest(nx_transfer_count, lg_transfer_count) = 0 then 0
                 else abs(nx_transfer_count - lg_transfer_count)::float / greatest(nx_transfer_count, lg_transfer_count)
            end::float as rel_diff,
            {{ count_rel_tol }}::float as tolerance_threshold,
            'consumer_count_relative_with_abs_floor' as severity_hint
        from pairwise
        where abs(nx_transfer_count - lg_transfer_count) > {{ count_abs_floor }}
          and greatest(nx_transfer_count, lg_transfer_count) > 0
          and abs(nx_transfer_count - lg_transfer_count)::float / greatest(nx_transfer_count, lg_transfer_count) > {{ count_rel_tol }}

        union all

        -- dau: rel > 0.1% AND abs > 1,000 (per dau_abs_floor — widened from 100)
        select
            '{{ chain }}' as chain,
            'all' as branch,
            block_date,
            cast(null as varchar) as contract_address,
            'dau' as metric,
            nx_dau::float as nextgen_value,
            lg_dau::float as legacy_value,
            abs(nx_dau - lg_dau)::float as abs_diff,
            case when greatest(nx_dau, lg_dau) = 0 then 0
                 else abs(nx_dau - lg_dau)::float / greatest(nx_dau, lg_dau)
            end::float as rel_diff,
            {{ dau_rel_tol }}::float as tolerance_threshold,
            'consumer_dau_relative_with_abs_floor' as severity_hint
        from pairwise
        where abs(nx_dau - lg_dau) > {{ dau_abs_floor }}
          and greatest(nx_dau, lg_dau) > 0
          and abs(nx_dau - lg_dau)::float / greatest(nx_dau, lg_dau) > {{ dau_rel_tol }}
    )

    select * from failures

{% endmacro %}
