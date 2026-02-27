{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_CELO_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_CELO_SMALL', 'NEXTGEN_CELO_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="CELO",
    group="celo"
) }}

-- Bronze layer: Provider normalization (Goldsky) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Goldsky provides values as hex/decimal strings in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
-- Celo-specific fee delegation fields → additional_chain_metadata:chain_specific_fees domain
-- Celo is an L1-like chain: no l1_settlement_data domain


with raw_transactions as (
    select * from {{ ref("raw_celo_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'celo'
        and is_current = true
),

-- Apply conversions once for reuse in output columns, computed metrics, and hash
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
converted_transactions as (
    select
        rt.*,
        -- Value
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted,
        -- Gas fields
        {{ goldsky_hex_to_number('rt.receipt_gas_used', default_value=0) }} as gas_used_converted,
        {{ goldsky_hex_to_number('rt.gas', default_value=0) }} as gas_limit_converted,
        {{ goldsky_hex_to_number('rt.gas_price', default_value=none) }} as gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_effective_gas_price', default_value=none) }} as effective_gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_cumulative_gas_used', default_value=0) }} as cumulative_gas_used_converted,
        -- EIP-1559 fields
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        -- Transaction metadata
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted,
        -- Celo-specific fee delegation fields
        {{ goldsky_hex_to_number('rt.gateway_fee', default_value=none) }} as gateway_fee_converted
    from raw_transactions rt
)

select
    -- Core transaction fields
    ct.block_number::number(38,0) as block_number,
    ct.block_timestamp::timestamp_ntz as block_timestamp,
    ct.block_timestamp::date as block_date,
    lower(ct.transaction_hash)::varchar(16777216) as transaction_hash,
    lower(ct.from_address)::varchar(16777216) as from_address,
    lower(ct.to_address)::varchar(16777216) as to_address,
    case
        when length(ct.input) >= 10 then substring(ct.input, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    -- Value conversions
    (ct.value_converted::float / 1e18)::float as value,
    coalesce(ct.value_converted::varchar, '0') as value_precise_raw,
    coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,
    -- Transaction fee: gas_used * effective_gas_price (in Wei) / 1e18
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18)::float as tx_fee,
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar(16777216) as tx_fee_precise,
    {{ get_tx_success_status('ct.receipt_status') }} as tx_succeeded,
    ct.tx_type_converted::number(38,0) as tx_type,
    ct.nonce_converted::number(38,0) as nonce,
    ct.transaction_index::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    -- Gas fields
    ct.gas_price_converted::float as gas_price,
    coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::float as effective_gas_price,
    ct.gas_used_converted::number(38,0) as gas_used,
    ct.gas_limit_converted::number(38,0) as gas_limit,
    ct.cumulative_gas_used_converted::number(38,0) as cumulative_gas_used,
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- receipt_contract_address: Not in Celo parquet (Snowflake-verified). Omitted per convention; no NULL-padding in Bronze.
    -- Source unique ID
    ct.id::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- chain_specific_fees: Celo fee delegation fields
    -- gateway_fee_recipient: Not in Celo parquet (Snowflake-verified) — omitted, not NULL-padded
    -- blobs: No blob fields in Celo parquet — omitted, not NULL-padded
    object_construct_keep_null(
        'chain_specific_fees', object_construct_keep_null(
            'gateway_fee', ct.gateway_fee_converted,
            'fee_currency', lower(ct.fee_currency)
        )
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    --
    -- EXCLUDED (immutable blockchain data - never changes once transaction is confirmed):
    --   - block_number, block_timestamp, block_date (immutable)
    --   - transaction_hash (unique key)
    --   - transaction_index (immutable - position in block)
    --   - tx_succeeded (immutable - transaction success status)
    --   - nonce (immutable - once transaction is confirmed, nonce is fixed)
    --   - tx_type (immutable - transaction type doesn't change once confirmed)
    --   - origin_function_signature (immutable - derived from input data)
    --
    -- EXCLUDED (metadata/tracking/computed columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - value, value_precise (computed/derived from value_precise_raw)
    --   - cumulative_gas_used (from receipt_cumulative_gas_used)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - from_address, to_address (addresses - could be corrected)
    --   - value_converted (source of truth for value - could be corrected)
    --   - input (transaction input data - could be corrected)
    --   - gas_used, gas_limit (gas calculations - could be corrected)
    --   - tx_fee, tx_fee_precise (fee calculations - could be corrected)
    --   - gas_price, effective_gas_price (gas pricing - could be corrected)
    --   - max_fee_per_gas, max_priority_fee_per_gas (EIP-1559 - could be corrected)
    --   - receipt_contract_address (contract creation address - could be corrected)
    --   - gateway_fee, gateway_fee_recipient, fee_currency (Celo-specific - could be corrected)
    --
    -- Best Practice: Hash only fields that CAN change and represent actual transaction content.
    -- NOTE: Uses normalize_numeric_for_hash for FLOAT columns to prevent spurious hash changes
    -- from floating-point precision issues. See: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md
    md5(concat_ws('|',
        coalesce(lower(ct.from_address), ''),
        coalesce(lower(ct.to_address), ''),
        coalesce(ct.value_converted::varchar, ''),
        coalesce(ct.input, ''),
        coalesce(ct.gas_used_converted::varchar, ''),
        coalesce(ct.gas_limit_converted::varchar, ''),
        {{ normalize_numeric_for_hash('ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18', precision=18) }},
        coalesce((ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar, ''),
        coalesce(ct.gas_price_converted::varchar, ''),
        coalesce(coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::varchar, ''),
        coalesce(ct.max_fee_per_gas_converted::varchar, ''),
        coalesce(ct.max_priority_fee_per_gas_converted::varchar, ''),
        -- receipt_contract_address: phantom (not in parquet), omitted from hash
        -- gateway_fee_recipient: phantom (not in parquet), omitted from hash
        coalesce(ct.gateway_fee_converted::varchar, ''),
        coalesce(lower(ct.fee_currency), '')
    )) as source_row_hash
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
