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
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    database="BRONZE",
    schema="LINEA"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + row hashing
--
-- DATA SOURCE LIMITATION (Linea Goldsky Parquet):
-- Despite Linea being an L2 (ZK Rollup on Ethereum), the Goldsky parquet source does NOT include:
--   - Receipt fields: receipt_gas_used, receipt_status, receipt_effective_gas_price
--   - L1 fee fields: receipt_l1_fee, receipt_l1_gas_used, receipt_l1_gas_price, etc.
-- This is a Goldsky data availability issue, not a code bug.
-- As a result, tx_fee, tx_succeeded, gas_used, and l1_fee are NULL for Linea.
-- If L1 fee data is required, consider an alternative data source (Flipside, Dune, or RPC).
--
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion


with raw_transactions as (
    select * from {{ ref("raw_linea_transactions") }}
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
    where chain = 'linea'
        and is_current = true
),

-- Apply conversions once for reuse in output columns, computed metrics, and hash
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
-- NOTE: Linea parquet is simpler than OP-Stack chains - no receipt fields
converted_transactions as (
    select
        -- Pass through raw columns
        rt.*,
        -- Convert numeric string fields (computed once, reused below)
        -- Value fields
        {{ goldsky_hex_to_number('rt.value', default_value=0) }} as value_converted,
        -- Gas fields (only gas limit available, no receipt data)
        {{ goldsky_hex_to_number('rt.gas', default_value=0) }} as gas_limit_converted,
        {{ goldsky_hex_to_number('rt.gas_price', default_value=none) }} as gas_price_converted,
        -- EIP-1559 fields
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        -- Transaction metadata
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted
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
    -- Transaction fee: Cannot compute - Linea parquet doesn't include receipt_gas_used
    null::float as tx_fee,
    null::varchar(16777216) as tx_fee_precise,
    -- Transaction success: Cannot determine - Linea parquet doesn't include receipt_status
    null::boolean as tx_succeeded,
    -- Transaction type: uses pre-converted value
    ct.tx_type_converted::number(38,0) as tx_type,
    ct.nonce_converted::number(38,0) as nonce,
    ct.transaction_index::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    -- Gas price: uses pre-converted value
    ct.gas_price_converted::float as gas_price,
    -- Effective gas price: Not available without receipt data
    ct.gas_price_converted::float as effective_gas_price,
    null::number(38,0) as gas_used,  -- Not available in Linea parquet
    ct.gas_limit_converted::number(38,0) as gas_limit,
    null::number(38,0) as cumulative_gas_used,  -- Cannot compute: gas_used is NULL (no receipt data), so window function would also be NULL
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- EIP-4844 blob fields: Not available in Linea parquet
    null::variant as blob_versioned_hashes,
    null::float as max_fee_per_blob_gas,
    null::varchar(16777216) as blob_gas_used,
    null::float as blob_gas_price,
    -- Signature fields: Not provided by Goldsky
    null::number(38,0) as y_parity,
    null::variant as access_list,
    null::variant as authorization_list,
    null::varchar(16777216) as r,
    null::varchar(16777216) as s,
    null::number(38,0) as v,
    null::float as fallback_price,  -- Regular transactions don't have fallback price (genesis only)
    -- L1 fee: Not available in Linea parquet
    null::float as l1_fee,
    -- L1 transaction metadata: Not available in Linea parquet
    null::variant as l1_transaction_metadata,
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
    -- NOTE: Linea parquet is simpler - fewer fields to hash
    md5(concat_ws('|',
        coalesce(lower(ct.from_address), ''),
        coalesce(lower(ct.to_address), ''),
        coalesce(ct.value_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.input, ''),
        coalesce(ct.gas_limit_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.gas_price_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.max_fee_per_gas_converted::varchar, ''),  -- NUMBER from goldsky_hex_to_number
        coalesce(ct.max_priority_fee_per_gas_converted::varchar, '')  -- NUMBER from goldsky_hex_to_number
    )) as source_row_hash
-- Reference: goldsky/raw/raw_linea_transactions.sql
-- Date-based incremental filter applied on source (raw_transactions CTE) for performance
-- Hash-based filter below handles change detection
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
