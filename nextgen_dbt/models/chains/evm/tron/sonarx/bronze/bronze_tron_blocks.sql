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
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')],
    database="BRONZE",
    schema="TRON"
) }}

{# Bronze layer: SonarX normalization for Tron blocks
   - Map SonarX BLOCKS columns to standardized nextgen blocks schema
   - Tron uses DPoS consensus (no gas, no PoW/PoS fields) → many columns NULL-padded
   - WITNESS_ADDRESS is Tron T-prefix format (only format available for blocks)
   - Pack Tron-specific fields (energy, bandwidth, trx_burned) into additional_chain_metadata
#}

with raw_blocks as (
    select * from {{ ref("raw_tron_blocks") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'tron'
        and is_current = true
)

select
    rb.block_number::number(38,0) as block_number,
    rb.block_hash::varchar(16777216) as block_hash,
    rb.datetime::timestamp_ntz as block_timestamp,
    rb.datetime::date as block_date,
    rb.transactions_count::number(38,0) as transaction_count,
    {# Tron does not report block size #}
    null::number(38,0) as size,
    {# WITNESS_ADDRESS is T-prefix format — SonarX only provides T-prefix for block witnesses.
       This means miner will be a T-prefix address (not 0x EVM format) in the unified layer.
       Does not cause issues: miner is display-only, not used for joins or lookups. #}
    lower(rb.witness_address)::varchar(16777216) as miner,
    null::varchar(16777216) as extra_data,
    rb.parent_hash::varchar(16777216) as parent_hash,
    null::varchar(16777216) as logs_bloom,
    {# Tron DPoS has no nonce concept #}
    null::number(38,0) as nonce,
    {# Tron uses Energy/Bandwidth instead of gas — NULL-pad gas fields #}
    null::number(38,0) as gas_used,
    null::number(38,0) as gas_limit,
    null::number(38,0) as base_fee_per_gas,
    null::varchar(16777216) as receipts_root,
    null::varchar(16777216) as state_root,
    rb.tx_trie_root::varchar(16777216) as transactions_root,
    {# block_burn: SonarX provides trx_burned in TRX (human-readable). Multiply by 1e6
       to convert to Sun (smallest unit) for cross-chain consistency with Ethereum's Wei.
       Tron burns TRX via bandwidth/energy fees (not EIP-1559). #}
    round(rb.trx_burned * 1e6)::number(38,0) as block_burn,
    {# Pack Tron-specific block data into additional_chain_metadata #}
    object_construct_keep_null(
        'tron_consensus', object_construct_keep_null(
            'version', rb.version,
            'witness_signature', rb.witness_signature,
            'is_reorg', rb.is_reorg
        ),
        'tron_resources', object_construct_keep_null(
            'bandwidth_consumption', rb.bandwidth_consumption,
            'energy_consumption', rb.energy_consumption
        )
    )::variant as additional_chain_metadata,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'sonarx' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    md5(concat_ws('|',
        coalesce(rb.transactions_count::varchar, ''),
        coalesce(lower(rb.witness_address), ''),
        coalesce(rb.trx_burned::varchar, ''),
        coalesce(rb.bandwidth_consumption::varchar, ''),
        coalesce(rb.energy_consumption::varchar, '')
    )) as source_row_hash
from raw_blocks rb
cross join chain_assignment c
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
