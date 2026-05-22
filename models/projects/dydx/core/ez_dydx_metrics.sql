-- buyback: 25% from 2025-03-25 (https://www.dydx.xyz/blog/dydx-buyback-program), raised to 75% from 2025-11-13 per Proposal #313 (https://www.coindesk.com/tech/2025/11/13/dydx-governance-approves-buyback-increase-to-75-of-protocol-revenue)
{{
    config(
        materialized="incremental",
        snowflake_warehouse="DYDX",
        database='RESULTS',
        schema='EZ_METRICS',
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

WITH 
    date_spine AS (
        SELECT * 
        FROM {{ ref('dim_date_spine') }}
        WHERE date BETWEEN '2020-09-20' AND TO_DATE(SYSDATE())
    )
    , trading_volume_data_v4 as (
        select date, trading_volume
        from {{ ref("fact_dydx_v4_trading_volume") }}
    )
    , fees_data_v4 as (
        select date, maker_fees, taker_fees, fees
        from {{ ref("fact_dydx_v4_fees") }}
    )
    , chain_data_v4 as (
        select date, maker_fees, maker_rebates, txn_fees
        from {{ ref("fact_dydx_v4_txn_fees") }}
    )
    , trading_fees_v4 as (
        select date, total_fees
        from {{ ref("fact_dydx_v4_trading_fees") }}
    )
    , unique_traders_data_v4 as (
        select date, unique_traders
        from {{ ref("fact_dydx_v4_unique_traders") }}
    )
    , trading_volume_data as (
        select date, trading_volume
        from {{ ref("fact_dydx_trading_volume") }}
        where market_pair is null
    )
    , unique_traders_data as (
        select date, unique_traders
        from {{ ref("fact_dydx_unique_traders") }}
        where unique_traders < 1e5
    )
    , dydx_supply_data AS (
        SELECT
            date
            , premine_unlocks_native
            , circulating_supply_native
        FROM {{ ref('fact_dydx_supply_data') }}
    )
    , dydx_open_interest as (
        select 
            date
            , sum(open_interest_usd) as open_interest_usd
        from {{ ref('fact_dydx_perps_markets') }}
        where is_active_market
        group by date
    )
    , price_data as (
        {{ get_coingecko_metrics("dydx-chain") }}
    )
    , token_incentives as (
        select
            day as date,
            sum(total_usd) as token_incentives
        from {{ref('fact_dydx_token_incentives')}}
        group by date
    )

SELECT
    date_spine.date as date
    , 'dydx' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc
    , price_data.token_volume

    --Usage Data
    , coalesce(unique_traders_data.unique_traders, 0) + coalesce(unique_traders_data_v4.unique_traders, 0) as perp_dau
    , coalesce(unique_traders_data.unique_traders, 0) + coalesce(unique_traders_data_v4.unique_traders, 0) as dau
    , coalesce(trading_volume_data.trading_volume, 0) + coalesce(trading_volume_data_v4.trading_volume, 0) as perp_volume

    --Fee Data
    , fees as trading_fees
    , txn_fees as chain_fees
    , coalesce(txn_fees, 0) + coalesce(fees, 0) as fees

    , case
        when date_spine.date >= '2025-11-13' then fees * 0.75
        when date_spine.date >= '2025-03-25' then fees * 0.25
        else 0
    end as buybacks
    , coalesce(dydx_open_interest.open_interest_usd, 0) as open_interest

    --Financial Statements
    -- Revenue = total fees (chain + trading). All fee destinations are tokenholder-controlled:
    -- buybacks (75%), staker rewards (15%), Treasury SubDAO (5%), MegaVault (5%).
    -- The buyback % is a capital allocation decision within revenue, not a revenue/non-revenue split.
    -- See https://dydx.forum/t/drc-revenue-share-on-dydx/4702
    , (coalesce(txn_fees, 0) + coalesce(fees, 0)) / price as revenue_native
    , coalesce(txn_fees, 0) + coalesce(fees, 0) as revenue
    , coalesce(txn_fees, 0) + coalesce(fees, 0) as active_revenue
    , buybacks as passive_revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , (coalesce(txn_fees, 0) + coalesce(fees, 0)) - coalesce(token_incentives.token_incentives, 0) AS earnings     
            
    -- Supply Metrics
    , dydx_supply_data.premine_unlocks_native as premine_unlocks_native
    , dydx_supply_data.circulating_supply_native as circulating_supply_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join trading_volume_data on date_spine.date = trading_volume_data.date
left join unique_traders_data on date_spine.date = unique_traders_data.date
left join trading_volume_data_v4 on date_spine.date = trading_volume_data_v4.date
left join fees_data_v4 on date_spine.date = fees_data_v4.date
left join chain_data_v4 on date_spine.date = chain_data_v4.date
left join unique_traders_data_v4 on date_spine.date = unique_traders_data_v4.date
left join dydx_supply_data on date_spine.date = dydx_supply_data.date
left join price_data on date_spine.date = price_data.date
left join dydx_open_interest on date_spine.date = dydx_open_interest.date
LEFT JOIN token_incentives ON date_spine.date = token_incentives.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date, custom_healing_days=3) }}
and date_spine.date < to_date(sysdate())
