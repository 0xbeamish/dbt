{{
    config(
        materialized="table",
        snowflake_warehouse="NEAR",
    )
}}

with near_intents_volume as (
    select
        block_timestamp
        , tx_hash
        , token_id
        , amount_adj
        , amount_usd
        -- normalize the referral
        , case
            -- e.g. 1click-swapkit -> swapkit
            when referral ilike '1click-%' then split_part(referral, '-', 2)    
            when referral is not null and referral <> '' then referral
            else 'direct'
        end as referral_normalized
    from {{ source("NEAR_FLIPSIDE_INTENTS", "ez_transactions") }}
    where 1=1
      and log_event = 'mt_transfer'
      and amount_usd < 1000000000
)
, near_intents_volume_by_referral as (
    select
        date(block_timestamp) as date
        , referral_normalized as referral
        , sum(amount_usd) as volume_usd
    from near_intents_volume
    group by date, referral
)
select 
    date
    , referral
    , volume_usd 
from near_intents_volume_by_referral