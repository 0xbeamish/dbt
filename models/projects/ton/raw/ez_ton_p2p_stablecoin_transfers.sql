{{
    config(
        materialized="view",
        snowflake_warehouse="TON",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select * 
from {{ref("fact_ton_p2p_stablecoin_transfers")}}