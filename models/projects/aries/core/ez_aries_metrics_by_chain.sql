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
Aries Markets metrics by chain
- Currently only deployed on Aptos
*/

with aries_data as (
    SELECT
        date,
        'aptos' AS chain,
        tvl
    FROM {{ ref('fact_aries_tvl') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=['aries_data'],
        column_name='chain'
    ) }}
)

SELECT
    date_spine.date,
    'aries' AS artemis_id,
    date_spine.chain,
    aries_data.tvl
FROM date_spine
LEFT JOIN aries_data using (date, chain)
