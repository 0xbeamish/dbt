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
    snowflake_warehouse='NEXTGEN_UNICHAIN_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_SMALL', 'NEXTGEN_UNICHAIN_XL')],
    database="GOLD",
    schema="UNICHAIN"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Silver layer deprecated - all schema alignment done in Bronze


with bronze_blocks as (
    select * from {{ ref("bronze_unichain_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    network,
    tx_count,
    size,
    miner,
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
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    block_burn,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
