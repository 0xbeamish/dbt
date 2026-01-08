{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
        database="METEORA",
        schema="core",
        alias="ez_metrics_by_token_type",
        tags=["ez_metrics"],
    )
}}

SELECT 
    date,
    token_type,
    volume
FROM {{ ref("fact_meteora_metrics_by_token_type") }}
