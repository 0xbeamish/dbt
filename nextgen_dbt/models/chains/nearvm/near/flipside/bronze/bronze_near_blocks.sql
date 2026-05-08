{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_NEAR_LARGE', 'NEXTGEN_NEAR_2XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_near_blocks", false),
    database="BRONZE",
    schema="NEAR",
    group="near"
) }}

{# Bronze layer: All NEAR blocks — no filter.
   3-day incremental lookback. Non-universal NEAR-specific fields (epoch_id,
   next_epoch_id, validator_reward, chunks_included, latest_protocol_version,
   gas_price_yocto, total_supply_yocto) go into additional_chain_metadata.
   Gold layer only exposes the 13 SVM-shaped columns from gold_schema.sql. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'near'
        and is_current = true
),

raw_blocks as (
    select * from {{ ref("raw_near_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date                 as block_date,
    r.block_id                              as block_number,
    r.block_hash,
    r.prev_hash                             as parent_block_hash,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside'                              as source_system,
    r.fact_blocks_id                        as source_unique_id,
    object_construct(
        'block_author',              r.block_author,
        'epoch_id',                  r.epoch_id,
        'next_epoch_id',             r.next_epoch_id,
        'gas_price_yocto',           r.gas_price,
        'total_supply_yocto',        r.total_supply,
        'validator_reward_yocto',    r.validator_reward,
        'chunks_included',           r.chunks_included,
        'latest_protocol_version',   r.latest_protocol_version
    )::variant                              as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.block_hash, ''),
        coalesce(r.prev_hash, ''),
        coalesce(r.block_author, ''),
        coalesce(r.epoch_id, '')
    ))                                      as source_row_hash,
    current_timestamp::timestamp_ntz        as ingested_at,
    current_timestamp::timestamp_ntz        as updated_at
from raw_blocks r
cross join chain_assignment c
