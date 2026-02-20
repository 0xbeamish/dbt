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
    snowflake_warehouse='NEXTGEN_MONAD_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MONAD_SMALL', 'NEXTGEN_MONAD_XL')],
    database="BRONZE",
    schema="MONAD"
) }}

-- Bronze layer: Provider normalization (Dune) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Dune NONCE_HEX is hex string with 0x prefix - converted to number via hex format pattern
-- Monad L1 blocks include EIP-4844 blob fields and parent_beacon_block_root from Dune


with raw_blocks as (
    select * from {{ ref("raw_monad_blocks") }}
    where {{ build_date_cte_filter(
        date_column='DATE',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'monad'
        and is_current = true
)

select
    -- Standardized Bronze schema: no NULL-padding, additional_chain_metadata for chain-specific fields
    rb.NUMBER::number(38,0) as block_number,
    lower(rb.HASH_HEX)::varchar(16777216) as block_hash,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rb.TIME)::timestamp_ntz(9) as block_timestamp,
    rb.DATE::date as block_date,
    rb.SIZE::number(38,0) as size,
    lower(rb.MINER_HEX)::varchar(16777216) as miner,
    lower(rb.PARENT_HASH_HEX)::varchar(16777216) as parent_hash,
    rb.GAS_USED::number(38,0) as gas_used,
    rb.GAS_LIMIT::number(38,0) as gas_limit,
    rb.BASE_FEE_PER_GAS::number(38,0) as base_fee_per_gas,
    rb.DIFFICULTY::number(38,0) as difficulty,
    rb.TOTAL_DIFFICULTY::number(38,0) as total_difficulty,
    -- Nonce hex-to-number conversion: Dune NONCE_HEX is '0x'-prefixed hex string.
    -- Strip '0x', ltrim leading zeros, then use repeat('X', length) hex format pattern.
    coalesce(
        try_to_number(
            nullif(ltrim(nullif(trim(replace(rb.NONCE_HEX, '0x', '')), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(replace(rb.NONCE_HEX, '0x', '')), ''), '0'), '')), 1))
        ),
        0
    )::number(38,0) as nonce,
    lower(rb.RECEIPTS_ROOT_HEX)::varchar(16777216) as receipts_root,
    lower(rb.STATE_ROOT_HEX)::varchar(16777216) as state_root,
    lower(rb.TRANSACTIONS_ROOT_HEX)::varchar(16777216) as transactions_root,
    -- EIP-4844 blob fields (real data from Dune, not NULL-padded)
    rb.BLOB_GAS_USED::number(38,0) as blob_gas_used,
    rb.EXCESS_BLOB_GAS::number(38,0) as excess_blob_gas,
    -- Post-merge beacon chain root
    lower(rb.PARENT_BEACON_BLOCK_ROOT_HEX)::varchar(16777216) as parent_beacon_block_root,
    lower(rb.HASH_HEX)::varchar(16777216) as source_unique_id,
    -- Monad L1 blocks have no chain-specific metadata beyond universal block header fields.
    null::variant as additional_chain_metadata,
    -- Computed metrics
    rb.GAS_USED * rb.BASE_FEE_PER_GAS as block_burn,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    -- Metadata
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    --
    -- EXCLUDED (immutable blockchain data - never changes once block is finalized):
    --   - block_number (unique key), block_hash, block_timestamp, block_date
    --   - parent_hash, difficulty, total_difficulty, nonce (immutable block header fields)
    --   - receipts_root, state_root, transactions_root (immutable Merkle roots)
    --   - parent_beacon_block_root (immutable)
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - source_unique_id, additional_chain_metadata
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - gas_used, gas_limit, size (can be corrected by upstream providers)
    --   - miner (who mined it - can be corrected if misidentified)
    --   - base_fee_per_gas (fee calculations - can be corrected)
    --   - blob_gas_used, excess_blob_gas (can be corrected)
    md5(concat_ws('|',
        coalesce(rb.GAS_USED::varchar, ''),
        coalesce(rb.GAS_LIMIT::varchar, ''),
        coalesce(rb.SIZE::varchar, ''),
        coalesce(lower(rb.MINER_HEX), ''),
        coalesce(rb.BASE_FEE_PER_GAS::varchar, ''),
        coalesce(rb.BLOB_GAS_USED::varchar, ''),
        coalesce(rb.EXCESS_BLOB_GAS::varchar, '')
    )) as source_row_hash
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
