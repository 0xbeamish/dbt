{{ config(
    materialized="table",
    snowflake_warehouse="MEDIUM",
    schema='EZ_METRICS_BY_DIMENSION',
    database='RESULTS',
    group="ez_metrics",
    tags=["ai_agent_enabled", "ez_metrics", "production"]
) }}

SELECT
    date,
    'tulip' as artemis_id,
    'solana' as chain,
    tvl
FROM {{ ref('ez_tulip_metrics') }}
WHERE date < TO_DATE(SYSDATE())
