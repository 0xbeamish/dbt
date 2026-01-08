{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
        database="PUMPFUN",
        schema="core",
        alias="ez_metrics_by_bucket",
        tags=["ez_metrics"]
    )
}}


SELECT
  date,
  bucket,
  token_count
FROM {{ ref("fact_pumpfun_metrics_by_bucket") }}
