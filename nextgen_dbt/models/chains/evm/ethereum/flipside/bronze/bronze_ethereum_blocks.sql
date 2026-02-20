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
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    database="BRONZE",
    schema="ETHEREUM"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + builder enrichment + row hashing


with raw_blocks as (
    select * from {{ ref("raw_ethereum_blocks") }}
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
),

builder_tags as (
    -- MEV builder tags for Ethereum block enrichment
    -- Source: Seed file (ethereum_builder_tags.csv) - easily maintainable
    -- Future: Will migrate to dim_contracts with is_builder_contract filter
    select
        lower(address) as address,  -- Normalize to match Bronze miner (addresses in seed already lowercase)
        builder_name,
        builder_censors,
        builder_entity,
        builder_category
    from {{ ref("ethereum_builder_tags") }}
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
        -- Ethereum L1 blocks have no chain-specific metadata beyond universal block header fields.
        -- Blob fields (blob_gas_used, excess_blob_gas) are kept top-level as standard EIP-4844 block header fields.
        null::variant as additional_chain_metadata,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Builder enrichment (LEFT JOIN preserves all blocks, unknown builders get defaults)
        coalesce(bt.builder_name, 'Unknown') as builder_name,
        coalesce(bt.builder_censors, 'Non-Censoring') as builder_censors,
        coalesce(bt.builder_entity, 'Unknown') as builder_entity,
        coalesce(bt.builder_category, 'Block Proposer') as builder_category,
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
        --   - network (immutable - always 'mainnet' for this table)
        --   - mix_hash, extra_data, parent_hash (immutable block header fields)
        --   - difficulty, sha3_uncles, uncle_blocks, nonce (immutable PoW fields, post-merge always 0)
        --   - receipts_root, state_root, transactions_root, logs_bloom (immutable Merkle roots)
        --   - parent_beacon_block_root, withdrawals_root, requests_hash (immutable block header fields)
        --   - withdrawals (immutable - part of block header)
        --
        -- EXCLUDED (metadata/tracking columns):
        --   - ingested_at, updated_at, source_system, source_row_hash
        --   - fact_blocks_id (source system internal ID)
        --   - inserted_timestamp, modified_timestamp (source system tracking, not block content)
        --   - block_date (computed from block_timestamp)
        --
        -- INCLUDED (mutable/correctable content fields):
        --   - tx_count, gas_used, gas_limit, size (can be corrected by upstream providers)
        --   - miner (who mined it - can be corrected if misidentified)
        --   - base_fee_per_gas, blob_gas_used, excess_blob_gas (fee calculations - can be corrected)
        --   - builder_name, builder_censors, builder_entity, builder_category (enrichment can be updated)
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
            coalesce(rb.excess_blob_gas::varchar, ''),
            coalesce(bt.builder_name, ''),
            coalesce(bt.builder_censors, ''),
            coalesce(bt.builder_entity, ''),
            coalesce(bt.builder_category, '')
        )) as source_row_hash
-- Reference: flipside/raw/raw_ethereum_blocks.sql
-- No incremental filter here - hash-based filter below handles incremental logic
from raw_blocks rb
cross join chain_assignment c
left join builder_tags bt
    on lower(rb.miner) = bt.address  -- Normalize miner to match seed file (addresses already lowercase)
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh

