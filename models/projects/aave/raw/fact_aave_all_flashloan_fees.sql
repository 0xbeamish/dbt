{{
    config(
        materialized="view",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_aave_all_flashloan_fees",
    )
}}

with base as (
        SELECT * FROM {{ref("fact_aave_v3_arbitrum_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_avalanche_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_avalanche_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_base_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_ethereum_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_ethereum_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_optimism_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_polygon_flashloan_fees")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v3_polygon_flashloan_fees")}}
)

select
    date
    , chain
    , protocol
    , flashloan_token as token_address
    , amount_nominal as amount_native
    , amount_usd as amount
from base
