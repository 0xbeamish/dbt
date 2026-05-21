{{
    config(
        materialized="incremental",
        unique_key=["date", "symbol"],
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
        tags=["ai_agent_enabled", "production"]
    )
}}

{{ stablecoin_metrics_by_currency("arbitrum") }}
