{{
    config(
        materialized="view",
        snowflake_warehouse="ARBITRUM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    *
from {{ref("fact_arbitrum_stablecoin_transfers")}}