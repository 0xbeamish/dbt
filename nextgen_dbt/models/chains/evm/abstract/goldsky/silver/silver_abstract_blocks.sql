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
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    database="SILVER",
    schema="ABSTRACT"
) }}

-- Silver layer: Standardized blocks
-- Schema standardization done 100% in Bronze layer
-- Silver only passes through Bronze data (no enrichment needed for blocks)
-- Matches Ethereum Silver blocks schema (with null padding for missing fields)


with bronze_blocks as (
    -- Reference: goldsky/bronze/bronze_abstract_blocks.sql
    select * from {{ ref("bronze_abstract_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
)

select
    -- Explicit schema selection for clarity - matches Ethereum Silver blocks schema
    -- Column order matches Bronze, with null padding for Ethereum-specific fields
    block_number,
    block_hash,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    null::varchar(16777216) as network,  -- Not provided by Goldsky (defaults to 'mainnet' conceptually)
    tx_count,
    size,
    miner,
    null::varchar(16777216) as mix_hash,  -- Not provided by Goldsky
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
    blob_gas_used,  -- Null for Abstract (EIP-4844 not applicable)
    excess_blob_gas,  -- Null for Abstract (EIP-4844 not applicable)
    difficulty,
    sha3_uncles,
    uncle_blocks,  -- Null for Abstract
    nonce,
    receipts_root,  -- Null for Abstract (not provided by Goldsky)
    state_root,
    transactions_root,  -- Null for Abstract (not provided by Goldsky)
    logs_bloom,
    parent_beacon_block_root,  -- Null for Abstract (Ethereum-specific)
    withdrawals,  -- Null for Abstract (Ethereum-specific)
    withdrawals_root,  -- Null for Abstract (Ethereum-specific)
    requests_hash,  -- Null for Abstract (Ethereum-specific)
    -- Builder enrichment (Ethereum-specific, NULL for Abstract)
    null::varchar(16777216) as builder_name,
    null::varchar(16777216) as builder_censors,
    null::varchar(16777216) as builder_entity,
    null::varchar(16777216) as builder_category,
    -- Computed metrics (match Ethereum/Kaia computation pattern for type consistency)
    gas_used * base_fee_per_gas as block_burn,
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

