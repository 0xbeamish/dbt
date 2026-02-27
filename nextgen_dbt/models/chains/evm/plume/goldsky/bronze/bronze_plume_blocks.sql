{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PLUME_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PLUME_SMALL', 'NEXTGEN_PLUME_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="PLUME",
    group="plume"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- Goldsky provides values as hex strings in RAW, convert to proper types here
-- No NULL-padding: Only columns that exist in RAW are output
-- No builder enrichment: Plume is not an Ethereum L1 (no MEV builder data)

with raw_blocks as (
    select * from {{ ref("raw_plume_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'plume'
        and is_current = true
),

converted_blocks as (
    select
        rb.block_number,
        rb.block_hash,
        rb.block_timestamp,
        rb.transaction_count,
        rb.miner,
        rb.extra_data,
        rb.parent_hash,
        rb.sha3_uncles,
        rb.state_root,
        rb.transactions_root,
        rb.logs_bloom,
        rb.id,
        -- Convert hex strings to numbers
        {{ goldsky_hex_to_number('rb.size') }}::number(38,0) as size_converted,
        {{ goldsky_hex_to_number('rb.gas_used') }}::number(38,0) as gas_used_converted,
        {{ goldsky_hex_to_number('rb.gas_limit') }}::number(38,0) as gas_limit_converted,
        {{ goldsky_hex_to_number('rb.base_fee_per_gas') }}::number(38,0) as base_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rb.difficulty') }}::number(38,0) as difficulty_converted,
        {{ goldsky_hex_to_number('rb.total_difficulty') }}::number(38,0) as total_difficulty_converted,
        {{ goldsky_hex_to_number('rb.nonce') }}::number(38,0) as nonce_converted
    from raw_blocks rb
)

select
    -- Core block fields (26-column Gold schema alignment)
    cb.block_number::number(38,0) as block_number,
    cb.block_hash::varchar(16777216) as block_hash,
    case when cb.block_number = 0 then coalesce(cb.block_timestamp, '1970-01-01'::timestamp_ntz) else cb.block_timestamp end as block_timestamp,  -- Genesis block (block 0) has no timestamp; epoch 0 sentinel
    case when cb.block_number = 0 then coalesce(cb.block_timestamp, '1970-01-01'::timestamp_ntz) else cb.block_timestamp end::date as block_date,
    cb.transaction_count::number(38,0) as transaction_count,
    cb.size_converted as size,
    lower(cb.miner)::varchar(16777216) as miner,
    cb.extra_data::varchar(16777216) as extra_data,
    cb.parent_hash::varchar(16777216) as parent_hash,
    cb.logs_bloom::varchar(16777216) as logs_bloom,
    cb.nonce_converted as nonce,
    cb.gas_used_converted as gas_used,
    cb.gas_limit_converted as gas_limit,
    cb.base_fee_per_gas_converted as base_fee_per_gas,
    null::varchar(16777216) as receipts_root,
    cb.state_root::varchar(16777216) as state_root,
    cb.transactions_root::varchar(16777216) as transactions_root,
    -- Computed metrics
    cb.gas_used_converted * cb.base_fee_per_gas_converted as block_burn,
    -- Non-universal fields packed into VARIANT
    object_construct_keep_null(
        'consensus', object_construct_keep_null(
            'difficulty', cb.difficulty_converted,
            'total_difficulty', cb.total_difficulty_converted,
            'sha3_uncles', cb.sha3_uncles::varchar(16777216)
        )
    )::variant as additional_chain_metadata,
    -- Source identifier
    cb.id as source_unique_id,
    -- Chain metadata
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    -- Metadata
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash: Mutable content fields only
    md5(concat_ws('|',
        coalesce(cb.transaction_count::varchar, ''),
        coalesce(cb.gas_used_converted::varchar, ''),
        coalesce(cb.gas_limit_converted::varchar, ''),
        coalesce(cb.size_converted::varchar, ''),
        coalesce(lower(cb.miner), ''),
        coalesce(cb.base_fee_per_gas_converted::varchar, '')
    )) as source_row_hash
from converted_blocks cb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
