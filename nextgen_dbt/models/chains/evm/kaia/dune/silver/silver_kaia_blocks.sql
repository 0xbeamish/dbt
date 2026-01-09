{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    merge_exclude_columns=["block_number", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="KAIA"
) }}

-- Silver layer: Standardized blocks with computed metrics
-- Reads from Bronze, adds computed columns (block_burn), matches Ethereum schema exactly
-- Schema alignment: All columns must match Ethereum's Silver blocks schema

{% set lookback_days = var('lookback_days', 3) %}

with bronze_blocks as (
    -- Reference: dune/bronze/bronze_kaia_blocks.sql
    select * from {{ ref("bronze_kaia_blocks") }}
    where {{ date_based_incremental_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    -- Maintain exact column order to match Ethereum Silver blocks schema
    block_number,
    block_hash,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
    network,
    tx_count,
    size,
    miner,  -- Normalized to lowercase in Bronze
    mix_hash,
    extra_data,
    parent_hash,
    gas_used,
    gas_limit,
    base_fee_per_gas,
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
    -- Builder enrichment (carried forward from Bronze, null for Kaia)
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    -- Computed metrics
    gas_used * base_fee_per_gas as block_burn,
    -- Chain metadata (carried forward from Bronze)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    -- Carry forward metadata
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_blocks
where {{ hash_based_incremental_filter('block_number', hash_column='source_row_hash') }}

