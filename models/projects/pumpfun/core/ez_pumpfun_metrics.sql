{{
    config(
        materialized='incremental',
        snowflake_warehouse='PUMPFUN',
        database='PUMPFUN',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
 }}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2023-10-01' and (to_date(sysdate()) - 1)
)


, pumpswap_metrics as (
    select
        date,
        'pumpswap' as version,
        coalesce(spot_dau, 0) as spot_dau,
        coalesce(spot_txns, 0) as spot_txns,
        coalesce(spot_volume, 0) as spot_volume,
        coalesce(spot_fees, 0) as spot_protocol_fees,
        coalesce(spot_lp_fees, 0) as spot_lp_fees,
        coalesce(creator_fee_usd, 0) as spot_creator_fees
    from {{ ref('fact_pumpswap_metrics') }}

)
, pumpfun_metrics as (
    select
        date,
        coalesce(launchpad_dau, 0) as launchpad_dau,
        coalesce(launchpad_txns, 0) as launchpad_txns,
        coalesce(launchpad_volume, 0) as launchpad_volume,
        coalesce(launchpad_fees, 0) as launchpad_fees,
        coalesce(launchpad_creator_fees, 0) as launchpad_creator_fees,
        coalesce(coins_minted, 0) as coins_minted,
        coalesce(tokens_graduated, 0) as tokens_graduated,
        coalesce(migration_percentage, 0) as graduation_percentage,
        aggregated_fdmc_usd as aggregated_fdmc
    from {{ ref('fact_pumpfun_metrics') }}


)
, pumpfun_buybacks as (
    select
        date,
        buyback_sol as revenue_sol,
        buyback_usd as revenue,
        pump_tokens_bought as buybacks_native,
        total_fees_usd as api_total_fees,
        pump_fees_usd as api_launchpad_fees,
        pump_amm_fees_usd as api_spot_fees
    from {{ ref('fact_pumpfun_buybacks') }}
)

, issued_supply_and_float as (
    select
        day as date,
        initial_supply as initial_supply_native,
        total_supply as total_supply_native,
        issued_supply,
        circulating_supply as circulating_supply_native
    from {{ ref('fact_pumpfun_issued_supply_and_float') }}
)
, tvl as (
    SELECT 
        date,
        SUM(balance) as tvl
    FROM {{ ref('fact_pumpfun_tvl_by_token') }} 
    group by 1
)

, market_metrics as ( {{ get_coingecko_metrics("pump-fun") }})
-- Final combined query with one row per day
select
    date_spine.date

    --Standardized Metrics

    --Market Metrics
    , market_metrics.price as price
    , market_metrics.token_volume as token_volume
    , market_metrics.market_cap as market_cap
    , market_metrics.fdmc as fdmc
    
    --Usage Metrics
    , pumpfun_metrics.launchpad_dau
    , pumpfun_metrics.launchpad_txns
    , pumpfun_metrics.launchpad_volume as launchpad_volumes
    , pumpswap_metrics.spot_dau
    , pumpswap_metrics.spot_txns
    , pumpswap_metrics.spot_volume
    , pumpfun_metrics.coins_minted
    , pumpfun_metrics.tokens_graduated
    , pumpfun_metrics.graduation_percentage
    , pumpfun_metrics.aggregated_fdmc
    , tvl.tvl as tvl
    
    --Cashflow Metrics
    , pumpswap_metrics.spot_protocol_fees
    , pumpswap_metrics.spot_lp_fees
    , case
        when pumpswap_metrics.spot_protocol_fees is not null
        then coalesce(pumpswap_metrics.spot_protocol_fees, 0) + coalesce(pumpswap_metrics.spot_lp_fees, 0) + coalesce(pumpswap_metrics.spot_creator_fees, 0)
        else pumpfun_buybacks.api_spot_fees
      end as spot_fees
    , pumpswap_metrics.spot_creator_fees
    , pumpfun_metrics.launchpad_creator_fees
    , coalesce(pumpswap_metrics.spot_creator_fees, 0) + coalesce(pumpfun_metrics.launchpad_creator_fees, 0) as creator_fees
    , case
        when pumpfun_metrics.launchpad_fees is not null
        then coalesce(pumpfun_metrics.launchpad_fees, 0) + coalesce(pumpfun_metrics.launchpad_creator_fees, 0)
        else pumpfun_buybacks.api_launchpad_fees
      end as launchpad_fees
    , case
        when pumpfun_metrics.launchpad_fees is not null or pumpswap_metrics.spot_protocol_fees is not null
        then coalesce(pumpfun_metrics.launchpad_fees, 0) + coalesce(pumpfun_metrics.launchpad_creator_fees, 0) + coalesce(pumpswap_metrics.spot_protocol_fees, 0) + coalesce(pumpswap_metrics.spot_lp_fees, 0) + coalesce(pumpswap_metrics.spot_creator_fees, 0)
        else pumpfun_buybacks.api_total_fees
      end as fees

    -- Financial Statement Metrics
    , coalesce(pumpfun_buybacks.revenue, 0) as revenue --buybacks = revenue
    , coalesce(pumpfun_buybacks.revenue, 0) as passive_revenue --buybacks = revenue

    -- PUMP Buyback Metrics
    , coalesce(pumpfun_buybacks.buybacks_native, 0) as buybacks_native

    -- Issued Supply Metrics
    , issued_supply_and_float.initial_supply_native
    , issued_supply_and_float.total_supply_native
    , issued_supply_and_float.issued_supply as outstanding_supply_native
    , issued_supply_and_float.circulating_supply_native

    --Token Turnover Metrics
    , market_metrics.token_turnover_circulating as token_turnover_circulating
    , market_metrics.token_turnover_fdv as token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join pumpfun_metrics using(date)
left join pumpswap_metrics using(date)
left join market_metrics using(date)
left join pumpfun_buybacks using(date)
left join issued_supply_and_float using(date)
left join tvl using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
order by date desc