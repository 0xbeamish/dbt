{{
    config(
        materialized="table",
        snowflake_warehouse="TITAN",
        database="TITAN",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}


WITH titan_data AS (
    SELECT
        date,
        token,
        SUM(txns) AS txns,
        SUM(volume) AS volume,
        SUM(dau) AS dau
    FROM {{ ref('fact_titan_metrics') }}
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['titan_data'], column_name='token') }}
)

SELECT
    date_spine.date,
    date_spine.token,
    titan_data.txns,
    titan_data.volume,
    titan_data.dau
FROM date_spine
LEFT JOIN titan_data
    ON date_spine.date = titan_data.date
    AND date_spine.token = titan_data.token
WHERE {{ filter_null_metrics(['titan_data']) }}
ORDER BY date_spine.date, titan_data.volume DESC

