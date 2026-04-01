{{
    config(
        materialized="incremental",
        snowflake_warehouse="HEAVEN",
        database="heaven",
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

WITH heaven_metrics AS (
    SELECT
        date,
        spot_volume,
        fees,
        coins_minted,
        dau,
        buybacks_native,
        burns_native
    FROM {{ ref('fact_heaven_metrics') }}
)
, market_metrics AS ({{ get_coingecko_metrics("heaven") }}) 
, date_spine AS (
    select * 
    from {{ ref('dim_date_spine') }} 
    where date between '2025-08-17' and to_date(sysdate()) - 1
)

SELECT
    date_spine.date
    , 'heaven' as artemis_id

    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , heaven_metrics.dau
    , heaven_metrics.dau as spot_dau
    , heaven_metrics.spot_volume
    , heaven_metrics.coins_minted

    -- Fee Data
    , heaven_metrics.fees / market_metrics.price as fees_native
    , heaven_metrics.fees

    -- Fee Allocation
    , heaven_metrics.burns_native as burned_fee_allocation

    -- Financial Statements
    , heaven_metrics.buybacks_native
    , heaven_metrics.buybacks_native * market_metrics.price as buybacks
    , heaven_metrics.burns_native
    , heaven_metrics.burns_native * market_metrics.price as burns
    , heaven_metrics.burns_native * market_metrics.price as passive_revenue
    , heaven_metrics.burns_native as revenue_native
    , heaven_metrics.burns_native * market_metrics.price as revenue


    -- Token Turnover Metrics
    , coalesce(market_metrics.token_turnover_circulating, 0) as token_turnover_circulating
    , coalesce(market_metrics.token_turnover_fdv, 0) as token_turnover_fdv


    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
left join market_metrics using (date)
left join heaven_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())