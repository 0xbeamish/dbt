{{
    config(
        materialized="table",
        snowflake_warehouse="DFLOW",
        database="DFLOW",
        schema="core",
        alias="ez_metrics_by_category",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with dflow_data as (
    SELECT
        date,
        category,
        SUM(txns) AS txns,
        SUM(volume) AS volume,
        SUM(dau) AS dau
    FROM {{ ref('fact_dflow_metrics') }}
    GROUP BY 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['dflow_data'], column_name='category') }}
)

SELECT
    date_spine.date,
    date_spine.category,
    dflow_data.txns,
    dflow_data.volume,
    dflow_data.dau
FROM date_spine
LEFT JOIN dflow_data using (date, category)
