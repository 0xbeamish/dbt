{{
    config(
        materialized="table",
        snowflake_warehouse="APTOS_TVL_WH",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
Aptin Finance metrics by chain
- Currently only deployed on Aptos
*/

with aptin_data as (
    SELECT
        date,
        'aptos' AS chain,
        tvl
    FROM {{ ref('fact_aptin_tvl') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['aptin_data'],
        column_name='chain'
    ) }}
)

SELECT
    date_spine.date,
    'aptin' AS artemis_id,
    date_spine.chain,
    aptin_data.tvl
FROM date_spine
LEFT JOIN aptin_data using (date, chain)
