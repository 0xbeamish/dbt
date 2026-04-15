{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_height", "transaction_index", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["block_height", "transaction_index", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_2XL')],
    database="RAW",
    schema="PROVENANCE"
) }}

{# RAW layer: Extract all columns AS-IS from SonarX Provenance EVENTS view
   - 699M rows — largest table
   - TYPE is Cosmos event type string (e.g., "transfer", "message", "delegate")
   - ATTRIBUTES is JSON array of {key, value, index} objects
   - Some events have NULL transaction_hash (begin_block/end_block events)
#}

with source_data as (
    select
        block_height::number(38,0) as block_height,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar as block_hash,
        transaction_hash::varchar as transaction_hash,
        transaction_index::number(38,0) as transaction_index,
        success::boolean as success,
        event_index::number(38,0) as event_index,
        type::varchar as type,
        attributes::variant as attributes,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_PROVENANCE", "EVENTS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
