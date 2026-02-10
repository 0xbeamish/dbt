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
    snowflake_warehouse='NEXTGEN_POLYGON_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_POLYGON_SMALL', 'NEXTGEN_POLYGON_XL')],
    database="BRONZE",
    schema="POLYGON"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- Note: Polygon does not have builder tags like Ethereum (no MEV builder enrichment)


with raw_blocks as (
    select * from {{ ref("raw_polygon_blocks") }}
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
    where chain = 'polygon'
        and is_current = true
)

select
        -- Keep same schema as RAW, only perform renames (maintain column order from CSV)
        rb.block_number,
        rb.block_hash,
        rb.block_timestamp,
        rb.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        rb.network,
        rb.tx_count,
        rb.size,
        -- Address normalization: lowercase miner/builder address
        lower(rb.miner) as miner,
        rb.mix_hash,
        rb.extra_data,
        rb.parent_hash,
        rb.gas_used,
        rb.gas_limit,
        rb.base_fee_per_gas,
        -- EIP-4844 blob columns - NULL for Polygon (not supported)
        null::number(38,0) as blob_gas_used,
        null::number(38,0) as excess_blob_gas,
        rb.difficulty,
        rb.sha3_uncles,
        rb.uncle_blocks,
        rb.nonce,
        rb.receipts_root,
        rb.state_root,
        rb.transactions_root,
        rb.logs_bloom,
        -- Beacon Chain columns - NULL for Polygon (no Beacon Chain)
        null::varchar(16777216) as parent_beacon_block_root,
        null::variant as withdrawals,
        null::varchar(16777216) as withdrawals_root,
        -- Prague upgrade - NULL for Polygon (not supported)
        null::varchar(16777216) as requests_hash,
        rb.fact_blocks_id,
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Builder enrichment (Polygon does not have MEV builder tags like Ethereum)
        'Unknown' as builder_name,
        'Non-Censoring' as builder_censors,
        'Unknown' as builder_entity,
        'Block Proposer' as builder_category,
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
-- Reference: flipside/raw/raw_polygon_blocks.sql
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
