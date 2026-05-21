{{
    config(
        materialized="table",
        snowflake_warehouse="POLYMARKET",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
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
