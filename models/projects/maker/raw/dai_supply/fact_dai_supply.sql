{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}



SELECT date, SUM(dai_supply) as outstanding_supply FROM {{ ref('fact_dai_supply_by_chain') }}
GROUP BY 1