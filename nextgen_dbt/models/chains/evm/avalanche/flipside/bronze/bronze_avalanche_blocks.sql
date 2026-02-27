{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_AVALANCHE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_AVALANCHE_SMALL', 'NEXTGEN_AVALANCHE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="AVALANCHE",
    group="avalanche"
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
        -- Core block fields (26-column Gold schema alignment)
        rb.block_number,
        rb.block_hash,
        rb.block_timestamp,
        rb.block_timestamp::date as block_date,
        rb.tx_count as transaction_count,
        rb.size,
        lower(rb.miner) as miner,
        rb.extra_data,
        rb.parent_hash,
        rb.logs_bloom,
        rb.nonce,
        rb.gas_used,
        rb.gas_limit,
        rb.base_fee_per_gas,
        rb.receipts_root,
        rb.state_root,
        rb.transactions_root,
        rb.gas_used * rb.base_fee_per_gas as block_burn,
        -- Non-universal columns packed into additional_chain_metadata
        -- Domains: blobs (EIP-4844), consensus (PoW fields + beacon root), c_chain_data (Avalanche Coreth extensions)
        -- No builder_enrichment domain (Ethereum only)
        object_construct_keep_null(
            'blobs', object_construct_keep_null(
                'blob_gas_used', rb.blob_gas_used,
                'excess_blob_gas', rb.excess_blob_gas
            ),
            'consensus', object_construct_keep_null(
                'difficulty', rb.difficulty,
                'total_difficulty', rb.total_difficulty,
                'mix_hash', rb.mix_hash,
                'sha3_uncles', rb.sha3_uncles,
                'uncle_blocks', rb.uncle_blocks,
                'parent_beacon_block_root', rb.parent_beacon_block_root
            ),
            'c_chain_data', object_construct_keep_null(
                'block_gas_cost', rb.block_gas_cost,
                'block_extra_data', rb.block_extra_data,
                'ext_data_hash', rb.ext_data_hash,
                'ext_data_gas_used', rb.ext_data_gas_used
            )
        )::variant as additional_chain_metadata,
        rb.fact_blocks_id as source_unique_id,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,
        c.chain,
        c.vm_type,
        -- Metadata
        'flipside' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash: mutable/correctable fields only (unchanged from before VARIANT packing)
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
