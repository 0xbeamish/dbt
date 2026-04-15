{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_XL')],
    database="RAW",
    schema="PROVENANCE"
) }}

{# RAW layer: Extract all columns AS-IS from SonarX Provenance PRICED_TRANSFERS view
   - Only 22K rows currently (data starts 2025-12-17)
   - Addresses are Cosmos Bech32 format (pb1...)
   - SOURCE_VALUE is atomic units, VALUE is human-readable, USD_VALUE is priced
#}

with source_data as (
    select
        block_height::number(38,0) as block_height,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar as block_hash,
        transaction_hash::varchar as transaction_hash,
        transaction_index::number(38,0) as transaction_index,
        event_index::number(38,0) as event_index,
        success::boolean as success,
        from_address::varchar as from_address,
        to_address::varchar as to_address,
        token_address::varchar as token_address,
        name::varchar as name,
        symbol::varchar as symbol,
        source_value_text::varchar as source_value_text,
        source_value::number(38,0) as source_value,
        value::float as value,
        usd_value::float as usd_value,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_PROVENANCE", "PRICED_TRANSFERS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
