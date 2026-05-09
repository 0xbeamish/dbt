{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="version",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["version", "ingested_at"],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="RAW",
    schema="APTOS"
) }}

{# RAW layer: Extract all columns AS-IS from APTOS_FLIPSIDE.CORE.FACT_TRANSACTIONS
   - Type casting only — BLOCK_NUMBER is VARIANT at source, cast to NUMBER
   - VERSION is the global tx sequence (true PK)
   - TX_TYPE: user_transaction | block_metadata_transaction | state_checkpoint_transaction | genesis_transaction | validator_transaction
   - Fee = GAS_UNIT_PRICE * GAS_USED (in octas, 10^8 APT) — leave decomposed at RAW, Bronze computes tx_fee
   - Filter BLOCK_TIMESTAMP >= '2022-10-01' (epoch-0 sentinels)
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,  -- VARIANT at source; cast to NUMBER here
        block_timestamp::timestamp_ntz as block_timestamp,
        version::number(38,0) as version,
        tx_hash::varchar as tx_hash,
        success::boolean as success,
        tx_type::varchar as tx_type,
        sender::varchar as sender,
        signature::varchar as signature,
        payload::variant as payload,
        payload_function::varchar as payload_function,
        changes::variant as changes,
        events::variant as events,
        gas_unit_price::number(38,0) as gas_unit_price,
        gas_used::number(38,0) as gas_used,
        max_gas_amount::number(38,0) as max_gas_amount,
        expiration_timestamp_secs::number(38,0) as expiration_timestamp_secs,
        vm_status::varchar as vm_status,
        state_change_hash::varchar as state_change_hash,
        accumulator_root_hash::varchar as accumulator_root_hash,
        event_root_hash::varchar as event_root_hash,
        fact_transactions_id::varchar as fact_transactions_id,
        inserted_timestamp::timestamp_ntz as inserted_timestamp,
        modified_timestamp::timestamp_ntz as modified_timestamp,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("APTOS_FLIPSIDE", "FACT_TRANSACTIONS") }}
    where block_timestamp >= '2022-10-01'
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
