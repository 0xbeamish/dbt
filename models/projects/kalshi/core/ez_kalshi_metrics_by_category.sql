{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
        database="KALSHI",
        schema="core",
        alias="ez_metrics_by_category",
        tags=["ez_metrics"]
    )
}}

SELECT
  date,
  category,
  spot_volume,
  open_interest,
  contracts_traded,
  spot_txns,
  active_markets
FROM {{ ref("fact_kalshi_metrics_by_category") }}