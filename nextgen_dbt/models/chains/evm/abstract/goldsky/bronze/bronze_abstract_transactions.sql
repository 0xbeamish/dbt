{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    database="BRONZE",
    schema="ABSTRACT"
) }}

-- Bronze layer: Normalize raw transactions + address normalization + L1 fee handling + row hashing
-- Abstract is an L2, so we extract L1 fees and metadata
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here


with raw_transactions as (
    select * from {{ ref("raw_abstract_transactions") }}
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}

    {% endif %}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id, -- surrogate key of chain and vm_type
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'abstract'
        and is_current = true
)

select
    -- Schema alignment: Map Goldsky columns to standardized schema
    rt.block_number::number(38,0) as block_number,
    rt.block_timestamp::timestamp_ntz as block_timestamp,
    rt.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    lower(rt.transaction_hash)::varchar(16777216) as transaction_hash,  -- Standardized naming + address normalization
    -- Address normalization: lowercase all address columns
    lower(rt.from_address)::varchar(16777216) as from_address,
    lower(rt.to_address)::varchar(16777216) as to_address,
    -- Extract function signature from input (first 4 bytes = 0x + 8 hex chars)
    case
        when length(rt.input) >= 10 then substring(rt.input, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    -- Value conversions: Goldsky provides value as string (hex or decimal), convert to Wei then to native token
    -- Convert string to number (handles both hex with 0x prefix and decimal strings)
    (coalesce(
        try_to_number(nullif(trim(rt.value), ''), 16),  -- Try hex first (Goldsky may provide hex)
        try_to_number(nullif(trim(rt.value), ''))  -- Fallback to decimal
    )::float / 1e18)::float as value,
    -- value_precise_raw: Keep as numeric string in Wei (matches Ethereum format)
    coalesce(
        try_to_number(nullif(trim(rt.value), ''), 16)::varchar,  -- Try hex first
        try_to_number(nullif(trim(rt.value), ''))::varchar,  -- Fallback to decimal
        '0'
    ) as value_precise_raw,  -- VARCHAR: Numeric string representation in Wei
    -- value_precise: Convert Wei to native token units (human-readable, but keep as numeric string)
    coalesce(
        (try_to_number(nullif(trim(rt.value), ''), 16)::float / 1e18)::varchar,  -- Try hex first
        (try_to_number(nullif(trim(rt.value), ''))::float / 1e18)::varchar,  -- Fallback to decimal
        '0'
    ) as value_precise,  -- VARCHAR: Numeric string representation in native token units
    -- Transaction fee computation: gas_used * effective_gas_price (in Wei)
    -- Goldsky provides gas_price and receipt_effective_gas_price as strings
    -- Note: Goldsky provides gas prices in Wei, so no conversion needed (unlike Flipside which provides in Gwei)
    (try_to_number(nullif(trim(rt.receipt_gas_used), '')) * 
     coalesce(
         try_to_number(nullif(trim(rt.receipt_effective_gas_price), '')),
         try_to_number(nullif(trim(rt.gas_price), ''))
     ) / 1e18)::float as tx_fee,  -- Convert Wei to native token (ETH for Abstract)
    (try_to_number(nullif(trim(rt.receipt_gas_used), '')) * 
     coalesce(
         try_to_number(nullif(trim(rt.receipt_effective_gas_price), '')),
         try_to_number(nullif(trim(rt.gas_price), ''))
     ))::varchar(16777216) as tx_fee_precise,  -- Keep as string in Wei
    -- Transaction success: receipt_status = '1' means success
    {{ get_tx_success_status('rt.receipt_status') }} as tx_succeeded,
    -- Transaction type: Goldsky provides as string, convert to numeric
    -- EIP-2718: 0=Legacy, 1=EIP-2930, 2=EIP-1559, 3=EIP-4844
    try_to_number(nullif(trim(rt.transaction_type), ''))::number(38,0) as tx_type,
    try_to_number(nullif(trim(rt.nonce), ''))::number(38,0) as nonce,
    rt.transaction_index::number(38,0) as transaction_index,
    rt.input::varchar(16777216) as input_data,
    -- Gas price: Goldsky provides in Wei (as string), convert to float
    try_to_number(nullif(trim(rt.gas_price), ''))::float as gas_price,  -- Cast to FLOAT to match Ethereum schema
    -- Effective gas price: use receipt_effective_gas_price if available, otherwise gas_price
    coalesce(
        try_to_number(nullif(trim(rt.receipt_effective_gas_price), ''))::float,
        try_to_number(nullif(trim(rt.gas_price), ''))::float
    ) as effective_gas_price,  -- Cast to FLOAT to match Ethereum schema
    try_to_number(nullif(trim(rt.receipt_gas_used), ''))::number(38,0) as gas_used,
    try_to_number(nullif(trim(rt.gas), ''))::number(38,0) as gas_limit,  -- gas = gas_limit in Goldsky
    -- Compute cumulative_gas_used using window function
    sum(try_to_number(nullif(trim(rt.receipt_gas_used), ''))) over (
        partition by rt.block_number
        order by rt.transaction_index
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    try_to_number(nullif(trim(rt.max_fee_per_gas), ''))::float as max_fee_per_gas,  -- Cast to FLOAT
    try_to_number(nullif(trim(rt.max_priority_fee_per_gas), ''))::float as max_priority_fee_per_gas,  -- Cast to FLOAT
    -- EIP-4844 blob fields: Goldsky provides as strings
    rt.blob_versioned_hashes::variant as blob_versioned_hashes,  -- May be null or empty string
    try_to_number(nullif(trim(rt.max_fee_per_blob_gas), ''))::float as max_fee_per_blob_gas,
    null::varchar(16777216) as blob_gas_used,  -- Not provided by Goldsky
    null::float as blob_gas_price,  -- Not provided by Goldsky
    -- Signature fields: Not provided by Goldsky
    null::number(38,0) as y_parity,
    null::variant as access_list,  -- Not provided by Goldsky
    null::variant as authorization_list,  -- Not provided by Goldsky
    null::varchar(16777216) as r,
    null::varchar(16777216) as s,
    null::number(38,0) as v,
    null::float as fallback_price,  -- Regular transactions don't have fallback price (genesis only)
    -- L2 ARCHITECTURE: Extract L1 fee for Abstract (L2 chain)
    -- receipt_l1_fee is provided as string, convert to float
    try_to_number(nullif(trim(rt.receipt_l1_fee), ''))::float as l1_fee,  -- L1 fee in Wei, convert to native token units
    -- L1 transaction metadata: Package all L1-related fields into JSON VARIANT
    object_construct(
        'l1_gas_used', try_to_number(nullif(trim(rt.receipt_l1_gas_used), '')),
        'l1_gas_price', try_to_number(nullif(trim(rt.receipt_l1_gas_price), '')),
        'l1_fee_scalar', try_to_number(nullif(trim(rt.receipt_l1_fee_scalar), '')),
        'l1_blob_base_fee', try_to_number(nullif(trim(rt.receipt_l1_blob_base_fee), '')),
        'l1_blob_base_fee_scalar', rt.receipt_l1_blob_base_fee_scalar,
        'l1_block_number', rt.receipt_l1_block_number,
        'l1_base_fee_scalar', rt.receipt_l1_base_fee_scalar,
        'gateway_fee', rt.gateway_fee,
        'fee_currency', rt.fee_currency,
        'gateway_fee_recipient', rt.gateway_fee_recipient
    )::variant as l1_transaction_metadata,  -- L1 metadata JSON for L2 chains
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Excluded: Immutable blockchain data (block/tx identifiers, timestamps, nonce, tx_type, tx_succeeded, signatures), metadata (ingested_at, updated_at, computed/derived fields)
    -- Included: Mutable content (addresses, value_precise_raw, input_data, gas fields, fees, EIP-1559 params, EIP-4844 blob gas, L1 fee fields, L2-specific fields)
    md5(concat_ws('|',
        coalesce(lower(rt.from_address), ''),
        coalesce(lower(rt.to_address), ''),
        coalesce(coalesce(
            try_to_number(nullif(trim(rt.value), ''), 16)::varchar,
            try_to_number(nullif(trim(rt.value), ''))::varchar,
            '0'
        ), ''),
        coalesce(rt.input, ''),
        coalesce(try_to_number(nullif(trim(rt.receipt_gas_used), ''))::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.gas), ''))::varchar, ''),
        coalesce((try_to_number(nullif(trim(rt.receipt_gas_used), '')) * 
                  coalesce(
                      try_to_number(nullif(trim(rt.receipt_effective_gas_price), '')),
                      try_to_number(nullif(trim(rt.gas_price), ''))
                  ) / 1e18)::varchar, ''),  -- tx_fee
        coalesce((try_to_number(nullif(trim(rt.receipt_gas_used), '')) * 
                  coalesce(
                      try_to_number(nullif(trim(rt.receipt_effective_gas_price), '')),
                      try_to_number(nullif(trim(rt.gas_price), ''))
                  ))::varchar, ''),  -- tx_fee_precise
        coalesce(try_to_number(nullif(trim(rt.gas_price), ''))::varchar, ''),
        coalesce(coalesce(
            try_to_number(nullif(trim(rt.receipt_effective_gas_price), ''))::varchar,
            try_to_number(nullif(trim(rt.gas_price), ''))::varchar
        ), ''),
        coalesce(try_to_number(nullif(trim(rt.max_fee_per_gas), ''))::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.max_priority_fee_per_gas), ''))::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.max_fee_per_blob_gas), ''))::varchar, ''),
        coalesce(rt.blob_versioned_hashes::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.receipt_l1_fee), ''))::varchar, ''),  -- l1_fee
        coalesce(try_to_number(nullif(trim(rt.receipt_l1_gas_used), ''))::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.receipt_l1_gas_price), ''))::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.receipt_l1_fee_scalar), ''))::varchar, ''),
        coalesce(try_to_number(nullif(trim(rt.receipt_l1_blob_base_fee), ''))::varchar, ''),
        coalesce(rt.receipt_l1_blob_base_fee_scalar::varchar, ''),
        coalesce(rt.receipt_l1_block_number::varchar, ''),
        coalesce(rt.receipt_l1_base_fee_scalar::varchar, ''),
        coalesce(rt.gateway_fee::varchar, ''),
        coalesce(rt.fee_currency, ''),
        coalesce(rt.gateway_fee_recipient, '')
    )) as source_row_hash
-- Reference: goldsky/raw/raw_abstract_transactions.sql
-- Date-based incremental filter applied on source (raw_transactions CTE) for performance
-- Hash-based filter below handles change detection
from raw_transactions rt
cross join chain_assignment c
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash') }}

{% endif %}

