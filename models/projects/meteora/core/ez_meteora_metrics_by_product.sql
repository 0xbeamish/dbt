{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_product",
        tags=["ez_metrics"]
    )
}}

SELECT
    date,
    type as product,
    dau,
    volume, 
    tvl,
    fees
FROM {{ ref("fact_meteora_metrics") }}
