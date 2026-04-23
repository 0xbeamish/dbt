{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_SOLANA_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_LARGE', 'NEXTGEN_SOLANA_XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_solana_blocks", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: All Solana blocks/slots — no filter.
   LARGE incremental / XL full refresh — sized to match Chris's SVM Bronze
   floor (minimum LARGE, never SMALL) until we have measured runtimes. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
        and is_current = true
),

raw_blocks as (
    select * from {{ ref("raw_solana_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date as block_date,
    r.block_id as block_number,
    r.block_hash,
    r.previous_block_hash as parent_block_hash,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    r.fact_blocks_id as source_unique_id,
    object_construct()::variant as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.block_hash, ''),
        coalesce(r.previous_block_hash, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_blocks r
cross join chain_assignment c
