{{
    config(
        materialized="incremental",
        snowflake_warehouse="ETHERFI",
        database="etherfi",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with restaked_eth_metrics as (
    select
        date,
        chain,
        num_restaked_eth,
        amount_restaked_usd,
        num_restaked_eth_net_change,
        amount_restaked_usd_net_change
    from {{ ref('fact_etherfi_restaked_eth_count_with_usd_and_change') }}
)
, daily_supply_data as (
    select
        date,
        daily_insider_unlocked_native,
        total_supply_native,
        outstanding_supply_native,
        circulating_supply_native
    from {{ ref('fact_etherfi_daily_supply_data') }}
)
, fees as (
    SELECT
        block_timestamp::date as date,
        sum(amount_usd) as fees
    FROM {{ ref('fact_etherfi_all_fees_revenue') }}
    group by date
    
)
, defillama_tvl as (
    select
        date,
        avg(stake_tvl) as stake_tvl,
        avg(liquid_tvl) as liquid_tvl,
        avg(liquid_tvl) * 0.000055 as liquid_fees_usd
    from {{ ref('fact_etherfi_tvl') }}
    group by 1
)
, market_metrics as (
    {{get_coingecko_metrics('ether-fi')}}
)
, buybacks as (
    select
        block_timestamp::date as date,
        sum(buybacks) as buybacks,
        sum(buybacks_native) as buybacks_native
    from {{ ref('fact_etherfi_buybacks') }}
    group by 1
)
, card_metrics as (
    select
        date,
        sum(num_txns) as num_txns,
        sum(cards) as cards,
        sum(spend_usd) as spend_usd,
        sum(cashback_usd) as cashback_usd,
        sum(new_cards) as new_cards
    from {{ ref('fact_etherfi_card_data') }}
    group by 1
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'restaked_eth_metrics',
        'daily_supply_data',
        'fees',
        'defillama_tvl',
        'market_metrics',
        'buybacks',
        'card_metrics'
    ]) }}
)

SELECT
    date_spine.date
    , 'etherfi' as artemis_id

    --Standardized Metrics
    --Market Metrics
    , market_metrics.price as price
    , market_metrics.token_volume as token_volume
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc

    --Usage Metrics
    , restaked_eth_metrics.num_restaked_eth as lrt_tvl_native
    , restaked_eth_metrics.amount_restaked_usd as lrt_tvl
    , restaked_eth_metrics.num_restaked_eth as tvl_native
    , restaked_eth_metrics.amount_restaked_usd as tvl

    --Cash Flow Metrics
    , coalesce(fees.fees, 0) as fees
    , coalesce(defillama_tvl.liquid_fees_usd, 0)  as equity_fee_allocation

    --Buyback Metrics
    , coalesce(buybacks.buybacks, 0) as revenue
    , coalesce(buybacks.buybacks, 0) as passive_revenue
    , coalesce(buybacks.buybacks, 0) as buybacks
    , coalesce(buybacks.buybacks_native, 0) as buybacks_native

    --Token Turnover Metrics
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- Supply Data
    , 0 as gross_emissions_native
    , daily_supply_data.daily_insider_unlocked_native as premine_unlocks_native
    , 0 as burns_native
    , daily_supply_data.daily_insider_unlocked_native as net_supply_change_native
    , daily_supply_data.total_supply_native
    , daily_supply_data.outstanding_supply_native
    , daily_supply_data.circulating_supply_native

    -- Card Metrics
    , card_metrics.num_txns as card_txns
    , card_metrics.cards as num_cards
    , card_metrics.spend_usd as card_volume
    , card_metrics.cashback_usd as card_cashback
    , card_metrics.new_cards as num_new_cards

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join restaked_eth_metrics using(date)
left join fees using(date)
left join defillama_tvl using(date)
left join daily_supply_data using(date)
left join market_metrics using(date)
left join buybacks using(date)
left join card_metrics using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())

