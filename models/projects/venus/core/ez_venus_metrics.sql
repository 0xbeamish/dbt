{{
    config(
        materialized="incremental",
        snowflake_warehouse="venus",
        database="venus",
        schema="core",
        alias="ez_metrics",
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

WITH
    venus_by_chain AS (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_venus_v4_lending_bsc"),
                ],
            )
        }}
    )
    , venus_metrics AS (
        SELECT
            date
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
            , sum(tvl) as tvl
            , sum(interest_rate_fees) as lending_interest_fees
            , sum(reserve_factor_fees) as revenue
        FROM venus_by_chain
        GROUP BY 1
    )

    , token_incentives AS (
        SELECT
            date
            , token_incentives
        FROM {{ ref("fact_venus_token_incentives") }}
    )
    , market_data AS ({{ get_coingecko_metrics("venus") }})
    , date_spine as (
        {{ custom_date_spine(ctes_list=["venus_metrics", "market_data", "token_incentives"]) }}
    )

SELECT
    ds.date
    , 'venus' as artemis_id

    -- Standardized Metrics

    -- Market Data 
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , venus_metrics.daily_borrows_usd as lending_loans
    , venus_metrics.daily_supply_usd as lending_deposits
    , venus_metrics.tvl as tvl

    -- Financial Statements 
    , venus_metrics.lending_interest_fees
    , venus_metrics.lending_interest_fees as fees
    , venus_metrics.revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(venus_metrics.revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN venus_metrics USING (date)
LEFT JOIN token_incentives USING (date)
LEFT JOIN market_data USING (date)
WHERE true
{{ ez_metrics_incremental("ds.date", backfill_date) }}
AND ds.date < to_date(sysdate())

