{{
    config( 
        materialized="incremental",
        snowflake_warehouse="RIPPLE",
        database="ripple",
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
    fundamental_data as (
        select
            date,
            chain_fees,
            chain_fees_native,
            chain_dau,
            chain_txns
        from {{ ref("fact_ripple_fundamental_metrics") }}
    )
    , price_data as ({{ get_coingecko_metrics("ripple") }})
    , supply_data as (
        select
            date,
            total_supply,
            issued_supply,
            circulating_supply
        from {{ ref("fact_ripple_supply_data") }}
    )
    , coinglass_etf_metrics as (
        select
            date,
            sum(etf_flows) as etf_flows,
            sum(etf_flows_native) as etf_flows_native,
            sum(etf_aum) as etf_aum,
            sum(etf_aum_native) as etf_aum_native
        from {{ ref("agg_coinglass_etf_metrics_by_ticker") }}
        where asset = 'xrp'
        group by date
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'price_data',
                'supply_data',
                'coinglass_etf_metrics'
            ]
        ) }}
    )
select
    date_spine.date

    -- Market Metrics
    , price_data.price
    , price_data.market_cap
    , price_data.fdmc
    , price_data.token_volume

    -- Usage Metrics
    , chain_dau
    , chain_dau as dau
    , chain_txns
    , chain_txns as txns
    
    -- Cash Flow Metrics
    , chain_fees
    , chain_fees as fees
    , chain_fees as revenue
    , chain_fees as passive_revenue
    , chain_fees as burned_fee_allocation
    , chain_fees_native as fees_native
    , chain_fees_native as revenue_native
    , chain_fees_native as burned_fee_allocation_native

    -- Supply Metrics
    , total_supply as total_supply_native
    , issued_supply as outstanding_supply_native
    , circulating_supply as circulating_supply_native

    -- Other Metrics
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

    -- ETF Data (Coinglass API - issuer reported)
    , coinglass_etf_metrics.etf_flows
    , coinglass_etf_metrics.etf_flows_native
    , coinglass_etf_metrics.etf_aum
    , coinglass_etf_metrics.etf_aum_native
    , coinglass_etf_metrics.etf_aum / nullif(price_data.market_cap, 0) as etf_aum_to_mcap

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join price_data using (date)
left join supply_data using (date)
left join coinglass_etf_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())