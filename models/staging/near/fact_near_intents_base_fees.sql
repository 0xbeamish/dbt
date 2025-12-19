{{
    config(
        materialized="table",
        snowflake_warehouse="NEAR",
    )
}}

select
    date(block_timestamp) as date
    , sum(fee_amount_usd) as fee_usd
from {{ source("NEAR_FLIPSIDE_INTENTS", "ez_fees") }}
group by date
