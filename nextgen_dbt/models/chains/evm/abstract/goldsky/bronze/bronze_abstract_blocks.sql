{% set lookback_days = var('lookback_days', 3) %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    database="BRONZE",
    schema="ABSTRACT"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here


with raw_blocks as (
    select * from {{ ref("raw_abstract_blocks") }}
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}

    {% endif %}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id, -- surrogate key of chain and vm_type
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'abstract'
        and is_current = true
)

select
    -- Schema alignment: Map Goldsky columns to standardized schema
    rb.number::number(38,0) as block_number,
    rb.hash::varchar(16777216) as block_hash,
    rb.block_timestamp::timestamp_ntz as block_timestamp,
    rb.block_timestamp::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
    rb.transaction_count::number(38,0) as tx_count,  -- Standardized naming
    -- Handle hex strings (0x prefix) and decimal strings for size
    coalesce(
        case
            when rb.size is null or trim(rb.size) = '' then null
            when upper(trim(rb.size)) like '0X%' then try_to_number(trim(rb.size), 16)
            else try_cast(trim(rb.size) as number)
        end,
        0
    )::number(38,0) as size,
    -- Address normalization: lowercase miner address
    lower(rb.miner)::varchar(16777216) as miner,
    rb.extra_data::varchar(16777216) as extra_data,
    rb.parent_hash::varchar(16777216) as parent_hash,
    -- Handle hex strings (0x prefix) and decimal strings for gas_used
    -- try_cast() doesn't handle hex strings, so we need to handle both cases
    coalesce(
        case
            when rb.gas_used is null or trim(rb.gas_used) = '' then null
            when upper(trim(rb.gas_used)) like '0X%' then try_to_number(trim(rb.gas_used), 16)
            else try_cast(trim(rb.gas_used) as number)
        end,
        0
    )::number(38,0) as gas_used,
    -- Handle hex strings (0x prefix) and decimal strings for gas_limit
    coalesce(
        case
            when rb.gas_limit is null or trim(rb.gas_limit) = '' then null
            when upper(trim(rb.gas_limit)) like '0X%' then try_to_number(trim(rb.gas_limit), 16)
            else try_cast(trim(rb.gas_limit) as number)
        end,
        0
    )::number(38,0) as gas_limit,
    -- base_fee_per_gas: Goldsky provides as string, handle hex strings (0x prefix) and decimal
    coalesce(
        case
            when rb.base_fee_per_gas is null or trim(rb.base_fee_per_gas) = '' then null
            when upper(trim(rb.base_fee_per_gas)) like '0X%' then try_to_number(trim(rb.base_fee_per_gas), 16)
            else try_cast(trim(rb.base_fee_per_gas) as number)
        end,
        0
    )::number(38,0) as base_fee_per_gas,
    null::number(38,0) as blob_gas_used,  -- Not provided by Goldsky
    null::number(38,0) as excess_blob_gas,  -- Not provided by Goldsky
    -- Handle hex strings (0x prefix) and decimal strings for difficulty
    coalesce(
        case
            when rb.difficulty is null or trim(rb.difficulty) = '' then null
            when upper(trim(rb.difficulty)) like '0X%' then try_to_number(trim(rb.difficulty), 16)
            else try_cast(trim(rb.difficulty) as number)
        end,
        0
    )::number(38,0) as difficulty,
    rb.sha3_uncles::varchar(16777216) as sha3_uncles,
    null::variant as uncle_blocks,  -- Not provided by Goldsky
    -- Convert nonce (hex string with 0x prefix) to number to match Ethereum/Kaia schema
    coalesce(
        case
            when rb.nonce is null or trim(rb.nonce) = '' then null
            when upper(trim(rb.nonce)) like '0X%' then try_to_number(trim(rb.nonce), 16)
            else try_cast(trim(rb.nonce) as number)
        end,
        0
    )::number(38,0) as nonce,
    null::varchar(16777216) as receipts_root,  -- Not provided by Goldsky
    rb.state_root::varchar(16777216) as state_root,
    null::varchar(16777216) as transactions_root,  -- Not provided by Goldsky
    rb.logs_bloom::varchar(16777216) as logs_bloom,
    null::varchar(16777216) as parent_beacon_block_root,  -- Not provided by Goldsky (Ethereum-specific)
    null::variant as withdrawals,  -- Not provided by Goldsky
    null::varchar(16777216) as withdrawals_root,  -- Not provided by Goldsky
    null::varchar(16777216) as requests_hash,  -- Not provided by Goldsky
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    c.chain,  -- Chain name for filtering
    c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Hash only mutable/correctable fields for change detection
    -- Excluded: Immutable blockchain data (block_number, block_hash, timestamps, merkle roots, header fields), metadata (ingested_at, updated_at, computed fields)
    -- Included: Mutable content (tx_count, gas_used/limit, size, miner, base_fee_per_gas, blob gas fields)
    md5(concat_ws('|',
        coalesce(rb.transaction_count::varchar, ''),
        coalesce(coalesce(
            case
                when upper(trim(rb.gas_used)) like '0X%' then try_to_number(trim(rb.gas_used), 16)
                else try_cast(trim(rb.gas_used) as number)
            end,
            0
        )::varchar, ''),
        coalesce(coalesce(
            case
                when upper(trim(rb.gas_limit)) like '0X%' then try_to_number(trim(rb.gas_limit), 16)
                else try_cast(trim(rb.gas_limit) as number)
            end,
            0
        )::varchar, ''),
        coalesce(coalesce(
            case
                when upper(trim(rb.size)) like '0X%' then try_to_number(trim(rb.size), 16)
                else try_cast(trim(rb.size) as number)
            end,
            0
        )::varchar, ''),
        coalesce(lower(rb.miner), ''),
        coalesce(coalesce(
            case
                when upper(trim(rb.base_fee_per_gas)) like '0X%' then try_to_number(trim(rb.base_fee_per_gas), 16)
                else try_cast(trim(rb.base_fee_per_gas) as number)
            end,
            0
        )::varchar, '')
    )) as source_row_hash
-- Reference: goldsky/raw/raw_abstract_blocks.sql
-- Date-based incremental filter applied on source (raw_blocks CTE) for performance
-- Hash-based filter below handles change detection
from raw_blocks rb
cross join chain_assignment c
{% if not is_incremental() %}

where 1=1

{% else %}

where {{ build_hash_based_filter('block_number', hash_column='source_row_hash') }}

{% endif %}

