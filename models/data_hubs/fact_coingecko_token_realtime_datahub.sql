{{ config(materialized="table", snowflake_warehouse="X_SMALL", tags=["ai_agent_enabled", "production"]) }}
select *
from {{ ref("fact_coingecko_token_realtime_data") }}
WHERE
    token_total_supply < 1e20
