{{
    config(
        snowflake_warehouse="KINETIQ",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        tags=["ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

SELECT
    date
    , artemis_id
    , 'hyperevm' AS chain
    , price
    , market_cap
    , fdmc
    , token_volume
    , tvl
    , tvl_native
    , lst_tvl
    , dau
    , txs
    , revenue
    , yield_generated
    , perp_dau
    , perp_txns
    , perp_fees
    , perp_volume
    , open_interest
    , vault_tvl
FROM {{ ref("ez_kinetiq_metrics") }}

