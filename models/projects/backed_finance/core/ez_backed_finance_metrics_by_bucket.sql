{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BACKED_FINANCE',
        database = 'BACKED_FINANCE',
        schema = 'core',
        tags=["ez_metrics"],
        alias = 'ez_metrics_by_bucket'
    )
}}

SELECT 
    date
    , application_id AS bucket
    , SUM(dex_volumes) AS tokenized_shares_trading_volume
FROM {{ ref("fact_xstocks_agg_volumes") }}
GROUP BY 1, 2