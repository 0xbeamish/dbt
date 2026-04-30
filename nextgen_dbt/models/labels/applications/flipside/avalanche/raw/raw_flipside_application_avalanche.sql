{% set lookback_days = get_lookback_days(default_days=7) %}

{{ config(
    alias="flipside_application_avalanche",
    materialized="incremental",
    incremental_strategy="append",
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['row_hash']) }}"],
    database="RAW",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='AVALANCHE'
) }}

with source as (
    select
        blockchain::varchar as blockchain,
        creator::varchar as creator,
        address::varchar as address,
        address_name::varchar as address_name,
        label_type::varchar as label_type,
        label_subtype::varchar as label_subtype,
        label::varchar as label,
        dim_labels_id::varchar as dim_labels_id,
        inserted_timestamp::timestamp_ntz as inserted_timestamp,
        modified_timestamp::timestamp_ntz as modified_timestamp,
        md5(concat_ws('|',
            coalesce(blockchain, ''),
            coalesce(creator, ''),
            coalesce(address, ''),
            coalesce(address_name, ''),
            coalesce(label_type, ''),
            coalesce(label_subtype, ''),
            coalesce(label, ''),
            coalesce(dim_labels_id, '')
        )) as row_hash,
        current_timestamp::timestamp_ntz as ingested_at
    from {{ source("AVALANCHE_FLIPSIDE_LABELS", "dim_labels") }}
    {% if is_incremental() %}
        where modified_timestamp >= dateadd('day', -{{ lookback_days }}, current_timestamp)
    {% endif %}
)

select * from source
{{ capture_upstream_changes('row_hash') }}
