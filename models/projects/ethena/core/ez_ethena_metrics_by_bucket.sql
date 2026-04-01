{{
    config(
        materialized='table',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics_by_bucket',
        tags=["ai_agent_enabled", "production"]
    )
}}

with ethena_data as (
    SELECT
        date
        , CASE
            WHEN LEFT(LOWER(name), 6) = 'ethena' THEN 'Ethena'
            ELSE name
        END AS bucket
        , SUM(balance_native) AS token_holdings
    FROM {{ ref("fact_usde_supply_by_holder") }}
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['ethena_data'], column_name='bucket') }}
)

SELECT
    date_spine.date
    , date_spine.bucket
    , ethena_data.token_holdings
FROM date_spine
LEFT JOIN ethena_data using (date, bucket)