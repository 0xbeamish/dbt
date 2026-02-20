{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    snowflake_warehouse='NEXTGEN_GNOSIS_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_GNOSIS_SMALL', 'NEXTGEN_GNOSIS_XL')],
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    database="BRONZE",
    schema="GNOSIS",
    enabled=false,
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- No builder enrichment: Gnosis is not Ethereum L1 (builder enrichment only at Gold with defaults)
-- Gnosis-specific: AUTHOR field packed into additional_chain_metadata for xDai consensus tracking

with raw_blocks as (
    select * from {{ ref("raw_gnosis_blocks") }}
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
    where chain = 'gnosis'
        and is_current = true
)

select
    -- Standardized Bronze schema: no NULL-padding, additional_chain_metadata for chain-specific fields
    rb.block_number,
    rb.block_hash,
    rb.block_timestamp,
    rb.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    rb.tx_count as transaction_count,
    rb.size,
    -- Address normalization: lowercase miner address
    lower(rb.miner) as miner,
    rb.mix_hash,
    rb.extra_data,
    rb.parent_hash,
    rb.gas_used,
    rb.gas_limit,
    rb.base_fee_per_gas,
    rb.blob_gas_used,
    rb.excess_blob_gas,
    rb.difficulty,
    rb.total_difficulty,
    rb.sha3_uncles,
    rb.uncle_blocks,
    rb.nonce,
    rb.receipts_root,
    rb.state_root,
    rb.transactions_root,
    rb.logs_bloom,
    rb.parent_beacon_block_root,
    rb.withdrawals,
    rb.withdrawals_root,
    rb.requests_hash,
    rb.fact_blocks_id as source_unique_id,
    -- Gnosis-specific: AUTHOR field (xDai consensus layer block author, separate from MINER)
    -- Pack into additional_chain_metadata for chain-specific consensus tracking
    object_construct_keep_null(
        'consensus', object_construct_keep_null(
            'author', rb.author  -- xDai consensus validator who authored the block
        )
    ) as additional_chain_metadata,
    -- Computed metrics
    rb.gas_used * rb.base_fee_per_gas as block_burn,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'flipside' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Excluded: Immutable blockchain data (block_number, block_hash, timestamps, merkle roots, header fields), metadata (ingested_at, updated_at, computed fields)
    -- Included: Mutable content (transaction_count, gas_used/limit, size, miner, base_fee_per_gas)
    md5(concat_ws('|',
        coalesce(rb.tx_count::varchar, ''),
        coalesce(rb.gas_used::varchar, ''),
        coalesce(rb.gas_limit::varchar, ''),
        coalesce(rb.size::varchar, ''),
        coalesce(lower(rb.miner), ''),
        coalesce(rb.base_fee_per_gas::varchar, ''),
        coalesce(rb.blob_gas_used::varchar, ''),
        coalesce(rb.excess_blob_gas::varchar, '')
    )) as source_row_hash
-- Reference: flipside/raw/raw_gnosis_blocks.sql
-- Date-based incremental filter applied on source (raw_blocks CTE) for performance
-- Hash-based filter below handles change detection
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
