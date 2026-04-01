{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BACKED_FINANCE',
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with backed_data as (
    SELECT
        date
        , application_id AS bucket
        , SUM(dex_volumes) AS tokenized_shares_trading_volume
    FROM {{ ref("fact_xstocks_agg_volumes") }}
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['backed_data'], column_name='bucket') }}
)

SELECT
    date_spine.date
    , date_spine.bucket
    , backed_data.tokenized_shares_trading_volume
FROM date_spine
LEFT JOIN backed_data using (date, bucket)
