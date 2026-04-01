{{
    config(
        materialized="incremental",
        snowflake_warehouse="CELO",
        database="celo",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date, chain, gas_usd as fees, revenue, txns, dau, avg_txn_fee
        from {{ ref("fact_celo_dau_txns_gas_usd_revenue_avg_txn_fee") }}
    ),
    price_data as ({{ get_coingecko_metrics("celo") }}),
    defillama_data as ({{ get_defillama_metrics("celo") }}),
    github_data as ({{ get_github_metrics("celo") }}),
    stablecoin_data as ({{ get_stablecoin_metrics_by_chain("celo", backfill_date) }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("celo") }}),
    celo_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_celo_daily_dex_volumes") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'price_data',
                'defillama_data',
                'github_data',
                'stablecoin_data',
                'rolling_metrics',
                'celo_dex_volumes'
            ]
        ) }}
    )
select
    date_spine.date
    , 'celo' as artemis_id

    -- Standardized Metrics
    -- Market Data
    , price
    , market_cap
    , fdmc
    , tvl
    -- Chain Usage Metrics
    , txns AS chain_txns
    , txns
    , dau AS chain_dau
    , dau
    , wau AS chain_wau
    , mau AS chain_mau
    , avg_txn_fee AS chain_avg_txn_fee
    , celo_dex_volumes.dex_volumes AS chain_spot_volume
    , celo_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted

    -- Cashflow metrics
    , fees AS chain_fees
    , fees
    , revenue AS burned_fee_allocation

    -- Financial Metrics
    , revenue AS passive_revenue
    , revenue

    -- Developer Metrics
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem

    -- Stablecoin Metrics
    , stablecoin_total_supply as stablecoin_supply
    , stablecoin_txns
    , stablecoin_dau
    , stablecoin_transfer_volume
    , stablecoin_tokenholder_count
    , artemis_stablecoin_txns
    , artemis_stablecoin_dau
    , artemis_stablecoin_transfer_volume
    , p2p_stablecoin_tokenholder_count
    , p2p_stablecoin_txns
    , p2p_stablecoin_dau
    , p2p_stablecoin_transfer_volume

    -- Legacy Metrics
    , celo_dex_volumes.adjusted_dex_volumes

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join price_data using (date)
left join defillama_data using (date)
left join github_data using (date)
left join stablecoin_data using (date)
left join rolling_metrics using (date)
left join celo_dex_volumes using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
