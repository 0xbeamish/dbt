{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_LARGE', 'NEXTGEN_TON_XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_ton_blocks", false),
    database="BRONZE",
    schema="TON",
    group="ton"
) }}

{# Bronze layer: TON blocks derived at RAW — here we join chain_assignment
   and pack (workchain, shard, mc_block_seqno, tx_count) into
   additional_chain_metadata-adjacent explicit columns (the gold_schema
   for tvm/blocks surfaces them directly, not only in metadata).

   TON has no dedicated blocks feed; RAW derives from transactions via
   DISTINCT. block_number = seqno; workchain and shard are first-class
   columns because a TON block is uniquely identified by the tuple
   (workchain, shard, seqno) — seqno alone is NOT unique across shards. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ton'
        and is_current = true
),

raw_blocks as (
    select * from {{ ref("raw_ton_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date                        as block_date,
    r.seqno                                        as block_number,
    r.workchain,
    r.shard,
    r.mc_block_seqno,
    r.tx_count                                     as transaction_count,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'ton_index'                                    as source_system,
    concat_ws(':', r.workchain::varchar, r.shard::varchar, r.seqno::varchar) as source_unique_id,
    object_construct(
        'mc_block_seqno', r.mc_block_seqno,
        'shard',          r.shard
    )::variant                                     as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.workchain::varchar, ''),
        coalesce(r.shard::varchar, ''),
        coalesce(r.seqno::varchar, ''),
        coalesce(r.mc_block_seqno::varchar, ''),
        coalesce(r.tx_count::varchar, '')
    ))                                             as source_row_hash,
    current_timestamp::timestamp_ntz               as ingested_at,
    current_timestamp::timestamp_ntz               as updated_at
from raw_blocks r
cross join chain_assignment c
