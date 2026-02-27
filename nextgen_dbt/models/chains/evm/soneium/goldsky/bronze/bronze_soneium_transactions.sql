{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_SONEIUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SONEIUM_SMALL', 'NEXTGEN_SONEIUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="SONEIUM",
    group="soneium"
) }}

-- Bronze layer: Provider normalization (Goldsky) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Soneium is an L2 (OP Stack), so we extract L1 fees and metadata
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
-- L1 fields, blobs → additional_chain_metadata VARIANT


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
        {{ goldsky_hex_to_number('rt.receipt_cumulative_gas_used', default_value=0) }} as cumulative_gas_used_converted,
        -- EIP-1559 fields
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        -- EIP-4844 blob field
        {{ goldsky_hex_to_number('rt.max_fee_per_blob_gas', default_value=none) }} as max_fee_per_blob_gas_converted,
        -- Transaction metadata
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted,
        -- L1 fee fields (L2 specific - OP Stack)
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
    ct.cumulative_gas_used_converted::number(38,0) as cumulative_gas_used,
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- Contract address created by this tx (from receipt, not input). Goldsky-only field;
    -- Flipside/Dune don't provide this. Named "receipt_" to distinguish from events'
    -- contract_address (which is the emitting contract, not the created one).
    lower(ct.receipt_contract_address)::varchar(16777216) as receipt_contract_address,
    -- Source unique ID (Goldsky internal ID)
    ct.id::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- l1_settlement_data: L1 settlement cost breakdown (gas, prices, scalars for L1 data posting fee)
    -- blobs: EIP-4844 blob transaction fields (pricing)
    -- NOTE: receipt_l1_blob_base_fee_scalar and receipt_l1_base_fee_scalar are already
    -- cast to number(38,0) in the RAW layer because Goldsky provides them as integers,
    -- not hex strings.
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_fee', ct.l1_fee_converted,  -- Total L1 data posting fee in wei
            'l1_gas_used', ct.l1_gas_used_converted,  -- Estimated L1 gas for this tx's data
            'l1_gas_price', ct.l1_gas_price_converted,  -- L1 base fee when L2 tx was processed
            'l1_fee_scalar', ct.l1_fee_scalar_converted,  -- L1 fee multiplier (nil after Ecotone)
            'l1_blob_base_fee', ct.l1_blob_base_fee_converted,  -- L1 blob gas price (post-Ecotone)
            'l1_blob_base_fee_scalar', ct.receipt_l1_blob_base_fee_scalar,  -- Blob gas cost scalar (post-Ecotone)
            'l1_base_fee_scalar', ct.receipt_l1_base_fee_scalar  -- L1 base fee scalar (post-Ecotone)
        ),
        'blobs', object_construct_keep_null(
            'max_fee_per_blob_gas', ct.max_fee_per_blob_gas_converted  -- Max fee per blob gas unit (EIP-4844)
        )
    ) as additional_chain_metadata,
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
    -- Excluded: Immutable blockchain data (block/tx identifiers, timestamps, nonce, tx_type, tx_succeeded), metadata
    -- Included: Mutable content (addresses, value, input_data, gas fields, fees, EIP-1559 params, EIP-4844, L1 fields)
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
    --   - max_fee_per_blob_gas (EIP-4844 - could be corrected)
    --   - receipt_contract_address (contract creation address - could be corrected)
    --   - L1 fee fields (l1_fee, l1_gas_used, l1_gas_price, l1_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar, l1_base_fee_scalar)
    --
    -- Best Practice: Hash only fields that CAN change and represent actual transaction content.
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
        coalesce(lower(ct.receipt_contract_address), ''),
        coalesce(ct.l1_fee_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number (Wei - integer)
        coalesce(ct.l1_gas_used_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.l1_gas_price_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.l1_fee_scalar_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.l1_blob_base_fee_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.receipt_l1_blob_base_fee_scalar::varchar, ''),  -- Already number(38,0) in RAW
        coalesce(ct.receipt_l1_base_fee_scalar::varchar, '')  -- Already number(38,0) in RAW
    )) as source_row_hash
-- Reference: goldsky/raw/raw_soneium_transactions.sql
-- Date-based incremental filter applied on source (raw_transactions CTE) for performance
-- Hash-based filter below handles change detection
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
