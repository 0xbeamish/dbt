{{
    config(
        materialized="table",
        snowflake_warehouse="KAMINO",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with lending_metrics as (
    SELECT
        date
        , upper(symbol) as token
        , sum(borrow_tvl) as borrow_tvl
        , sum(deposit_tvl) as deposit_tvl
        , sum(tvl) as tvl
        , sum(interest_fees_accrued) as interest_fees_accrued
    FROM {{ ref("agg_kamino_metrics_by_token_daily") }}
    WHERE symbol IS NOT NULL
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['lending_metrics'], column_name='token') }}
)

SELECT
    date_spine.date
    , date_spine.token
    , lending_metrics.borrow_tvl as lending_loans
    , lending_metrics.deposit_tvl as lending_deposits
    , lending_metrics.tvl
    , lending_metrics.interest_fees_accrued as lending_fees
FROM date_spine
LEFT JOIN lending_metrics
    ON date_spine.date = lending_metrics.date
    AND date_spine.token = lending_metrics.token
WHERE {{ filter_null_metrics(['lending_metrics']) }}
