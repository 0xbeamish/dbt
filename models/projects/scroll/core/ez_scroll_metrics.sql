{{
    config(
        materialized="incremental",
        snowflake_warehouse="SCROLL",
        database="scroll",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date
            , txns
            , daa as dau
            , gas_usd as fees
            , median_gas_usd as median_txn_fee
            , gas as fees_native
            , revenue
            , revenue_native
            , l1_data_cost
            , l1_data_cost_native
        from {{ ref("fact_scroll_txns") }}
        left join {{ ref("fact_scroll_daa") }} using (date)
        left join {{ ref("fact_scroll_gas_gas_usd_revenue") }} using (date)
    )
    , github_data as ({{ get_github_metrics("scroll") }})
    , contract_data as ({{ get_contract_metrics("scroll") }})
    , defillama_data as ({{ get_defillama_metrics("scroll") }})
    , rolling_metrics as ({{ get_rolling_active_address_metrics("scroll") }})
    , scroll_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_scroll_daily_dex_volumes") }}
    )
    , market_metrics as ({{ get_coingecko_metrics("scroll") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'github_data',
                'contract_data',
                'defillama_data',
                'rolling_metrics',
                'scroll_dex_volumes',
                'market_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    , 'scroll' as artemis_id
    , 'scroll' as chain

    -- Standardized Metrics
    
    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume
    
    -- Usage Data
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau as dau
    , rolling_metrics.wau as chain_wau
    , rolling_metrics.mau as chain_mau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , scroll_dex_volumes.dex_volumes as chain_spot_volume
    , scroll_dex_volumes.adjusted_dex_volumes as adjusted_dex_volumes

    -- Fee Data
    , fundamental_data.fees_native as fees_native
    , fundamental_data.fees as chain_fees
    , fundamental_data.fees as fees
    , fundamental_data.fees / fundamental_data.txns as chain_avg_txn_fee
    , fundamental_data.median_txn_fee as chain_median_txn_fee
    , fundamental_data.l1_data_cost as l1_fee_allocation
    , fundamental_data.fees - fundamental_data.l1_data_cost as tokenholder_fee_allocation

    -- Financial Statement
    , fundamental_data.revenue_native as revenue_native
    , fundamental_data.revenue as passive_revenue -- 100% goes to Scroll Vault (https://docs.scroll.io/en/developers/transaction-fees-on-scroll/)
    , fundamental_data.revenue as revenue
    
    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join github_data using (date)
left join contract_data using (date)
left join defillama_data using (date)
left join rolling_metrics using (date)
left join scroll_dex_volumes using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
