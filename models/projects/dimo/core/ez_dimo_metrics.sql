{{
    config(
        materialized="incremental",
        snowflake_warehouse="DIMO",
        database="dimo",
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

with token_incentives as (
    select
        date,
        token_incentives_native,
        token_incentives
    from {{ ref("fact_dimo_token_incentives") }}
)
, airdrop as (
    select
        date,
        daily_airdrop_amount,
        daily_airdrop_amount_native
    from {{ ref("fact_dimo_airdrop") }}
)
, market_metrics as (
    {{ get_coingecko_metrics("dimo") }}
)
, fees as (
    select
        date,
        fees
    from {{ ref("fact_dimo_fees") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between (SELECT min(date) from airdrop) and to_date(sysdate())
)
select
    date_spine.date
    , 'dimo' as artemis_id

    -- Market Metrics
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume
    
    -- Fee Metrics
    , fees.fees

    -- Financial Metrics
    , token_incentives.token_incentives

    -- Supply Data
    , token_incentives.token_incentives_native as gross_emissions_native
    , airdrop.daily_airdrop_amount as airdrop
    , airdrop.daily_airdrop_amount_native as airdrop_native

    -- Other Metrics
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_metrics using(date)
left join token_incentives using(date)
left join airdrop using(date)
left join fees using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())