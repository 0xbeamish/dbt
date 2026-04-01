{{
    config(
        materialized="incremental",
        unique_key=["date", "symbol"],
        database="avalanche",
        schema="core",
        alias="ez_stablecoin_metrics_by_currency",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
        tags=["ai_agent_enabled", "production"]
    )
}}

{{stablecoin_metrics_by_currency("avalanche")}}
