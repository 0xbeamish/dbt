{{
    config(
        materialized="incremental",
        unique_key=['tx_hash', 'event_index'],
        snowflake_warehouse="APTOS"
    )
}}

SELECT
    e.block_timestamp
    , e.tx_hash
    , e.event_index
    , e.event_address
    , e.account_address
    , e.version
    , e.event_data:rewards_amount::NUMERIC AS reward_amount
FROM {{ source('APTOS_FLIPSIDE', 'fact_events') }} e
WHERE event_type in ('0x1::stake::DistributeRewardsEvent', '0x1::stake::DistributeRewards')
{% if is_incremental() %}
    and block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
{% endif %}
