{{
    config(
        materialized='incremental',
        snowflake_warehouse='BONK',
        database='BONK',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        full_refresh=var("full_refresh", false),
    )
 }}

 {% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2023-05-01' and (to_date(sysdate()) - 1)
)
, price_data as ({{ get_coingecko_metrics("bonk") }})

, bonk_supply_data as (
    select
        date
        , max_supply_native
        , total_supply_native
        , issued_supply_native
        , circulating_supply_native
    from {{ ref('fact_bonk_supply_data') }}
)

, letsbonk_metrics as (
    select
        date
        , unique_tokens_created_per_day
        , launchpad_dau
        , launchpad_volume
        , launchpad_txns
        , launchpad_fees
        , avg_swap_size_usd
        , buybacks
        , buybacks_native
        , fee_to_volume_ratio
    from {{ ref('fact_letsbonk_metrics') }}
)

, bonkbot_metrics as (
    select
        date
        , bonk_burned
        , overall_bonk_burned
        , dau
        , txns
        , volume
        , fees
    from {{ ref('fact_bonkbot_metrics') }}
)

-- Final combined query with one row per day
select
    date_spine.date
    --Market Data Metrics
    , price
    , market_cap
    , fdmc
    , token_volume


    --Usage Metrics
    , letsbonk_metrics.unique_tokens_created_per_day as coins_minted
    , letsbonk_metrics.launchpad_dau
    , bonkbot_metrics.dau as bot_dau
    , coalesce(letsbonk_metrics.launchpad_dau, 0) + coalesce(bonkbot_metrics.dau, 0) as dau
    , letsbonk_metrics.launchpad_volume as launchpad_volumes 
    , bonkbot_metrics.volume as bot_volume
    , coalesce(letsbonk_metrics.launchpad_volume, 0) + coalesce(bonkbot_metrics.volume, 0) as spot_volume
    , letsbonk_metrics.launchpad_txns
    , bonkbot_metrics.txns as bot_txns
    , coalesce(letsbonk_metrics.launchpad_txns, 0) + coalesce(bonkbot_metrics.txns, 0) as txns
    , letsbonk_metrics.launchpad_fees
    , bonkbot_metrics.fees as bot_fees
    , coalesce(letsbonk_metrics.launchpad_fees, 0) + coalesce(bonkbot_metrics.fees, 0) as fees

     -- Financial Statements
    , letsbonk_metrics.buybacks_native as buybacks_native
    , letsbonk_metrics.buybacks as buybacks
    , letsbonk_metrics.buybacks as launchpad_revenue
    , bonkbot_metrics.overall_bonk_burned as burns_native
    , bonkbot_metrics.overall_bonk_burned * price_data.price as burns
    , coalesce(bonkbot_metrics.bonk_burned, 0) + coalesce(letsbonk_metrics.buybacks_native, 0) as revenue_native
    , coalesce(bonkbot_metrics.bonk_burned * price_data.price, 0) + coalesce(letsbonk_metrics.buybacks, 0) as passive_revenue
    , passive_revenue as revenue
    , revenue as earnings

    --Supply Data
    , bonk_supply_data.max_supply_native
    , bonk_supply_data.total_supply_native
    , bonk_supply_data.issued_supply_native as outstanding_supply_native
    , bonk_supply_data.circulating_supply_native

    --Token Creation Metrics
    , letsbonk_metrics.unique_tokens_created_per_day

    --Additional Trading Metrics
    , letsbonk_metrics.avg_swap_size_usd
    , letsbonk_metrics.fee_to_volume_ratio

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join price_data using(date)
left join bonk_supply_data using(date)
left join letsbonk_metrics using(date)
left join bonkbot_metrics using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
order by date desc
