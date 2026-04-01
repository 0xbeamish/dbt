{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_number", "transaction_index", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "transaction_index", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_2XL')],
    database="BRONZE",
    schema="PROVENANCE"
) }}

{# Bronze layer: Normalize SonarX Provenance events to Cosmos gold schema
   - TYPE → event_type (Cosmos event type string, e.g., "transfer", "delegate")
   - ATTRIBUTES → attributes (JSON array of {key, value, index})
   - Some events have NULL transaction_hash (begin_block/end_block events)
   - Unique key uses block_number + transaction_index + event_index
#}

with raw_events as (
    select * from {{ ref("raw_provenance_events") }}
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
    re.block_height::number(38,0) as block_number,
    re.datetime::timestamp_ntz as block_timestamp,
    re.datetime::date as block_date,
    re.transaction_hash::varchar as transaction_hash,
    re.transaction_index::number(38,0) as transaction_index,
    re.event_index::number(38,0) as event_index,
    re.type::varchar as event_type,
    re.attributes::variant as attributes,
    re.success::boolean as tx_succeeded,
    object_construct(
        'block_hash', re.block_hash
    )::variant as additional_chain_metadata,
    ca.artemis_chain_id::varchar as artemis_chain_id,
    ca.chain::varchar as chain,
    ca.vm_type::varchar as vm_type,
    'sonarx'::varchar as source_system,
    re.ingested_at::timestamp_ntz as ingested_at,
    md5(
        coalesce(re.block_height::varchar, '') || '|' ||
        coalesce(re.transaction_index::varchar, '') || '|' ||
        coalesce(re.event_index::varchar, '') || '|' ||
        coalesce(re.type, '') || '|' ||
        coalesce(re.success::varchar, '')
    )::varchar as source_row_hash
from raw_events re
cross join chain_assignment ca
where {{ build_hash_based_filter(
    ['block_number', 'transaction_index', 'event_index'],
    'source_row_hash', this, 'block_date', lookback_days
) }}
