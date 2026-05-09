{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="BRONZE",
    schema="APTOS"
) }}

{# Bronze layer: Normalize Flipside Aptos transactions to movevm gold schema
   - VERSION → transaction_index (Aptos global tx sequence)
   - SENDER lowercased at Bronze (hex, safe)
   - tx_fee_raw = GAS_UNIT_PRICE * GAS_USED (octas, raw integer)
   - tx_fee   = tx_fee_raw / pow(10, 8) (APT has 8 decimals)
   - PAYLOAD, CHANGES, EVENTS (duplicative with FACT_CHANGES/FACT_EVENTS) packed into metadata
#}

with raw_txs as (
    select * from {{ ref("raw_aptos_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'aptos'
        and is_current = true
)

select
    rt.block_number::number(38,0) as block_number,
    rt.block_timestamp::timestamp_ntz as block_timestamp,
    rt.block_timestamp::date as block_date,
    rt.tx_hash::varchar as transaction_hash,
    rt.version::number(38,0) as transaction_index,
    lower(rt.sender)::varchar as sender,
    rt.gas_used::number(38,0) as gas_used,
    rt.gas_unit_price::number(38,0) as gas_unit_price,
    (coalesce(rt.gas_unit_price, 0) * coalesce(rt.gas_used, 0) / pow(10, 8))::float as tx_fee,
    (coalesce(rt.gas_unit_price, 0) * coalesce(rt.gas_used, 0))::varchar as tx_fee_raw,
    rt.success::boolean as tx_succeeded,
    rt.tx_type::varchar as tx_type,
    rt.payload_function::varchar as payload_function,
    rt.vm_status::varchar as vm_status,
    object_construct(
        'max_gas_amount', rt.max_gas_amount,
        'expiration_timestamp_secs', rt.expiration_timestamp_secs,
        'signature', rt.signature,
        'payload', rt.payload,
        'state_change_hash', rt.state_change_hash,
        'accumulator_root_hash', rt.accumulator_root_hash,
        'event_root_hash', rt.event_root_hash,
        'fact_transactions_id', rt.fact_transactions_id,
        'modified_timestamp', rt.modified_timestamp
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'flipside'::varchar as source_system,
    rt.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(rt.tx_hash, '') || '|' ||
        coalesce(rt.version::varchar, '') || '|' ||
        coalesce(rt.gas_used::varchar, '') || '|' ||
        coalesce(rt.gas_unit_price::varchar, '') || '|' ||
        coalesce(rt.success::varchar, '') || '|' ||
        coalesce(rt.vm_status, '')
    )::varchar as source_row_hash
from raw_txs rt
cross join chain_assignment ca
