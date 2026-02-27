{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_LINEA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_LINEA_SMALL', 'NEXTGEN_LINEA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="LINEA",
    group="linea"
) }}

-- Bronze layer: Provider normalization (Goldsky) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Goldsky provides values as hex/decimal strings in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex/decimal string conversion
--
-- DATA SOURCE LIMITATION (Linea Goldsky Parquet):
-- Linea's Goldsky parquet does NOT include receipt data (gas_used, receipt_status,
-- effective_gas_price, contract_address). These are in a separate receipts parquet.
-- Receipt enrichment happens in silver_linea_transactions via LEFT JOIN with bronze_linea_receipts.
--
-- The following fields are NOT output here (available via Silver receipt JOIN):
--   - tx_fee, tx_fee_precise: Computed in Silver from receipt gas_used * effective_gas_price
--   - tx_succeeded: receipt_status not available in either parquet (Goldsky pipeline gap)
--   - effective_gas_price: From receipts parquet, joined in Silver
--   - gas_used: From receipts parquet, joined in Silver
--   - cumulative_gas_used: Not available in either parquet (Goldsky pipeline gap)
--   - receipt_contract_address: From receipts parquet, joined in Silver
--
-- The following fields are NOT output here (not available from Goldsky Linea):
--   - Signature fields (y_parity, access_list, r, s, v): Not provided by Goldsky
--
-- L1 fee fields and max_fee_per_blob_gas exist in Linea parquet (always empty strings) and are
-- packed into additional_chain_metadata per convention: if the key exists upstream, pack it.


with raw_transactions as (
    select * from {{ ref("raw_linea_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,  -- surrogate key of chain and vm_type
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'linea'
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
        -- Gas fields (only gas limit available from transactions, no receipt data)
        {{ goldsky_hex_to_number('rt.gas', default_value=0) }} as gas_limit_converted,
        {{ goldsky_hex_to_number('rt.gas_price', default_value=none) }} as gas_price_converted,
        -- EIP-1559 fields
        {{ goldsky_hex_to_number('rt.max_fee_per_gas', default_value=none) }} as max_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rt.max_priority_fee_per_gas', default_value=none) }} as max_priority_fee_per_gas_converted,
        -- Transaction metadata
        {{ goldsky_hex_to_number('rt.transaction_type', default_value=none) }} as tx_type_converted,
        {{ goldsky_hex_to_number('rt.nonce', default_value=none) }} as nonce_converted,
        -- EIP-4844 blob field (present in Goldsky parquet; always empty for Linea ZK rollup)
        {{ goldsky_hex_to_number('rt.max_fee_per_blob_gas', default_value=none) }} as max_fee_per_blob_gas_converted,
        -- L1 fee fields (present in Goldsky parquet for all chains; always empty for Linea ZK rollup)
        {{ goldsky_hex_to_number('rt.receipt_l1_fee', default_value=none) }} as l1_fee_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_gas_used', default_value=none) }} as l1_gas_used_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_gas_price', default_value=none) }} as l1_gas_price_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_fee_scalar', default_value=none) }} as l1_fee_scalar_converted,
        {{ goldsky_hex_to_number('rt.receipt_l1_blob_base_fee', default_value=none) }} as l1_blob_base_fee_converted
    from raw_transactions rt
)

select
    -- Core transaction fields
    ct.block_number::number(38,0) as block_number,
    ct.block_timestamp::timestamp_ntz as block_timestamp,
    ct.block_timestamp::date as block_date,  -- Computed: for clustering and optimized joins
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
    coalesce(ct.value_converted::varchar, '0') as value_precise_raw,  -- VARCHAR: Numeric string in Wei
    coalesce((ct.value_converted::float / 1e18)::varchar, '0') as value_precise,  -- VARCHAR: Numeric string in native token units
    -- Transaction metadata: uses pre-converted values
    ct.tx_type_converted::number(38,0) as tx_type,
    ct.nonce_converted::number(38,0) as nonce,
    ct.transaction_index::number(38,0) as transaction_index,
    ct.input::varchar(16777216) as input_data,
    -- Gas fields: gas_price and gas_limit from transaction data
    -- NOTE: gas_used, effective_gas_price, and tx_fee require receipt data → added in Silver
    ct.gas_price_converted::float as gas_price,
    ct.gas_limit_converted::number(38,0) as gas_limit,
    -- EIP-1559 fields
    ct.max_fee_per_gas_converted::float as max_fee_per_gas,
    ct.max_priority_fee_per_gas_converted::float as max_priority_fee_per_gas,
    -- Source unique ID (Goldsky internal ID)
    ct.id::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- l1_settlement_data: L1 fee fields exist in Goldsky parquet for all chains.
    --   For Linea (ZK rollup), these are always empty. Packed because keys exist in parquet.
    -- blobs: EIP-4844 blob transaction fields (always empty for Linea)
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_fee', ct.l1_fee_converted,
            'l1_gas_used', ct.l1_gas_used_converted,
            'l1_gas_price', ct.l1_gas_price_converted,
            'l1_fee_scalar', ct.l1_fee_scalar_converted,
            'l1_blob_base_fee', ct.l1_blob_base_fee_converted
        ),
        'blobs', object_construct_keep_null(
            'max_fee_per_blob_gas', ct.max_fee_per_blob_gas_converted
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
    -- NOTE: Receipt fields (gas_used, effective_gas_price) not included — they are
    -- added in Silver and hashed there for downstream change detection
    md5(concat_ws('|',
        coalesce(lower(ct.from_address), ''),
        coalesce(lower(ct.to_address), ''),
        coalesce(ct.value_converted::varchar, ''),
        coalesce(ct.input, ''),
        coalesce(ct.gas_limit_converted::varchar, ''),
        coalesce(ct.gas_price_converted::varchar, ''),
        coalesce(ct.max_fee_per_gas_converted::varchar, ''),
        coalesce(ct.max_priority_fee_per_gas_converted::varchar, ''),
        coalesce(ct.max_fee_per_blob_gas_converted::varchar, ''),
        coalesce(ct.l1_fee_converted::varchar, ''),
        coalesce(ct.l1_gas_used_converted::varchar, ''),
        coalesce(ct.l1_gas_price_converted::varchar, ''),
        coalesce(ct.l1_fee_scalar_converted::varchar, ''),
        coalesce(ct.l1_blob_base_fee_converted::varchar, '')
    )) as source_row_hash
from converted_transactions ct
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
