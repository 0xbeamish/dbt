{{ config(
    alias="fact_receipts",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="LINEA",
    group="linea"
) }}

-- Bronze layer: Normalize raw receipts + hex conversion + row hashing
-- Linea receipt data is delivered separately from transactions (Goldsky pipeline split)
-- Bronze receipts are joined with bronze_transactions in silver_linea_transactions
-- to produce the full standardized transaction schema
--
-- Goldsky provides values as hex/decimal strings in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
--
-- NOTE: No block_timestamp — incremental uses NOT IN filter (receipts are immutable)


with raw_receipts as (
    select * from {{ ref("raw_linea_receipts") }}
    {% if is_incremental() %}
    where transaction_hash not in (select transaction_hash from {{ this }})
    {% endif %}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'linea'
        and is_current = true
),

converted_receipts as (
    select
        rr.*,
        {{ goldsky_hex_to_number('rr.gas_used', default_value=0) }} as gas_used_converted,
        {{ goldsky_hex_to_number('rr.effective_gas_price', default_value=none) }} as effective_gas_price_converted
    from raw_receipts rr
)

select
    lower(cr.transaction_hash)::varchar(16777216) as transaction_hash,
    cr.gas_used_converted::number(38,0) as gas_used,
    cr.effective_gas_price_converted::float as effective_gas_price,
    lower(cr.contract_address)::varchar(16777216) as receipt_contract_address,
    cr.id::varchar(16777216) as source_unique_id,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    md5(concat_ws('|',
        coalesce(cr.gas_used_converted::varchar, ''),
        coalesce(cr.effective_gas_price_converted::varchar, ''),
        coalesce(lower(cr.contract_address), '')
    )) as source_row_hash
from converted_receipts cr
cross join chain_assignment c
