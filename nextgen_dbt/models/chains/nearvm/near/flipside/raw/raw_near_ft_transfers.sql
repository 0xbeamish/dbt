{{ config(
    alias="fact_ft_transfers",
    materialized="view",
    database="RAW",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# RAW layer: 1:1 view over Flipside NEAR_FLIPSIDE.CORE.FACT_TOKEN_TRANSFERS.
   Scope: NEP-141 FT transfers + native-wrapped NEAR transfers.
   Upstream has 25B+ rows; this is the primary FT source.

   AMOUNT_UNADJ is stringified bigint (raw integer in contract base units).
   Cast to NUMBER(38,0) via TRY_TO_NUMBER at Bronze — do NOT cast to FLOAT
   at RAW (yoctoNEAR = 10^-24; float precision would truncate below ~10^-9 NEAR).

   NEAR address normalization: all accounts are case-insensitive in-protocol and
   Flipside stores them lowercase. No lower() needed at RAW — validate at Bronze. #}

select
    block_timestamp::timestamp_ntz(9)        as block_timestamp,
    block_id::number(38,0)                   as block_id,
    tx_hash::varchar(16777216)               as tx_hash,
    receipt_id::varchar(16777216)            as receipt_id,
    rn::number(38,0)                         as rn,
    contract_address::varchar(16777216)      as contract_address,
    from_address::varchar(16777216)          as from_address,
    to_address::varchar(16777216)            as to_address,
    memo::varchar(16777216)                  as memo,
    amount_unadj::varchar(16777216)          as amount_unadj,
    transfer_type::varchar(16777216)         as transfer_type,
    transfer_action::varchar(16777216)       as transfer_action,
    receipt_succeeded::boolean               as receipt_succeeded,
    fact_token_transfers_id::varchar(32)     as fact_token_transfers_id,
    current_timestamp::timestamp_ntz         as ingested_at,
    current_timestamp::timestamp_ntz         as updated_at
from {{ source("NEAR_FLIPSIDE", "fact_token_transfers") }}
