{{
    config(
        materialized="table",
        snowflake_warehouse="ETHEREUM",
    )
}}

with deposit_events as (
    select
        lower(origin_from_address) as origin_from_address
        , lower(origin_to_address) as origin_to_address
        , lower(decoded_log:pubkey::string) as pubkey
        , lower(decoded_log:withdrawal_credentials::string) as withdrawal_credentials
        , decoded_log:amount::string as amount_raw
        , block_timestamp
        , tx_hash
    from {{ source("ETHEREUM_FLIPSIDE", "ez_decoded_event_logs") }}
    where contract_address = '0x00000000219ab540356cbb839cbe05303d7705fa'
        and event_name = 'DepositEvent'
),

-- Deduplicate to one trace depositor per tx to avoid fan-out
-- when a single tx calls the deposit contract from multiple from_addresses
trace_depositors as (
    select
        tx_hash
        , lower(from_address) as trace_depositor
    from {{ source("ETHEREUM_FLIPSIDE", "fact_traces") }}
    where lower(to_address) = '0x00000000219ab540356cbb839cbe05303d7705fa'
        and type = 'CALL'
    qualify row_number() over (partition by tx_hash order by trace_index asc) = 1
),

deposits_with_trace as (
    select
        d.origin_from_address
        , d.origin_to_address
        , case
            when td.trace_depositor = '0xca11bde05977b3631167028862be2a173976ca11'
                then d.origin_from_address
            else coalesce(td.trace_depositor, d.origin_to_address)
        end as depositor_address
        , d.pubkey
        , d.withdrawal_credentials
        , d.amount_raw
        , d.block_timestamp
        , d.tx_hash
    from deposit_events d
    left join trace_depositors td
        on d.tx_hash = td.tx_hash
),

staking_entities as (
    select
        lower(depositor_address) as depositor_address
        , entity
    from {{ ref("fact_ethereum_staking_entities") }}
),

artemis_labels as (
    select
        lower(address) as address
        , friendly_name as entity
    from {{ ref("dim_all_addresses_labeled_gold") }}
    where chain = 'ethereum'
)

select
    d.depositor_address
    , coalesce(e.entity, al.entity, 'Unknown') as entity
    , d.pubkey
    , d.withdrawal_credentials
    , d.amount_raw
    , d.block_timestamp
    , d.tx_hash
from deposits_with_trace d
left join staking_entities e
    on d.depositor_address = e.depositor_address
left join artemis_labels al
    on d.depositor_address = al.address
