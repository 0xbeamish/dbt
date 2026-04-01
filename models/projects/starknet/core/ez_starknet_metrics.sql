-- depends_on {{ ref("ez_starknet_transactions") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="STARKNET",
        database="starknet",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as ({{ get_fundamental_data_for_chain("starknet") }}),
    market_metrics as ({{ get_coingecko_metrics("starknet") }}),
    defillama_data as ({{ get_defillama_metrics("starknet") }}),
    expenses_data as (
        select date, chain, l1_data_cost_native, l1_data_cost
        from {{ ref("fact_starknet_l1_data_cost") }}
    ),
    github_data as ({{ get_github_metrics("starknet") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("starknet") }}),
    bridge_volume_metrics as (
        select date, bridge_volume
        from {{ ref("fact_starknet_bridge_bridge_volume") }}
        where chain is null
    ),
    bridge_flows_metrics as (
        select date, SUM(inflow) as inflow, SUM(outflow) as outflow
        from {{ ref("fact_starknet_bridge_bridge_volume") }}
        where chain is not null
        group by 1
    ),
    bridge_daa_metrics as (
        select date, bridge_daa
        from {{ ref("fact_starknet_bridge_bridge_daa") }}
    ),
    fees_data as (
        select date
        , fees_native
        from {{ ref("fact_starknet_fees") }}
    )
    , staked_native_data as (
        select date, staked_native
        from {{ ref("fact_starknet_staked_native") }}
    )
    , supply_data as (
        select date, max_supply_native, total_supply_native, outstanding_supply_native, circulating_supply_native
        from {{ ref("fact_starknet_supply_data") }}
    )
    , dau_data as (
        select date, dau
        from {{ ref("fact_starknet_dau") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'market_metrics',
                'defillama_data',
                'expenses_data',
                'github_data',
                'rolling_metrics',
                'bridge_volume_metrics',
                'bridge_flows_metrics',
                'bridge_daa_metrics',
                'fees_data',
                'staked_native_data',
                'supply_data',
                'dau_data'
            ]
        ) }}
    )

select
    date_spine.date
    , 'starknet' as artemis_id
    
    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , dau_data.dau as chain_dau
    , dau_data.dau as dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , fundamental_data.avg_txn_fee as chain_avg_txn_fee
    , fundamental_data.median_txn_fee as chain_median_txn_fee
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , defillama_data.dex_volumes as chain_spot_volume
    , defillama_data.tvl as chain_tvl
    , defillama_data.tvl as tvl

    -- Fee Data
    , fees_data.fees_native as fees_native
    , fundamental_data.fees as chain_fees
    , fundamental_data.fees as fees
    , expenses_data.l1_data_cost as l1_fee_allocation
    , coalesce(fundamental_data.fees, 0) -  coalesce(expenses_data.l1_data_cost, 0) as validator_fee_allocation
    , coalesce(fundamental_data.fees_native, 0) -  coalesce(expenses_data.l1_data_cost_native, 0) as validator_fee_allocation_native

    -- Financial Statements
    , validator_fee_allocation as active_revenue
    , 0 as passive_revenue
    , active_revenue + passive_revenue as revenue

    -- Bridge Metrics
    , bridge_volume_metrics.bridge_volume
    , bridge_daa_metrics.bridge_daa
    , bridge_flows_metrics.inflow
    , bridge_flows_metrics.outflow

    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem

    -- Supply Metrics
    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.outstanding_supply_native
    , supply_data.circulating_supply_native

    -- Market Data
    , market_metrics.token_turnover_fdv
    , market_metrics.token_turnover_circulating

    -- Bespoke Metrics
    , staked_native_data.staked_native as total_staked_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join market_metrics using (date)
left join defillama_data using (date)
left join expenses_data using (date)
left join github_data using (date)
left join rolling_metrics using (date)
left join bridge_volume_metrics using (date)
left join bridge_daa_metrics using (date)
left join bridge_flows_metrics using (date)
left join fees_data using (date)
left join supply_data using (date)
left join staked_native_data using (date)
left join dau_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
