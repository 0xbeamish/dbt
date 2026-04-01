--depends_on {{ ref("fact_zksync_rolling_active_addresses") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="ZKSYNC",
        database="zksync",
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

    with date_spine AS (
        SELECT date
            FROM {{ ref("dim_date_spine") }}
            WHERE date >= '2023-02-14' -- Chain genesis
        AND date < to_date(sysdate())
    ),
    fundamental_data as (
        select
            date,
            chain,
            daa as dau,
            txns,
            gas,
            gas_usd,
            median_gas_usd as median_txn_fee
        from {{ ref("fact_zksync_daa_txns_gas_gas_usd") }}
    ),
    rolling_metrics as ({{ get_rolling_active_address_metrics("zksync") }}),
    revenue_data as (
        select date, revenue, revenue_native, l1_data_cost, l1_data_cost_native
        from {{ ref("fact_zksync_revenue") }}
    ),
    bridge_volume_metrics as (
        select date, bridge_volume
        from {{ ref("fact_zksync_era_bridge_bridge_volume") }}
        where chain is null
    ),
    bridge_flows_metrics as (
        select date, SUM(inflow) as inflow, SUM(outflow) as outflow
        from {{ ref("fact_zksync_era_bridge_bridge_volume") }}
        where chain is not null
        group by 1
    ),
    bridge_daa_metrics as (
        select date, bridge_daa
        from {{ ref("fact_zksync_era_bridge_bridge_daa") }}
    ),
    zksync_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_zksync_daily_dex_volumes") }}
    )
    , supply_data as (
        select
            date
            , gross_emissions_native
            , premine_unlocks_native
            , burns_native
            , net_supply_change_native
            , circulating_supply_native
        from {{ ref("fact_zksync_supply_data") }}
    )
    , market_metrics as (
        {{ get_coingecko_metrics('zksync') }}
    )
select
    date_spine.date
    , 'zksync' as artemis_id
    , fundamental_data.chain

    -- Standardized Metrics
    
    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau as dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , fundamental_data.median_txn_fee as chain_median_txn_fee
    , zksync_dex_volumes.dex_volumes as chain_spot_volume
    , zksync_dex_volumes.adjusted_dex_volumes as adjusted_dex_volumes

    -- Fee Data
    , fundamental_data.gas_usd as fees
    , fundamental_data.gas as fees_native
    , revenue_data.l1_data_cost as l1_fee_allocation
    , revenue_data.l1_data_cost_native as l1_fee_allocation_native
    , revenue_data.revenue as foundation_fee_allocation
    , revenue_data.revenue_native as foundation_fee_allocation_native
    
    -- Financial Statement
    , revenue_data.revenue_native as revenue_native
    , revenue_data.revenue as passive_revenue
    , revenue_data.revenue as revenue

    -- Bridge Metrics
    , bridge_volume_metrics.bridge_volume as bridge_volume
    , bridge_daa_metrics.bridge_daa as bridge_dau
    , bridge_flows_metrics.inflow
    , bridge_flows_metrics.outflow
    
    -- Token Turnover/Other Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Supply Data
    , supply_data.gross_emissions_native
    , supply_data.premine_unlocks_native
    , supply_data.burns_native
    , supply_data.net_supply_change_native
    , supply_data.circulating_supply_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join rolling_metrics using (date)
left join revenue_data using (date)
left join bridge_volume_metrics using (date)
left join bridge_daa_metrics using (date)
left join bridge_flows_metrics using (date)
left join zksync_dex_volumes using (date)
left join market_metrics using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())