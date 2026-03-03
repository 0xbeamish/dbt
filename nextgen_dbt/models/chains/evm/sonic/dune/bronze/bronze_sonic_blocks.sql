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
    full_refresh=var("allow_full_refresh_chains", false),
    snowflake_warehouse='NEXTGEN_SONIC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SONIC_SMALL', 'NEXTGEN_SONIC_XL')],
    database="BRONZE",
    schema="SONIC",
    group="sonic"
) }}

-- Bronze layer: Provider normalization (Dune) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Dune NONCE_HEX is hex string with 0x prefix - converted to number via hex format pattern
-- Sonic has blob fields and beacon fields packed into additional_chain_metadata
-- Sonic HAS state_root, transactions_root, receipts_root (mapped normally, no NULL-pad)


with raw_blocks as (
    select * from {{ ref("raw_sonic_blocks") }}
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
    where chain = 'sonic'
        and is_current = true
)

select
    -- Core block fields (26-column Gold schema alignment)
    rb.NUMBER::number(38,0) as block_number,
    lower(rb.HASH_HEX)::varchar(16777216) as block_hash,
    CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', rb.TIME)::timestamp_ntz(9) as block_timestamp,
    rb.DATE::date as block_date,
    null::number(38,0) as transaction_count,  -- NULL-pad: Dune blocks don't include tx count
    rb.SIZE::number(38,0) as size,
    lower(rb.MINER_HEX)::varchar(16777216) as miner,
    null::varchar(16777216) as extra_data,  -- NULL-pad: Dune blocks don't include extra_data
    lower(rb.PARENT_HASH_HEX)::varchar(16777216) as parent_hash,
    null::varchar(16777216) as logs_bloom,  -- NULL-pad: Dune blocks don't include logs_bloom
    -- BUG FIX: Original used try_to_number(rb.NONCE, 16) where 16 is PRECISION not base-16.
    -- This silently returned NULL for all rows. Dune NONCE_HEX is '0x'-prefixed hex string.
    -- Strip '0x', ltrim leading zeros, then use repeat('X', length) hex format pattern
    -- (same pattern as bronze_sonic_transactions.sql converted_values CTE).
    coalesce(
        try_to_number(
            nullif(ltrim(nullif(trim(replace(rb.NONCE_HEX, '0x', '')), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(replace(rb.NONCE_HEX, '0x', '')), ''), '0'), '')), 1))
        ),
        0
    )::number(38,0) as nonce,
    rb.GAS_USED::number(38,0) as gas_used,
    rb.GAS_LIMIT::number(38,0) as gas_limit,
    rb.BASE_FEE_PER_GAS::number(38,0) as base_fee_per_gas,
    lower(rb.RECEIPTS_ROOT_HEX)::varchar(16777216) as receipts_root,
    lower(rb.STATE_ROOT_HEX)::varchar(16777216) as state_root,
    lower(rb.TRANSACTIONS_ROOT_HEX)::varchar(16777216) as transactions_root,
    -- Computed metrics
    rb.GAS_USED * rb.BASE_FEE_PER_GAS as block_burn,
    -- Packed into additional_chain_metadata (dropped from top-level):
    -- consensus: difficulty, total_difficulty | blobs: blob_gas_used, excess_blob_gas | beacon: parent_beacon_block_root
    object_construct_keep_null(
        'consensus', object_construct_keep_null(
            'difficulty', rb.DIFFICULTY,
            'total_difficulty', rb.TOTAL_DIFFICULTY
        ),
        'blobs', object_construct_keep_null(
            'blob_gas_used', rb.BLOB_GAS_USED,
            'excess_blob_gas', rb.EXCESS_BLOB_GAS
        ),
        'beacon', object_construct_keep_null(
            'parent_beacon_block_root', lower(rb.PARENT_BEACON_BLOCK_ROOT_HEX)
        )
    )::variant as additional_chain_metadata,
    lower(rb.HASH_HEX)::varchar(16777216) as source_unique_id,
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
    --
    -- EXCLUDED (metadata/tracking columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - source_unique_id, additional_chain_metadata
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - gas_used, gas_limit, size (can be corrected by upstream providers)
    --   - miner (who mined it - can be corrected if misidentified)
    --   - base_fee_per_gas (fee calculations - can be corrected)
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
