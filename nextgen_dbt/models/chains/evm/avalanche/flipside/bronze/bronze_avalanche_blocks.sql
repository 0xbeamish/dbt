{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_AVALANCHE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_AVALANCHE_SMALL', 'NEXTGEN_AVALANCHE_XL')],
    database="BRONZE",
    schema="AVALANCHE"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- Avalanche C-Chain specific: Recovers block_gas_cost, block_extra_data, ext_data_hash,
-- ext_data_gas_used into additional_chain_metadata (dropped by previous Bronze version)
-- No builder enrichment (Avalanche does not have MEV builder tags like Ethereum)


with raw_blocks as (
    select * from {{ ref("raw_avalanche_blocks") }}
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
    where chain = 'avalanche'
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
        -- Address normalization: lowercase miner/builder address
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
        rb.fact_blocks_id as source_unique_id,
        -- Avalanche C-Chain specific fields packed into additional_chain_metadata
        -- These 4 columns exist in RAW but are not standard EVM block header fields.
        -- Packing them preserves chain-specific data without polluting the universal schema.
        object_construct_keep_null(
            'c_chain_data', object_construct_keep_null(
                'block_gas_cost', rb.block_gas_cost,
                'block_extra_data', rb.block_extra_data,
                'ext_data_hash', rb.ext_data_hash,
                'ext_data_gas_used', rb.ext_data_gas_used
            )
        )::variant as additional_chain_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Computed metrics
        rb.gas_used * rb.base_fee_per_gas as block_burn,
        -- Metadata
        'flipside' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        --
        -- EXCLUDED (immutable blockchain data - never changes once block is finalized):
        --   - block_number (unique key)
        --   - block_hash (redundant - cryptographically derived from all block content)
        --   - block_timestamp (immutable - block time never changes)
        --   - mix_hash, extra_data, parent_hash (immutable block header fields)
        --   - difficulty, total_difficulty, sha3_uncles, uncle_blocks, nonce (immutable PoW fields)
        --   - receipts_root, state_root, transactions_root, logs_bloom (immutable Merkle roots)
        --   - parent_beacon_block_root (immutable block header field)
        --   - block_gas_cost, block_extra_data, ext_data_hash, ext_data_gas_used (immutable C-Chain fields)
        --
        -- EXCLUDED (metadata/tracking columns):
        --   - ingested_at, updated_at, source_system, source_row_hash
        --   - fact_blocks_id (source system internal ID)
        --   - block_date (computed from block_timestamp)
        --
        -- INCLUDED (mutable/correctable content fields):
        --   - tx_count, gas_used, gas_limit, size (can be corrected by upstream providers)
        --   - miner (who mined it - can be corrected if misidentified)
        --   - base_fee_per_gas, blob_gas_used, excess_blob_gas (fee calculations - can be corrected)
        --
        -- Best Practice: Hash only fields that CAN change and represent actual content/state.
        -- Immutable fields add noise without value since they never change for a given block_number.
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
-- Reference: flipside/raw/raw_avalanche_blocks.sql
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
