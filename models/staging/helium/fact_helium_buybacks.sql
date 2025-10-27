{{ config(
    materialized="incremental", 
    snowflake_warehouse="HELIUM",
    incremental_strategy="merge",
    unique_key='date'
) }}

with buyback_transactions as (
   select
        transaction_hash
        , block_timestamp
        , event_index
        , contract_address
        , from_address
        , to_address
        , amount_native
        , amount
        , price
    from {{ ref('fact_solana_token_transfers') }}
    where lower(to_address) = lower('buyzuS9fLSBqkmNCHbmQP4SB72zSfAzPb3Cr9iFRhtM')
    and lower(contract_address) = lower('hntyVP6YFm1Hg25TN9WGLqM12b8TQmcknKrdu1oxWux')
    and block_timestamp >= '2025-10-21'
    {% if is_incremental() %}
        and block_timestamp >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
select
    block_timestamp::date as date
    , sum(amount) as buybacks
    , sum(amount_native) as buybacks_native
from buyback_transactions
group by block_timestamp::date
