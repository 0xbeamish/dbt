{{ config(
    alias="fact_native_transfers",
    materialized="view",
    database="RAW",
    schema="NEAR",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="near"
) }}

{# RAW layer: Filtered view over Flipside NEAR_FLIPSIDE.CORE.EZ_ACTIONS.
   Scope: ACTION_NAME='Transfer' — native NEAR transfers extracted from
   receipt actions. Upstream is 22B+ rows; narrowing at RAW by ACTION_NAME
   keeps RAW view footprint proportional to the native-transfer subset.

   IMPORTANT: we do NOT filter TRANSFER_ACTION='Deposit' at RAW — that gate
   belongs at Bronze (per approved decision). RAW preserves everything in the
   Transfer action-space so downstream consumers can decide scope.

   ACTION_DATA is OBJECT; extract deposit (yoctoNEAR string) at Bronze. #}

select
    block_timestamp::timestamp_ntz(9)     as block_timestamp,
    block_id::number(38,0)                as block_id,
    tx_hash::varchar(16777216)            as tx_hash,
    tx_receiver::varchar(16777216)        as tx_receiver,
    tx_signer::varchar(16777216)          as tx_signer,
    tx_succeeded::boolean                 as tx_succeeded,
    tx_gas_used::number(38,0)             as tx_gas_used,
    tx_fee::number(38,0)                  as tx_fee,
    receipt_id::varchar(16777216)         as receipt_id,
    receipt_predecessor_id::varchar(16777216) as receipt_predecessor_id,
    receipt_receiver_id::varchar(16777216)    as receipt_receiver_id,
    receipt_signer_id::varchar(16777216)      as receipt_signer_id,
    receipt_succeeded::boolean            as receipt_succeeded,
    receipt_gas_burnt::number(38,0)       as receipt_gas_burnt,
    action_index::number(38,0)            as action_index,
    is_delegated::boolean                 as is_delegated,
    action_name::varchar(16777216)        as action_name,
    action_data::variant                  as action_data,
    action_gas_price::number(38,0)        as action_gas_price,
    actions_id::varchar(32)               as actions_id,
    current_timestamp::timestamp_ntz      as ingested_at,
    current_timestamp::timestamp_ntz      as updated_at
from {{ source("NEAR_FLIPSIDE", "ez_actions") }}
where action_name = 'Transfer'
