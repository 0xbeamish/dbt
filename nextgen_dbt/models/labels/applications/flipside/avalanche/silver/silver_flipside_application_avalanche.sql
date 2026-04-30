{{ config(
    alias="flipside_application_avalanche",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    merge_exclude_columns=["ingested_at"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['address']) }}"],
    database="SILVER",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='AVALANCHE'
) }}

with bronze_source as (
    select * from {{ ref("bronze_flipside_application_avalanche") }}
    {% if is_incremental() %}
        where updated_at > greatest(
            dateadd('hour', -{{ var('silver_lookback_hours', 6) }}, (select max(ingested_at) from {{ this }})),
            dateadd('day', -{{ var('silver_max_lookback_days', 7) }}, current_timestamp)
        )
    {% endif %}
),

new_rows_pre_hash as (
    select
        address,
        artemis_chain_id,
        chain,
        'application' as domain,
        evidence_label,
        'flipside' as source,
        label_type,
        label_subtype,
        address_name,
        creator,
        inserted_timestamp as discovered_at,
        object_construct_keep_null(
            'label_type', label_type,
            'label_subtype', label_subtype,
            'address_name', address_name,     -- preserved original case for display
            'creator', creator
        )::variant as additional_label_metadata,
        inserted_timestamp as change_ts,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            coalesce(evidence_label, ''),
            coalesce(label_type, ''),
            coalesce(label_subtype, ''),
            coalesce(lower(address_name), ''),
            coalesce(creator, '')
        )) as attribute_hash,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            'application',
            coalesce(evidence_label, ''),
            'flipside',
            coalesce(label_type, ''),
            coalesce(label_subtype, '')
        )) as artemis_evidence_id
    from bronze_source
),

new_rows_with_hash as (
    select
        *,
        {{ dbt_utils.generate_surrogate_key([
            "address",
            "chain",
            "evidence_label",
            "label_type",
            "label_subtype",
            "change_ts",
            "attribute_hash"
        ]) }} as change_id
    from new_rows_pre_hash
),

{{ evidence_label_scd2(
    partition_keys=['address', 'chain', 'domain', 'evidence_label', 'label_type', 'label_subtype'],
    extra_columns=['label_type', 'label_subtype', 'address_name', 'creator']
) }}
