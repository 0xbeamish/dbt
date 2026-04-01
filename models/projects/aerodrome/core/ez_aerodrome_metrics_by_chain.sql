{{
    config(
        materialized='table',
        snowflake_warehouse='AERODROME',
        database='aerodrome',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with swap_metrics as (
    SELECT
        block_timestamp::date as date,
        COUNT(DISTINCT sender) as unique_traders,
        COUNT(*) as total_swaps,
        SUM(amount_in_usd) as daily_volume_usd,
        SUM(fee_usd) as daily_fees_usd
    FROM {{ ref('fact_aerodrome_swaps') }}
    GROUP BY 1
)
, tvl_metrics as (
    SELECT
        date,
        SUM(token_balance_usd) as tvl_usd
    FROM {{ ref('fact_aerodrome_tvl') }}
    GROUP BY date
)
, token_incentives as (
        select
            day as date,
            usd_value as token_incentives
        from {{ref('fact_aerodrome_token_incentives')}}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['swap_metrics', 'tvl_metrics']) }}
)
SELECT
    ds.date
    , 'base' as chain

    -- Standardized Metrics
    -- Usage/Sector Metrics
    , sm.unique_traders as spot_dau
    , sm.total_swaps as spot_txns
    , sm.daily_volume_usd as spot_volume
    , tm.tvl_usd as tvl

    -- Money Metrics
    , sm.daily_fees_usd as spot_fees
    , sm.daily_fees_usd as fees
    , sm.daily_fees_usd as staking_fee_allocation
    , coalesce(ti.token_incentives, 0) as token_incentives
FROM date_spine ds
LEFT JOIN swap_metrics sm using (date)
LEFT JOIN tvl_metrics tm using (date)
LEFT JOIN token_incentives ti using (date)
