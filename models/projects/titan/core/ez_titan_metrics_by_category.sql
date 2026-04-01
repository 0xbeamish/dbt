{{
    config(
        materialized="table",
        snowflake_warehouse="TITAN",
        database="TITAN",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with titan_data as (
    SELECT
        date,
        category,
        SUM(txns) AS txns,
        SUM(volume) AS volume,
        SUM(dau) AS dau
    FROM {{ ref('fact_titan_metrics') }}
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['titan_data'], column_name='category') }}
)

SELECT
    date_spine.date,
    date_spine.category,
    titan_data.txns,
    titan_data.volume,
    titan_data.dau
FROM date_spine
LEFT JOIN titan_data using (date, category)
