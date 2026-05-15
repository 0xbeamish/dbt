{{ config(materialized="incremental", unique_key=["date_granularity", "symbol", "chain"], snowflake_warehouse="STABLECOIN_DAILY", tags=["ai_agent_enabled"]) }}

{{ stablecoin_breakdown(["symbol", "chain"]) }}
