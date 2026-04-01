{{
    config(
        materialized="incremental",
        snowflake_warehouse="COMPOUND",
        database="compound",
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

with
    compound_metrics as (
        SELECT 
            date,
            sum(daily_borrows_usd) as lending_loans,
            sum(daily_supply_usd) as lending_deposits,
            sum(tvl) as tvl,
            sum(interest_rate_fees) as lending_interest_fees,
            sum(reserve_factor_fees) as revenue,
        from {{ ref("fact_compound_lending_by_date_token_chain") }}
        group by 1
    )
    , price_data as ({{ get_coingecko_metrics("compound-governance-token") }})
    , token_incentives as (
        select
            day as date,
            total_usd_value as token_incentives
        from {{ref('fact_compound_token_incentives')}}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=["compound_metrics", "price_data", "token_incentives"]) }}
    )
select
    ds.date
    , 'compound' as artemis_id

    -- Standardized metrics
    -- Market Metrics
    , price_data.price as price
    , price_data.market_cap as market_cap
    , price_data.fdmc as fdmc
    , price_data.token_volume as token_volume

    -- Usage Metrics
    , compound_metrics.lending_loans
    , compound_metrics.lending_deposits
    , compound_metrics.tvl

    -- Financial Metrics
    , compound_metrics.lending_interest_fees
    , compound_metrics.lending_interest_fees as fees
    , compound_metrics.revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(compound_metrics.revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings
    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join compound_metrics using (date)
left join price_data using (date)
left join token_incentives using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())