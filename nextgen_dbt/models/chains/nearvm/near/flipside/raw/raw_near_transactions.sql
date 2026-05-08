{{ config(
    alias="fact_transactions",
    materialized="view",
    database="RAW",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# RAW layer: 1:1 view over Flipside NEAR_FLIPSIDE.CORE.FACT_TRANSACTIONS.
   TRANSACTION_FEE is NUMBER(38,0) yoctoNEAR (10^-24 NEAR). Preserve precision
   through RAW — decimal adjust at Gold. #}

select
    block_timestamp::timestamp_ntz(9)  as block_timestamp,
    block_id::number(38,0)             as block_id,
    tx_hash::varchar(16777216)         as tx_hash,
    tx_signer::varchar(16777216)       as tx_signer,
    tx_receiver::varchar(16777216)     as tx_receiver,
    nonce::number(38,0)                as nonce,
    signature::varchar(16777216)       as signature,
    gas_used::number(38,0)             as gas_used,
    attached_gas::number(38,0)         as attached_gas,
    transaction_fee::number(38,0)      as transaction_fee,
    tx_succeeded::boolean              as tx_succeeded,
    tx::variant                        as tx,
    fact_transactions_id::varchar(32)  as fact_transactions_id,
    current_timestamp::timestamp_ntz   as ingested_at,
    current_timestamp::timestamp_ntz   as updated_at
from {{ source("NEAR_FLIPSIDE", "fact_transactions") }}
