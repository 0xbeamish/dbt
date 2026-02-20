{{
    config(
        snowflake_warehouse="ETHEREUM",
        materialized="table",
    )
}}

with validator_pubkeys as (
    select
        index
        , lower(pubkey) as pubkey
    from {{ source('ETHEREUM_FLIPSIDE_BEACON', 'fact_validators') }}
    where slot_number = (
        select max(slot_number)
        from {{ source('ETHEREUM_FLIPSIDE_BEACON', 'fact_validators') }}
    )
),

deposit_to_entity as (
    select distinct
        lower(pubkey) as pubkey
        , entity
    from {{ ref('fact_ethereum_staking_deposits') }}
),

validator_entities as (
    select
        vp.index
        , de.entity
    from validator_pubkeys vp
    inner join deposit_to_entity de
        on vp.pubkey = de.pubkey
),

slot_dates as (
    select
        slot_number
        , to_date(slot_timestamp) as date
    from {{ source('ETHEREUM_FLIPSIDE_BEACON', 'fact_blocks') }}
),

-- Pick only the latest balance-recording slot per day to avoid double-counting
-- when Flipside records balances at multiple slots per day
latest_slot_per_day as (
    select
        sd.date
        , max(vb.slot_number) as slot_number
    from {{ source('ETHEREUM_FLIPSIDE_BEACON', 'fact_validator_balances') }} vb
    inner join slot_dates sd
        on vb.slot_number = sd.slot_number
    group by sd.date
),

balances_with_entity as (
    select
        lsd.date
        , ve.entity
        , sum(vb.balance) as total_staked_eth
    from {{ source('ETHEREUM_FLIPSIDE_BEACON', 'fact_validator_balances') }} vb
    inner join latest_slot_per_day lsd
        on vb.slot_number = lsd.slot_number
    inner join validator_entities ve
        on vb.index = ve.index
    group by lsd.date, ve.entity
)

select
    date
    , entity
    , total_staked_eth
from balances_with_entity
