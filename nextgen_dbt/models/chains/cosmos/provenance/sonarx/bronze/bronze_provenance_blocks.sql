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
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_XL')],
    database="BRONZE",
    schema="PROVENANCE"
) }}

{# Bronze layer: Normalize SonarX Provenance blocks to Cosmos gold schema
   - Map BLOCK_HEIGHT → block_number, PROPOSER_ADDRESS → proposer_address (lowercase)
   - Pack Tendermint-specific fields into additional_chain_metadata
   - Cross join with gold_chains_metadata for artemis_chain_id
#}

with raw_blocks as (
    select * from {{ ref("raw_provenance_blocks") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'provenance'
        and is_current = true
)

select
    rb.block_height::number(38,0) as block_number,
    rb.block_hash::varchar as block_hash,
    rb.datetime::timestamp_ntz as block_timestamp,
    rb.datetime::date as block_date,
    rb.transaction_count::number(38,0) as transaction_count,
    lower(rb.proposer_address)::varchar as proposer_address,
    rb.total_gas_used::number(38,0) as total_gas_used,
    rb.total_gas_wanted::number(38,0) as total_gas_wanted,
    rb.validators_hash::varchar as validators_hash,
    rb.consensus_hash::varchar as consensus_hash,
    rb.app_hash::varchar as app_hash,
    rb.data_hash::varchar as data_hash,
    rb.last_block_hash::varchar as last_block_hash,
    object_construct(
        'tendermint', object_construct(
            'block_version', rb.block_version,
            'chain_id', rb.chain_id,
            'next_validators_hash', rb.next_validators_hash,
            'evidence_hash', rb.evidence_hash,
            'last_results_hash', rb.last_results_hash,
            'last_commit_hash', rb.last_commit_hash,
            'block_parts_hash', rb.block_parts_hash,
            'block_parts_total', rb.block_parts_total,
            'last_block_parts_hash', rb.last_block_parts_hash,
            'last_block_parts_total', rb.last_block_parts_total,
            'evidence', rb.evidence,
            'encoded_transactions', rb.encoded_transactions,
            'is_reorg', rb.is_reorg
        )
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'sonarx'::varchar as source_system,
    rb.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(rb.block_height::varchar, '') || '|' ||
        coalesce(rb.block_hash, '') || '|' ||
        coalesce(rb.transaction_count::varchar, '') || '|' ||
        coalesce(rb.total_gas_used::varchar, '') || '|' ||
        coalesce(rb.app_hash, '')
    )::varchar as source_row_hash
from raw_blocks rb
cross join chain_assignment ca
where {{ build_hash_based_filter('block_number', 'source_row_hash', this, 'block_date', lookback_days) }}
