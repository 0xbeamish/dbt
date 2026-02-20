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
    snowflake_warehouse='NEXTGEN_MONAD_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MONAD_SMALL', 'NEXTGEN_MONAD_XL')],
    database="GOLD",
    schema="MONAD"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Passes through Bronze columns minus pipeline internals (source_unique_id)
-- Monad has real blob fields and parent_beacon_block_root from Dune (not NULL-padded)


with bronze_blocks as (
    select * from {{ ref("bronze_monad_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    -- Block Identity (4)
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    -- Block Metrics (2)
    null::number(38,0) as transaction_count,  -- NULL-padded: Dune blocks table doesn't provide transaction count
    size,
    -- Block Producer (1)
    miner,
    -- Block Header Fields (3)
    null::varchar as mix_hash,  -- NULL-padded: not available in Dune
    null::varchar as extra_data,  -- NULL-padded: not available in Dune
    parent_hash,
    -- Gas Economics (5)
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,  -- Real data from Dune (not NULL-padded)
    excess_blob_gas,  -- Real data from Dune (not NULL-padded)
    -- PoW/Consensus (5)
    difficulty,
    total_difficulty,
    null::varchar as sha3_uncles,  -- NULL-padded: not available in Dune
    null::variant as uncle_blocks,  -- NULL-padded: not available in Dune
    nonce,
    -- State Proofs (4)
    receipts_root,
    state_root,
    transactions_root,
    null::varchar as logs_bloom,  -- NULL-padded: not available in Dune
    -- Post-Merge / Modern EIPs (4)
    parent_beacon_block_root,  -- Real data from Dune (not NULL-padded)
    null::variant as withdrawals,  -- NULL-padded: not available in Dune
    null::varchar as withdrawals_root,  -- NULL-padded: not available in Dune
    null::varchar as requests_hash,  -- NULL-padded: not available in Dune
    -- Chain-Specific Metadata (1)
    additional_chain_metadata,
    -- Builder Enrichment (4)
    'Unknown' as builder_name,
    'Non-Censoring' as builder_censors,
    'Unknown' as builder_entity,
    'Block Proposer' as builder_category,
    -- Computed Metrics (1)
    block_burn,
    -- Chain Metadata (4)
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    -- Pipeline Metadata (3)
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
