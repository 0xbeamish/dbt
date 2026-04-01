{{
    config(
        snowflake_warehouse="FELIX",
        database="FELIX",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

SELECT
    date
    , artemis_id
    , 'hyperevm' AS chain
    , perp_dau
    , perp_txns
    , perp_fees
    , revenue
    , perp_volume
    , open_interest
    , tvl
FROM {{ ref("ez_felix_metrics") }}

