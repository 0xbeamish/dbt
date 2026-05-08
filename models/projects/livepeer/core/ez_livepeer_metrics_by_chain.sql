{{
    config(
        materialized="table",
        snowflake_warehouse="LIVEPEER",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH livepeer_revenue AS (
    SELECT
        date,
        chain,
        fees
    FROM {{ ref("fact_livepeer_revenue") }}
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['livepeer_revenue'], column_name='chain') }}
)

SELECT
    date_spine.date,
    date_spine.chain,
    'livepeer' AS artemis_id,
    livepeer_revenue.fees

FROM date_spine
LEFT JOIN livepeer_revenue USING (date, chain)
