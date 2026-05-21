{{
    config(
        materialized="view",
        snowflake_warehouse="TRON",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

select
    date
    , chain
    , address
    , contract_address
    , symbol
    , stablecoin_supply_native
    , stablecoin_supply
    , unique_id
from {{ ref("fact_tron_stablecoin_balances") }}