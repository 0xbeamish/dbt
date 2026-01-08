{{
    config(
        materialized="table",
        snowflake_warehouse="BONK",
        database="BONK",
        schema="core",
        alias="ez_metrics_by_bucket",
        tags=["ez_metrics"]
    )
}}

SELECT
  date,
  bucket,
  token_count
FROM {{ ref("fact_bonk_metrics_by_bucket") }}
