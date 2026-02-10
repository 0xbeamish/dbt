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
    snowflake_warehouse='NEXTGEN_SEI_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SEI_SMALL', 'NEXTGEN_SEI_XL')],
    database="BRONZE",
    schema="SEI"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- Schema alignment: Map Dune columns to standardized schema
-- Transformations: LOWER(), CONVERT_TIMEZONE(), null padding


with raw_blocks as (
    select * from {{ ref("raw_sei_blocks") }}
    -- Use DATE (DATE column) - easier and computed upstream
    where {{ build_date_cte_filter(
        date_column='DATE',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'sei'
        and is_current = true
)

select
    -- Schema alignment: Map Dune columns to standardized schema
    rb.NUMBER::number(38,0) as block_number,
    lower(rb.HASH_HEX)::varchar(16777216) as block_hash,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rb.TIME)::timestamp_ntz(9) as block_timestamp,
    rb.DATE::date as block_date,  -- Dune provides BLOCK_DATE directly (no computation needed)
    -- Null padding for missing columns
    null::varchar(7) as network,  -- Not provided by Dune
    null::number(18,0) as tx_count,  -- Must compute from transactions in downstream layers
    rb.SIZE::number(38,0) as size,
    -- Address normalization: lowercase miner address
    lower(rb.MINER_HEX)::varchar(16777216) as miner,
    -- Null padding for missing columns
    null::varchar(16777216) as mix_hash,  -- Not provided by Dune
    null::varchar(16777216) as extra_data,  -- Not provided by Dune
    lower(rb.PARENT_HASH_HEX)::varchar(16777216) as parent_hash,
    rb.GAS_USED::number(38,0) as gas_used,
    rb.GAS_LIMIT::number(38,0) as gas_limit,
    rb.BASE_FEE_PER_GAS::number(38,0) as base_fee_per_gas,
    -- Null padding for missing columns (EIP-4844 not applicable to Sei)
    null::number(38,0) as blob_gas_used,
    null::number(38,0) as excess_blob_gas,
    rb.DIFFICULTY::number(38,0) as difficulty,
    -- Null padding for missing columns
    null::varchar(16777216) as sha3_uncles,  -- Not provided by Dune
    null::variant as uncle_blocks,  -- Not provided by Dune
    -- Convert NONCE (hex string without 0x prefix) to number to match Ethereum schema
    try_to_number(rb.NONCE, 16)::number(38,0) as nonce,
    lower(rb.RECEIPTS_ROOT_HEX)::varchar(16777216) as receipts_root,
    lower(rb.STATE_ROOT_HEX)::varchar(16777216) as state_root,
    lower(rb.TRANSACTIONS_ROOT_HEX)::varchar(16777216) as transactions_root,
    -- Null padding for missing columns
    null::varchar(16777216) as logs_bloom,  -- Not provided by Dune
    null::varchar(16777216) as parent_beacon_block_root,  -- Not applicable to Sei
    null::variant as withdrawals,  -- Not provided by Dune
    null::varchar(16777216) as withdrawals_root,  -- Not provided by Dune
    null::varchar(16777216) as requests_hash,  -- Not provided by Dune
    -- Builder enrichment (not applicable to Sei - set to null)
    null::varchar(16777216) as builder_name,
    null::varchar(16777216) as builder_censors,
    null::varchar(16777216) as builder_entity,
    null::varchar(16777216) as builder_category,
    -- Computed metrics
    rb.GAS_USED * rb.BASE_FEE_PER_GAS as block_burn,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    -- INCLUDED (mutable/correctable content fields):
    --   - tx_count, gas_used, gas_limit, size (can be corrected by upstream providers)
    --   - miner (who mined it - can be corrected if misidentified)
    --   - base_fee_per_gas, blob_gas_used, excess_blob_gas (fee calculations - can be corrected)
    --   - builder_name, builder_censors, builder_entity, builder_category (enrichment can be updated)
    md5(concat_ws('|',
        coalesce(rb.GAS_USED::varchar, ''),
        coalesce(rb.GAS_LIMIT::varchar, ''),
        coalesce(rb.SIZE::varchar, ''),
        coalesce(lower(rb.MINER_HEX), ''),
        coalesce(rb.BASE_FEE_PER_GAS::varchar, '')
    )) as source_row_hash
-- Reference: dune/raw/raw_sei_blocks.sql
-- Timestamp filter applied on source (raw_blocks CTE) for performance
-- Hash-based filter below handles change detection
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
