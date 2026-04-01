{{
    config(
        materialized='table',
        database='ondo',
        schema='core',
        snowflake_warehouse='ONDO',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production'],
        alias='ez_metrics_by_category',
    )
}}

WITH max_stock_date AS (
    SELECT MAX(date) AS max_date
    FROM {{ ref("agg_rwa_by_product_and_chain") }}
    WHERE issuer_id = 'ondo'
        AND product_type = 'Stock'
)

, ondo_data as (
    SELECT
        date
        , product_type AS category
        , SUM(rwa_supply_usd) AS tokenized_market_cap
    FROM {{ ref("agg_rwa_by_product_and_chain") }}
    WHERE issuer_id = 'ondo'
        AND date <= (SELECT max_date FROM max_stock_date) -- because some Ondo GM data from their API lags by one day, ensure we only include data up to the max stock date
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['ondo_data'], column_name='category') }}
)

SELECT
    date_spine.date
    , date_spine.category
    , ondo_data.tokenized_market_cap
FROM date_spine
LEFT JOIN ondo_data using (date, category)
ORDER BY 1 DESC
