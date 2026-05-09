{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="BRONZE",
    schema="APTOS"
) }}

{# Bronze layer: Normalize Flipside Aptos blocks to movevm gold schema
   - Map BLOCK_NUMBER → block_number, BLOCK_TIMESTAMP → block_timestamp
   - Aptos has no block_hash-addressed proposer like Cosmos; FIRST_VERSION/LAST_VERSION
     are the Aptos-specific fields (Move global tx version range within the pseudo-block)
   - Cross join with gold_chains_metadata for artemis_chain_id (aptos is already seeded)
   - MoveVM addresses are hex — no mixed-case concerns; pass block_hash through
#}

with raw_blocks as (
    select * from {{ ref("raw_aptos_blocks") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'aptos'
        and is_current = true
)

select
    rb.block_number::number(38,0) as block_number,
    rb.block_hash::varchar as block_hash,
    rb.block_timestamp::timestamp_ntz as block_timestamp,
    rb.block_timestamp::date as block_date,
    rb.tx_count::number(38,0) as transaction_count,
    rb.first_version::number(38,0) as first_version,
    rb.last_version::number(38,0) as last_version,
    object_construct(
        'fact_blocks_id', rb.fact_blocks_id,
        'modified_timestamp', rb.modified_timestamp
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'flipside'::varchar as source_system,
    rb.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(rb.block_number::varchar, '') || '|' ||
        coalesce(rb.block_hash, '') || '|' ||
        coalesce(rb.tx_count::varchar, '') || '|' ||
        coalesce(rb.first_version::varchar, '') || '|' ||
        coalesce(rb.last_version::varchar, '')
    )::varchar as source_row_hash
from raw_blocks rb
cross join chain_assignment ca
