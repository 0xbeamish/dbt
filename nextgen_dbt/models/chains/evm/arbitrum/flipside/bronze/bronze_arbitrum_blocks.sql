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
    snowflake_warehouse='NEXTGEN_ARBITRUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_SMALL', 'NEXTGEN_ARBITRUM_XL')],
    database="BRONZE",
    schema="ARBITRUM"
) }}

-- Standardized Bronze schema: no NULL-padding, additional_chain_metadata for chain-specific fields
-- Note: Arbitrum does not have builder tags like Ethereum (no MEV builder enrichment)


with raw_blocks as (
    select * from {{ ref("raw_arbitrum_blocks") }}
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
    where chain = 'arbitrum'
        and is_current = true
)

select
        -- Standardized Bronze schema: no NULL-padding, additional_chain_metadata for chain-specific fields
        rb.block_number,
        rb.block_hash,
        rb.block_timestamp,
        rb.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        rb.tx_count as transaction_count,
        rb.network,
        rb.size,
        -- Address normalization: lowercase miner/builder address
        lower(rb.miner) as miner,
        rb.mix_hash,
        rb.extra_data,
        rb.parent_hash,
        rb.gas_used,
        rb.gas_limit,
        rb.base_fee_per_gas,
        rb.difficulty,
        rb.total_difficulty,
        rb.sha3_uncles,
        rb.uncle_blocks,
        rb.nonce,
        rb.receipts_root,
        rb.state_root,
        rb.transactions_root,
        rb.logs_bloom,
        rb.fact_blocks_id as source_unique_id,
        -- Arbitrum L2 sequencer-specific fields not in standard EVM block header.
        -- Packed into additional_chain_metadata with sequencer_data domain to preserve
        -- chain-specific data without polluting the universal schema.
        -- Access pattern: additional_chain_metadata:sequencer_data:send_count
        object_construct_keep_null(
            'sequencer_data', object_construct_keep_null(
                'send_count', rb.send_count,
                'send_root', rb.send_root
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
        md5(concat_ws('|',
            coalesce(rb.tx_count::varchar, ''),
            coalesce(rb.gas_used::varchar, ''),
            coalesce(rb.gas_limit::varchar, ''),
            coalesce(rb.size::varchar, ''),
            coalesce(lower(rb.miner), ''),
            coalesce(rb.base_fee_per_gas::varchar, '')
        )) as source_row_hash
-- Reference: flipside/raw/raw_arbitrum_blocks.sql
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
