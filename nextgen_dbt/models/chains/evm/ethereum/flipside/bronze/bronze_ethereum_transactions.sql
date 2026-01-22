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
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    database="BRONZE",
    schema="ETHEREUM"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + row hashing


with raw_transactions as (
    select * from {{ ref("raw_ethereum_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
)

select
    -- Keep same schema as RAW, only perform renames (maintain column order from CSV)
        block_number,
        block_timestamp,
        block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        tx_hash as transaction_hash,  -- Standardized naming: transaction_hash (matches events model)
        -- Address normalization: lowercase all address columns
        lower(from_address) as from_address,
        lower(to_address) as to_address,
        origin_function_signature,
        value,
        value_precise_raw,
        value_precise,
        tx_fee,
        tx_fee_precise,
        tx_succeeded,
        tx_type,
        nonce,
        tx_position as transaction_index,  -- Standardized naming: transaction_index (matches events model)
        input_data,
        -- Gas price standardization: Convert from provider format (Gwei for Flipside) to Wei (1e18)
        -- This ensures consistent downstream logic regardless of provider format
        -- Flipside provides gas prices in Gwei (1e9), so multiply by 1e9 to get Wei
        -- Note: NULL and 0 values are preserved (NULL * 1e9 = NULL, 0 * 1e9 = 0)
        gas_price * 1e9 as gas_price,  -- Convert Gwei to Wei (standardized unit) - 100% validated
        effective_gas_price * 1e9 as effective_gas_price,  -- Convert Gwei to Wei - 100% validated
        gas_used,
        gas_limit,
        cumulative_gas_used,
        max_fee_per_gas * 1e9 as max_fee_per_gas,  -- Convert Gwei to Wei - 100% validated
        -- max_priority_fee_per_gas: Only present for EIP-1559 transactions (tx_type = 2)
        -- When present, values are in Gwei. Many are 0 (no tip) or very small (<0.1 Gwei), which is preserved.
        -- Validated: 100% of non-null values are in Gwei (many are just very small tips)
        max_priority_fee_per_gas * 1e9 as max_priority_fee_per_gas,  -- Convert Gwei to Wei - ~50% in 0.1-10000 range, but 100% are valid Gwei
        blob_versioned_hashes,
        -- max_fee_per_blob_gas: Only present for EIP-4844 blob transactions (rare)
        -- When present, values are in Gwei. Some may be very small (<0.1 Gwei).
        -- Validated: 100% of non-null values are in Gwei
        max_fee_per_blob_gas * 1e9 as max_fee_per_blob_gas,  -- Convert Gwei to Wei - ~88% in 0.1-10000 range, but 100% are valid Gwei
        blob_gas_used,
        -- blob_gas_price: Only present for EIP-4844 blob transactions (rare)
        -- All values are very small (<0.1 Gwei) but still in Gwei format.
        -- Validated: 100% of non-null values are in Gwei (just very small: 0.00002-0.058 Gwei)
        blob_gas_price * 1e9 as blob_gas_price,  -- Convert Gwei to Wei - All values are <0.1 Gwei but valid Gwei format
        y_parity,
        access_list,
        authorization_list,
        r,
        s,
        v,
        fact_transactions_id,
        null as fallback_price,  -- Regular transactions don't have fallback price (genesis only)
        null::float as l1_fee,  -- L1 chains don't have L1 fees (NULL for L1)
        null::variant as l1_transaction_metadata,  -- L1 chains don't have L1 metadata (NULL for L1)
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata
        'flipside' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        --
        -- EXCLUDED (immutable blockchain data - never changes once transaction is confirmed):
        --   - block_number (immutable - part of unique key context)
        --   - block_timestamp (immutable - block time never changes)
        --   - transaction_hash (unique key)
        --   - transaction_index (immutable - position in block)
        --   - tx_succeeded (immutable - transaction success status)
        --   - nonce (immutable - once transaction is confirmed, nonce is fixed)
        --   - tx_type (immutable - transaction type doesn't change once confirmed)
        --   - r, s, v (immutable - signature components don't change)
        --   - origin_function_signature (immutable - from transaction, not mutable)
        --
        -- EXCLUDED (metadata/tracking columns):
        --   - ingested_at, updated_at, source_system, source_row_hash
        --   - fact_transactions_id (source system internal ID)
        --   - block_date (computed from block_timestamp)
        --   - value, value_precise (computed/derived from value_precise_raw)
        --   - fallback_price (injected pricing, not part of transaction content)
        --
        -- INCLUDED (mutable/correctable content fields):
        --   - from_address, to_address (transaction addresses - could be corrected if misidentified)
        --   - value_precise_raw (source of truth for value - could be corrected)
        --   - input_data (transaction input data - could be corrected if misidentified)
        --   - gas_used, gas_limit (gas calculations - could be corrected if gas calculations were wrong)
        --   - tx_fee, tx_fee_precise (fee calculations - could be corrected if fee calculations were wrong)
        --   - gas_price, effective_gas_price (gas pricing - could be corrected)
        --   - max_fee_per_gas, max_priority_fee_per_gas (EIP-1559 fee parameters - could be corrected)
        --   - blob_gas_used, blob_gas_price, max_fee_per_blob_gas (EIP-4844 blob gas - could be corrected)
        --   - access_list, authorization_list (EIP-2930/EIP-7702 data - could be corrected)
        --   - y_parity (signature component - could be corrected)
        --
        -- Best Practice: Hash only fields that CAN change and represent actual transaction content.
        -- Immutable fields add noise without value since they never change for a given transaction_hash.
        -- NOTE: Uses normalize_numeric_for_hash for FLOAT columns to prevent spurious hash changes
        -- from floating-point precision issues. See: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md
        md5(concat_ws('|',
            coalesce(lower(from_address), ''),
            coalesce(lower(to_address), ''),
            coalesce(value_precise_raw::varchar, ''),
            coalesce(input_data, ''),
            coalesce(gas_used::varchar, ''),
            coalesce(gas_limit::varchar, ''),
            {{ normalize_numeric_for_hash('tx_fee', precision=18) }},  -- tx_fee (native token - ETH)
            coalesce(tx_fee_precise::varchar, ''),  -- VARCHAR - already string representation
            {{ normalize_numeric_for_hash('gas_price', precision=9) }},  -- gas_price (Gwei)
            {{ normalize_numeric_for_hash('effective_gas_price', precision=9) }},  -- effective_gas_price (Gwei)
            {{ normalize_numeric_for_hash('max_fee_per_gas', precision=9) }},  -- max_fee_per_gas (Gwei)
            {{ normalize_numeric_for_hash('max_priority_fee_per_gas', precision=9) }},  -- max_priority_fee_per_gas (Gwei)
            coalesce(blob_gas_used::varchar, ''),  -- INTEGER - gas units
            {{ normalize_numeric_for_hash('blob_gas_price', precision=9) }},  -- blob_gas_price (Gwei)
            {{ normalize_numeric_for_hash('max_fee_per_blob_gas', precision=9) }},  -- max_fee_per_blob_gas (Gwei)
            coalesce(access_list::varchar, ''),
            coalesce(authorization_list::varchar, ''),
            coalesce(y_parity::varchar, '')
        )) as source_row_hash
-- Reference: flipside/raw/raw_ethereum_transactions.sql
-- Date-based incremental filter applied on source (raw_transactions CTE) for performance (works with timestamp columns)
-- Hash-based filter below handles change detection
from raw_transactions
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh

