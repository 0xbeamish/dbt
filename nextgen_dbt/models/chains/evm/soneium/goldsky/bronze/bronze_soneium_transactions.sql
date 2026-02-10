{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_SONEIUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SONEIUM_SMALL', 'NEXTGEN_SONEIUM_XL')],
    database="BRONZE",
    schema="SONEIUM"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + L1 fee handling + row hashing
-- Soneium is an L2 (OP Stack), so we extract L1 fees and metadata
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion


with raw_transactions as (
    select * from {{ ref("raw_soneium_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Gets 1=1 or input date filter depending on incremental strategy and lookback_days
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id, -- surrogate key of chain and vm_type
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'soneium'
        and is_current = true
),

-- Apply conversions once for reuse in output columns, computed metrics, and hash
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
converted_transactions as (
    select
        -- Pass through raw columns
        rt.*,
        -- Convert numeric string fields (computed once, reused below)
        -- Value fields
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted,
        -- Gas fields
        {{ goldsky_hex_to_number('rt.receipt_gas_used', default_value=0) }} as gas_used_converted,
        {{ goldsky_hex_to_number('rt.gas', default_value=0) }} as gas_limit_converted,
        {{ goldsky_hex_to_number('rt.gas_price', default_value=none) }} as gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_effective_gas_price', default_value=none) }} as effective_gas_price_converted,
        -- EIP-1559 fields
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        -- EIP-4844 blob fields
        {{ goldsky_hex_to_number('rt.max_fee_per_blob_gas', default_value=none) }} as max_fee_per_blob_gas_converted,
        -- Transaction metadata
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted,
        -- L1 fee fields (L2 specific)
        {{ goldsky_hex_to_number('rt.receipt_l1_fee', default_value=none) }} as l1_fee_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_gas_used', default_value=none) }} as l1_gas_used_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_gas_price', default_value=none) }} as l1_gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_fee_scalar', default_value=none) }} as l1_fee_scalar_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_blob_base_fee', default_value=none) }} as l1_blob_base_fee_converted
    from raw_transactions rt
)

select
    -- Schema alignment: Map Goldsky columns to standardized schema
    ct.block_number::number(38,0) as block_number,
    ct.block_timestamp::timestamp_ntz as block_timestamp,
    ct.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    lower(ct.transaction_hash)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
    -- Address normalization: lowercase all address columns
    lower(ct.from_address)::varchar(16777216) as from_address,
    lower(ct.to_address)::varchar(16777216) as to_address,
    -- Extract function signature from input (first 4 bytes = 0x + 8 hex chars)
    case
        when length(ct.input) >= 10 then substring(ct.input, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    -- Value conversions: uses pre-converted value (single source of truth)
    (ct.value_converted::float / 1e18)::float as value,
    -- value_precise_raw: Keep as numeric string in Wei (matches Ethereum format)
    coalesce(ct.value_converted::varchar, '0') as value_precise_raw,  -- VARCHAR: Numeric string representation in Wei
    -- value_precise: Convert Wei to native token units (human-readable, but keep as numeric string)
    coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,  -- VARCHAR: Numeric string representation in native token units
    -- Transaction fee computation: gas_used * effective_gas_price (in Wei)
    -- Uses pre-converted values (single source of truth)
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18)::float as tx_fee,
    (ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar(16777216) as tx_fee_precise,
    -- Transaction success: receipt_status = '1' means success
    {{ get_tx_success_status('ct.receipt_status') }} as tx_succeeded,
    -- Transaction type: uses pre-converted value
    ct.tx_type_converted::number(38,0) as tx_type,
    ct.nonce_converted::number(38,0) as nonce,
    ct.transaction_index::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    -- Gas price: uses pre-converted value
    ct.gas_price_converted::float as gas_price,
    -- Effective gas price: use receipt_effective_gas_price if available, otherwise gas_price
    coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::float as effective_gas_price,
    ct.gas_used_converted::number(38,0) as gas_used,
    ct.gas_limit_converted::number(38,0) as gas_limit,
    -- Compute cumulative_gas_used using window function
    sum(ct.gas_used_converted) over (
        partition by ct.block_number
        order by ct.transaction_index
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- EIP-4844 blob fields
    ct.blob_versioned_hashes::variant as blob_versioned_hashes,
    ct.max_fee_per_blob_gas_converted::float as max_fee_per_blob_gas,
    null::varchar(16777216) as blob_gas_used,  -- Not provided by Goldsky
    null::float as blob_gas_price,  -- Not provided by Goldsky
    -- Signature fields: Not provided by Goldsky
    null::number(38,0) as y_parity,
    null::variant as access_list,
    null::variant as authorization_list,
    null::varchar(16777216) as r,
    null::varchar(16777216) as s,
    null::number(38,0) as v,
    null::float as fallback_price,  -- Regular transactions don't have fallback price (genesis only)
    -- L2 ARCHITECTURE: Extract L1 fee for Soneium (L2 chain - OP Stack)
    ct.l1_fee_converted::float as l1_fee,
    -- L1 transaction metadata: Package all L1-related fields into JSON VARIANT
    -- Uses pre-converted values for consistency
    -- NOTE: Some fields below (receipt_l1_blob_base_fee_scalar, receipt_l1_block_number,
    -- receipt_l1_base_fee_scalar, gateway_fee) are already cast to number(38,0) in the RAW layer
    -- because Goldsky provides them as integers, not hex strings. fee_currency and
    -- gateway_fee_recipient are address strings and don't need numeric conversion.
    object_construct(
        'l1_gas_used', ct.l1_gas_used_converted,
        'l1_gas_price', ct.l1_gas_price_converted,
        'l1_fee_scalar', ct.l1_fee_scalar_converted,
        'l1_blob_base_fee', ct.l1_blob_base_fee_converted,
        'l1_blob_base_fee_scalar', ct.receipt_l1_blob_base_fee_scalar,  -- Already number(38,0) in RAW
        'l1_block_number', ct.receipt_l1_block_number,  -- Already number(38,0) in RAW
        'l1_base_fee_scalar', ct.receipt_l1_base_fee_scalar,  -- Already number(38,0) in RAW
        'gateway_fee', ct.gateway_fee,  -- Already number(38,0) in RAW
        'fee_currency', ct.fee_currency,  -- Address string, no conversion needed
        'gateway_fee_recipient', ct.gateway_fee_recipient  -- Address string, no conversion needed
    )::variant as l1_transaction_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Uses pre-converted values to guarantee consistency with output columns
    -- Excluded: Immutable blockchain data (block/tx identifiers, timestamps, nonce, tx_type, tx_succeeded, signatures), metadata
    -- Included: Mutable content (addresses, value, input_data, gas fields, fees, EIP-1559 params, EIP-4844, L1 fields)
    -- NOTE: Uses normalize_numeric_for_hash for FLOAT columns to prevent spurious hash changes
    -- from floating-point precision issues. See: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md
    md5(concat_ws('|',
        coalesce(lower(ct.from_address), ''),
        coalesce(lower(ct.to_address), ''),
        coalesce(ct.value_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.input, ''),
        coalesce(ct.gas_used_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.gas_limit_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        {{ normalize_numeric_for_hash('ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted) / 1e18', precision=18) }},  -- tx_fee (FLOAT division)
        coalesce((ct.gas_used_converted * coalesce(ct.effective_gas_price_converted, ct.gas_price_converted))::varchar, ''),  -- tx_fee_precise (NUMBER - integer)
        coalesce(ct.gas_price_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number (Wei - integer)
        coalesce(coalesce(ct.effective_gas_price_converted, ct.gas_price_converted)::varchar, ''),  -- NUMBER (Wei - integer)
        coalesce(ct.max_fee_per_gas_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number (Wei - integer)
        coalesce(ct.max_priority_fee_per_gas_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number (Wei - integer)
        coalesce(ct.max_fee_per_blob_gas_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number (Wei - integer)
        coalesce(ct.blob_versioned_hashes::varchar, ''),
        coalesce(ct.l1_fee_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number (Wei - integer)
        coalesce(ct.l1_gas_used_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.l1_gas_price_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.l1_fee_scalar_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.l1_blob_base_fee_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.receipt_l1_blob_base_fee_scalar::varchar, ''),  -- Already number(38,0) in RAW
        coalesce(ct.receipt_l1_block_number::varchar, ''),  -- Already number(38,0) in RAW
        coalesce(ct.receipt_l1_base_fee_scalar::varchar, ''),  -- Already number(38,0) in RAW
        coalesce(ct.gateway_fee::varchar, ''),  -- Already number(38,0) in RAW
        coalesce(ct.fee_currency, ''),  -- Address string
        coalesce(ct.gateway_fee_recipient, '')  -- Address string
    )) as source_row_hash
-- Reference: goldsky/raw/raw_soneium_transactions.sql
-- Date-based incremental filter applied on source (raw_transactions CTE) for performance
-- Hash-based filter below handles change detection
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
