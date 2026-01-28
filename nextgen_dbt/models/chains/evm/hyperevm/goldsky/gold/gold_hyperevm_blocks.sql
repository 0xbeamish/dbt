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
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_HYPEREVM_SMALL', 'NEXTGEN_HYPEREVM_XL')],
    database="GOLD",
    schema="HYPEREVM"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Silver layer deprecated - all schema alignment done in Bronze
-- Provides clean abstraction layer for unified/OUTPUTS consumption


with bronze_blocks as (
    -- Reference: goldsky/bronze/bronze_hyperevm_blocks.sql
    select * from {{ ref("bronze_hyperevm_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    block_number,
    block_hash,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    network,  -- From Bronze (null for Goldsky)
    tx_count,
    size,
    miner,
    mix_hash,  -- From Bronze (null for Goldsky)
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,  -- Null for HyperEVM (not provided by Goldsky)
    blob_gas_used,
    excess_blob_gas,
    difficulty,
    sha3_uncles,
    uncle_blocks,
    nonce,
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    parent_beacon_block_root,
    withdrawals,
    withdrawals_root,
    requests_hash,
    -- Builder enrichment (from Bronze, null for HyperEVM)
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    -- Computed metrics (from Bronze, null for HyperEVM since base_fee_per_gas is null)
    block_burn,
    -- Chain metadata (carried forward from Bronze)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    -- Carry forward metadata
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
