{{
    config(
        materialized='table',
        database='ousg',
        schema='core',
        snowflake_warehouse='ONDO',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production'],
        alias='ez_metrics_by_chain',
    )
}}

with ousg_metrics as (
    SELECT 
        date 
        , chain
        , SUM(rwa_supply_usd) AS tokenized_market_cap
    FROM {{ ref("agg_rwa_by_product_and_chain") }}
    WHERE issuer_id = 'ondo'
    AND symbol = 'OUSG'
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'ousg_metrics'
    ], column_name='chain') }}
)

SELECT 
    date_spine.date 
    , date_spine.chain
    , ousg_metrics.tokenized_market_cap
FROM date_spine
LEFT JOIN ousg_metrics using (date, chain)
ORDER BY 1 DESC
