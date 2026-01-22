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
    snowflake_warehouse='NEXTGEN_KAIA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KAIA_SMALL', 'NEXTGEN_KAIA_XL')],
    database="BRONZE",
    schema="KAIA"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + row hashing
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), value conversions, gas price handling, tx_fee computation


with raw_transactions as (
    select * from {{ ref("raw_kaia_transactions") }}
    -- Use BLOCK_DATE (DATE column) - easier and computed upstream
    where {{ build_date_cte_filter(
        date_column='BLOCK_DATE',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'kaia'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    rt.BLOCK_NUMBER::number(38,0) as block_number,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rt.BLOCK_TIME)::timestamp_ntz(9) as block_timestamp,
    rt.BLOCK_DATE::date as block_date,  -- ✅ Dune provides BLOCK_DATE directly
    lower(rt.HASH_HEX)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
    -- Address normalization: lowercase all address columns
    lower(rt.FROM_HEX)::varchar(16777216) as from_address,
    lower(rt.TO_HEX)::varchar(16777216) as to_address,
    -- Extract function signature from DATA_HEX (first 4 bytes = 0x + 8 hex chars)
    case
        when length(rt.DATA_HEX) >= 10 then substring(rt.DATA_HEX, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    -- Value conversions: Dune provides VALUE in scientific notation, VALUE_BINARY in hex (no 0x prefix)
    -- Use VALUE_BINARY (hex) for precise conversion, then convert Wei to native token (KLAY)
    -- Note: try_to_number with base 16 requires 0x prefix for hex strings
    -- If VALUE_BINARY is NULL or conversion fails, use 0 (no fallback to VALUE to avoid precision loss)
    (coalesce(
        try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16),  -- Add 0x prefix for hex conversion
        0
    )::float / 1e18)::float as value,
    -- Convert hex VALUE_BINARY to numeric string format to match Ethereum's value_precise_raw (numeric string, not hex)
    -- Ethereum format: "4613020000000000" (numeric string in Wei)
    -- Kaia format: "00000000000000000000000000000000000000000000000340AAD21B3B700000" (hex string)
    -- Convert hex to number, then back to string to match Ethereum's numeric string format
    coalesce(
        try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::varchar,
        '0'
    ) as value_precise_raw,  -- VARCHAR: Numeric string representation (matches Ethereum format)
    -- For value_precise, convert Wei to native token units (human-readable, but keep as numeric string)
    -- Ethereum format: "0.00461302" (numeric string in native token units)
    -- Convert hex to number, divide by 1e18, then convert to string
    coalesce(
        (try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::float / 1e18)::varchar,
        '0'
    ) as value_precise,  -- VARCHAR: Numeric string representation in native token units (matches Ethereum format)
    -- Transaction fee computation: gas_used * effective_gas_price (in Wei)
    -- Note: Dune provides GAS_PRICE in Wei, so we use it directly
    -- Effective gas price: for EIP-1559, use max_fee_per_gas if available, otherwise gas_price
    (rt.GAS_USED * coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE) / 1e18)::float as tx_fee,  -- Convert Wei to native token (KLAY)
    (rt.GAS_USED * coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE))::varchar(16777216) as tx_fee_precise,  -- Keep as string
    rt.SUCCESS::boolean as tx_succeeded,
    -- Transaction type parsing: Dune provides string types, convert to numeric
    case
        when rt.TYPE = 'TxTypeLegacyTransaction' then 0
        when rt.TYPE = 'TxTypeEthereumAccessList' then 1
        when rt.TYPE = 'TxTypeEthereumDynamicFee' then 2
        else null
    end::number(38,0) as tx_type,
    rt.NONCE::number(38,0) as nonce,  -- Already numeric in RAW (unlike blocks)
    rt.INDEX::number(38,0) as transaction_index,  -- Standardized naming
    rt.DATA_HEX::varchar(16777216) as input_data,
    -- Gas price: Dune provides in Wei, keep in Wei (no conversion needed)
    rt.GAS_PRICE::float as gas_price,  -- Cast to FLOAT to match Ethereum schema
    -- Effective gas price: for EIP-1559, use max_fee_per_gas if available, otherwise gas_price
    coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)::float as effective_gas_price,  -- Cast to FLOAT to match Ethereum schema
    rt.GAS_USED::number(38,0) as gas_used,
    rt.GAS_LIMIT::number(38,0) as gas_limit,
    -- Compute cumulative_gas_used using window function
    sum(rt.GAS_USED) over (
        partition by rt.BLOCK_NUMBER
        order by rt.INDEX
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    rt.MAX_FEE_PER_GAS::float as max_fee_per_gas,  -- Cast to FLOAT to match Ethereum schema
    rt.MAX_PRIORITY_FEE_PER_GAS::float as max_priority_fee_per_gas,  -- Cast to FLOAT to match Ethereum schema
    -- Null padding for missing columns (EIP-4844 not applicable to Kaia)
    null::variant as blob_versioned_hashes,
    null::float as max_fee_per_blob_gas,
    null::varchar(16777216) as blob_gas_used,
    null::float as blob_gas_price,
    -- Null padding for missing columns
    null::number(38,0) as y_parity,  -- Not provided by Dune
    rt.ACCESS_LIST::variant as access_list,  -- May be null
    null::variant as authorization_list,  -- Not provided by Dune
    null::varchar(16777216) as r,  -- Not provided by Dune
    null::varchar(16777216) as s,  -- Not provided by Dune
    null::number(38,0) as v,  -- Not provided by Dune
    null::float as fallback_price,  -- Regular transactions don't have fallback price (genesis only, not applicable to Kaia)
    null::float as l1_fee,  -- L1 chains don't have L1 fees (NULL for L1)
    null::variant as l1_transaction_metadata,  -- L1 chains don't have L1 metadata (NULL for L1)
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'dune' as source_system,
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
    --   - block_date (computed from Dune's BLOCK_DATE column)
    --   - value, value_precise (computed/derived from value_precise_raw)
    --   - fallback_price (injected pricing, not part of transaction content)
    --   - cumulative_gas_used (computed from gas_used using window function)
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
        coalesce(lower(rt.FROM_HEX), ''),
        coalesce(lower(rt.TO_HEX), ''),
        coalesce(rt.VALUE_BINARY::varchar, ''),
        coalesce(rt.DATA_HEX, ''),
        coalesce(rt.GAS_USED::varchar, ''),
        coalesce(rt.GAS_LIMIT::varchar, ''),
        {{ normalize_numeric_for_hash('rt.GAS_USED * coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE) / 1e18', precision=18) }},  -- tx_fee
        {{ normalize_numeric_for_hash('rt.GAS_USED * coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)', precision=0) }},  -- tx_fee_precise (Wei - integer)
        {{ normalize_numeric_for_hash('rt.GAS_PRICE', precision=0) }},  -- gas_price (Wei - integer)
        {{ normalize_numeric_for_hash('coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)', precision=0) }},  -- effective_gas_price (Wei - integer)
        {{ normalize_numeric_for_hash('rt.MAX_FEE_PER_GAS', precision=0) }},  -- max_fee_per_gas (Wei - integer)
        {{ normalize_numeric_for_hash('rt.MAX_PRIORITY_FEE_PER_GAS', precision=0) }},  -- max_priority_fee_per_gas (Wei - integer)
        coalesce(rt.ACCESS_LIST::varchar, '')
    )) as source_row_hash
-- Reference: dune/raw/raw_kaia_transactions.sql
-- Timestamp filter applied on source (raw_transactions CTE) for performance
-- Hash-based filter below handles change detection
from raw_transactions rt
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh

