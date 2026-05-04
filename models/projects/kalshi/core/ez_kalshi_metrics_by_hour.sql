{{
    config(
        materialized="table",
        snowflake_warehouse="KALSHI",
        database="kalshi",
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
FROM {{ ref("fact_kalshi_volume_by_hour") }}
