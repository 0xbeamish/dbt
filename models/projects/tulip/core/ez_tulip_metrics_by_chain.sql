{{ config(
    materialized="table",
    snowflake_warehouse="MEDIUM",
    schema="core",
    alias="ez_metrics_by_chain",
    database="tulip",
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
