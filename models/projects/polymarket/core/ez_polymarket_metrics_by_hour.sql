{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="polymarket",
        schema="core",
        alias="ez_metrics_by_hour",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

SELECT
    date,
    hour,
    spot_volume,
    spot_txns
FROM {{ ref("fact_polymarket_volume_by_hour") }}
