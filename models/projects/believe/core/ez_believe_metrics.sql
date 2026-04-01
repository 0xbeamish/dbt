{{
    config(
        materialized="incremental",
        snowflake_warehouse="BELIEVE",
        database="believe",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    believe_swap_trades as (
        select
            date(block_timestamp) as date
            , sum(amount_usd) as trading_volume
            , count(distinct trader) as unique_traders
            , count(distinct tx_id) as txns
        from {{ ref('fact_believe_trades') }}
        group by 1
    ),
    believe_coins_minted as (
        select
            date(block_timestamp) as date
            , count(distinct coins_minted_address) as coins_minted
        from {{ ref('fact_believe_coins_minted') }}
        group by 1
    ),
    believe_fees as (
        select
            date
            , sum(amount_native) as fees_native
            , sum(amount_usd) as ecosystem_revenue
        from {{ ref('fact_believe_fees') }}
        group by 1
    ),
    market_metrics as (
        {{  get_coingecko_metrics('ben-pasternak')  }}
    ),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'believe_swap_trades',
                'believe_coins_minted',
                'believe_fees',
                'market_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    -- Standardized Metrics
    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv
    -- Usage Metrics
    , believe_swap_trades.trading_volume as launchpad_volumes
    , believe_swap_trades.txns as launchpad_txns
    , believe_swap_trades.unique_traders as launchpad_dau
    , believe_coins_minted.coins_minted
    , believe_fees.ecosystem_revenue
    , believe_fees.fees_native
    , believe_fees.ecosystem_revenue * 0.5 as foundation_fee_allocation
    , believe_fees.ecosystem_revenue * 0.5 as service_fee_allocation
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join believe_swap_trades using (date)
left join believe_coins_minted using (date)
left join market_metrics using (date)
left join believe_fees using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())