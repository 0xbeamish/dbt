{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_BERACHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_BERACHAIN_SMALL', 'NEXTGEN_BERACHAIN_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="BERACHAIN",
    group="berachain"
) }}

-- Bronze layer: Provider normalization (Goldsky) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Goldsky provides numeric values as hex strings in RAW, convert to proper types here
-- Uses goldsky_hex_to_number macro for consistent hex string conversion

with raw_blocks as (
    select * from {{ ref("raw_berachain_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id, -- surrogate key of chain and vm_type
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'berachain'
        and is_current = true
),

-- Apply hex conversions once for reuse in output columns, computed metrics, and hash
-- Uses goldsky_hex_to_number macro for consistent hex string conversion
converted_blocks as (
    select
        -- Pass through raw columns (use exact parquet field names from RAW layer)
        rb.block_number,
        rb.block_hash,
        rb.block_timestamp,
        rb.id,  -- Goldsky internal ID -> source_unique_id
        rb.transaction_count,
        rb.miner,
        rb.sha3_uncles,
        rb.extra_data,
        rb.parent_hash,
        rb.state_root,
        rb.transactions_root,
        rb.receipts_root,
        rb.logs_bloom,
        rb.nonce,
        rb.withdrawals,
        rb.withdrawals_root,
        -- Convert hex strings to numbers (computed once, reused below)
        {{ goldsky_hex_to_number('rb.size') }}::number(38,0) as size_converted,
        {{ goldsky_hex_to_number('rb.gas_used') }}::number(38,0) as gas_used_converted,
        {{ goldsky_hex_to_number('rb.gas_limit') }}::number(38,0) as gas_limit_converted,
        {{ goldsky_hex_to_number('rb.base_fee_per_gas') }}::number(38,0) as base_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rb.difficulty') }}::number(38,0) as difficulty_converted,
        {{ goldsky_hex_to_number('rb.blob_gas_used') }}::number(38,0) as blob_gas_used_converted,
        {{ goldsky_hex_to_number('rb.excess_blob_gas') }}::number(38,0) as excess_blob_gas_converted,
        {{ goldsky_hex_to_number('rb.nonce') }}::number(38,0) as nonce_converted
    from raw_blocks rb
)

select
    -- Core block fields (26-column Gold schema alignment)
    cb.block_number::number(38,0) as block_number,
    cb.block_hash::varchar(16777216) as block_hash,
    case when cb.block_number = 0 then coalesce(cb.block_timestamp, '1970-01-01'::timestamp_ntz) else cb.block_timestamp end as block_timestamp,  -- Genesis block (block 0) has no timestamp; epoch 0 sentinel
    case when cb.block_number = 0 then coalesce(cb.block_timestamp, '1970-01-01'::timestamp_ntz) else cb.block_timestamp end::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    cb.transaction_count::number(38,0) as transaction_count,
    cb.size_converted as size,
    lower(cb.miner)::varchar(16777216) as miner,  -- Address normalization: lowercase
    cb.extra_data::varchar(16777216) as extra_data,
    cb.parent_hash::varchar(16777216) as parent_hash,
    cb.logs_bloom::varchar(16777216) as logs_bloom,
    cb.nonce_converted as nonce,
    cb.gas_used_converted as gas_used,
    cb.gas_limit_converted as gas_limit,
    cb.base_fee_per_gas_converted as base_fee_per_gas,
    cb.receipts_root::varchar(16777216) as receipts_root,
    cb.state_root::varchar(16777216) as state_root,
    cb.transactions_root::varchar(16777216) as transactions_root,
    -- Computed metrics: uses pre-converted values (single source of truth)
    cb.gas_used_converted * cb.base_fee_per_gas_converted as block_burn,
    -- Non-universal fields packed into VARIANT
    object_construct_keep_null(
        'blobs', object_construct_keep_null(
            'blob_gas_used', cb.blob_gas_used_converted,
            'excess_blob_gas', cb.excess_blob_gas_converted
        ),
        'consensus', object_construct_keep_null(
            'difficulty', cb.difficulty_converted,
            'sha3_uncles', cb.sha3_uncles::varchar(16777216),
            'withdrawals', cb.withdrawals,
            'withdrawals_root', cb.withdrawals_root::varchar(16777216)
        )
    )::variant as additional_chain_metadata,
    -- Source tracking
    cb.id::varchar(16777216) as source_unique_id,  -- Goldsky internal ID
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Uses pre-converted values to guarantee consistency with output columns
    -- Excluded: Immutable blockchain data (block_number, block_hash, timestamps, merkle roots, header fields), metadata (ingested_at, updated_at, computed fields)
    -- Included: Mutable content (transaction_count, gas_used/limit, size, miner, base_fee_per_gas, blob gas fields)
    md5(concat_ws('|',
        coalesce(cb.transaction_count::varchar, ''),
        coalesce(cb.gas_used_converted::varchar, ''),
        coalesce(cb.gas_limit_converted::varchar, ''),
        coalesce(cb.size_converted::varchar, ''),
        coalesce(lower(cb.miner), ''),
        coalesce(cb.base_fee_per_gas_converted::varchar, ''),
        coalesce(cb.blob_gas_used_converted::varchar, ''),
        coalesce(cb.excess_blob_gas_converted::varchar, '')
    )) as source_row_hash
-- Reference: goldsky/raw/raw_berachain_blocks.sql
-- Date-based incremental filter applied on source (raw_blocks CTE) for performance
-- Hash-based filter below handles change detection
from converted_blocks cb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
