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
    snowflake_warehouse='NEXTGEN_UNICHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_SMALL', 'NEXTGEN_UNICHAIN_XL')],
    database="BRONZE",
    schema="UNICHAIN"
) }}

-- Bronze layer: Normalize raw blocks + address normalization + row hashing
-- Goldsky provides all values as strings (VARCHAR) in RAW, convert to proper types here


with raw_blocks as (
    select * from {{ ref("raw_unichain_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'unichain'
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
        rb.withdrawals_root,
        rb.logs_bloom,
        -- Convert hex strings to numbers
        {{ goldsky_hex_to_number('rb.size') }}::number(38,0) as size_converted,
        {{ goldsky_hex_to_number('rb.gas_used') }}::number(38,0) as gas_used_converted,
        {{ goldsky_hex_to_number('rb.gas_limit') }}::number(38,0) as gas_limit_converted,
        {{ goldsky_hex_to_number('rb.base_fee_per_gas') }}::number(38,0) as base_fee_per_gas_converted,
        {{ goldsky_hex_to_number('rb.difficulty') }}::number(38,0) as difficulty_converted,
        {{ goldsky_hex_to_number('rb.nonce') }}::number(38,0) as nonce_converted
    from raw_blocks rb
)

select
    cb.block_number::number(38,0) as block_number,
    cb.block_hash::varchar(16777216) as block_hash,
    cb.block_timestamp::timestamp_ntz as block_timestamp,
    cb.block_timestamp::date as block_date,
    cb.transaction_count::number(38,0) as tx_count,
    cb.size_converted as size,
    lower(cb.miner)::varchar(16777216) as miner,
    cb.extra_data::varchar(16777216) as extra_data,
    cb.parent_hash::varchar(16777216) as parent_hash,
    cb.gas_used_converted as gas_used,
    cb.gas_limit_converted as gas_limit,
    cb.base_fee_per_gas_converted as base_fee_per_gas,
    null::number(38,0) as blob_gas_used,
    null::number(38,0) as excess_blob_gas,
    cb.difficulty_converted as difficulty,
    cb.sha3_uncles::varchar(16777216) as sha3_uncles,
    null::variant as uncle_blocks,
    cb.nonce_converted as nonce,
    -- receipts_root not provided by Goldsky blocks parquet - NULL-pad
    null::varchar(16777216) as receipts_root,
    cb.state_root::varchar(16777216) as state_root,
    cb.transactions_root::varchar(16777216) as transactions_root,
    cb.logs_bloom::varchar(16777216) as logs_bloom,
    null::varchar(16777216) as parent_beacon_block_root,
    null::variant as withdrawals,
    cb.withdrawals_root::varchar(16777216) as withdrawals_root,
    null::varchar(16777216) as requests_hash,
    null::varchar(16777216) as network,
    null::varchar(16777216) as mix_hash,
    -- Builder enrichment (Ethereum-specific, NULL for Unichain)
    null::varchar(16777216) as builder_name,
    null::varchar(16777216) as builder_censors,
    null::varchar(16777216) as builder_entity,
    null::varchar(16777216) as builder_category,
    -- Computed metrics
    cb.gas_used_converted * cb.base_fee_per_gas_converted as block_burn,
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
