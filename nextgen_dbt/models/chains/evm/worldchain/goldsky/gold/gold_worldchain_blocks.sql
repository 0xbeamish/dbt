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
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_SMALL', 'NEXTGEN_WORLDCHAIN_XL')],
    database="GOLD",
    schema="WORLDCHAIN"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Silver layer deprecated - all schema alignment done in Bronze
-- Provides clean abstraction layer for unified/OUTPUTS consumption


with bronze_blocks as (
    -- Reference: goldsky/bronze/bronze_worldchain_blocks.sql
    select * from {{ ref("bronze_worldchain_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    -- Block Identity (4)
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    -- Block Metrics (2)
    transaction_count,
    size,
    -- Block Producer (1)
    miner,
    -- Block Header Fields (3)
    null::varchar as mix_hash,  -- NULL-padded: not available for Worldchain
    extra_data,
    parent_hash,
    -- Gas Economics (5)
    gas_used,
    gas_limit,
    base_fee_per_gas,
    null::number(38,0) as blob_gas_used,  -- NULL-padded: not available for Worldchain
    null::number(38,0) as excess_blob_gas,  -- NULL-padded: not available for Worldchain
    -- PoW/Consensus (5)
    difficulty,
    total_difficulty,
    sha3_uncles,
    null::variant as uncle_blocks,  -- NULL-padded: not available for Worldchain
    nonce,
    -- State Proofs (4)
    null::varchar as receipts_root,  -- NULL-padded: not available for Worldchain
    state_root,
    transactions_root,
    logs_bloom,
    -- Post-Merge / Modern EIPs (4)
    null::varchar as parent_beacon_block_root,  -- NULL-padded: not available for Worldchain
    null::variant as withdrawals,  -- NULL-padded: not available for Worldchain
    withdrawals_root,
    null::varchar as requests_hash,  -- NULL-padded: not available for Worldchain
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
-- Returns hash check on incremental, 1=1 on --full-refresh
