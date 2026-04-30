{{ config(
    alias="sigma_application_contracts_to_apps",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    merge_exclude_columns=["ingested_at"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['address']) }}"],
    database="SILVER",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

with bronze_source as (
    select
        address,
        name,
        evidence_label,
        artemis_chain_id,
        chain,
        sigma_source,
        ingested_at,
        updated_at
    from {{ ref("bronze_sigma_application_contracts_to_apps") }}
    {% if is_incremental() %}
        where updated_at > greatest(
            dateadd('hour', -{{ var('silver_lookback_hours', 6) }}, (select max(ingested_at) from {{ this }})),
            dateadd('day', -{{ var('silver_max_lookback_days', 7) }}, current_timestamp)
        )
    {% endif %}
),

-- discovered_at = bronze.ingested_at = first ingestion time, NOT source observation.
-- Sigma source has no observation timestamp, so this is a defensible proxy.
-- Downstream consumers: do not infer source observation time from this column.
new_rows_pre_hash as (
    select
        address,
        artemis_chain_id,
        chain,
        sigma_source,
        'application' as domain,
        evidence_label,
        'sigma' as source,
        ingested_at as discovered_at,
        object_construct_keep_null(
            'name', name,
            'sigma_source', sigma_source
        )::variant as additional_label_metadata,
        ingested_at as change_ts,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            coalesce(sigma_source, ''),
            coalesce(evidence_label, ''),
            coalesce(name, '')
        )) as attribute_hash,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            'application',
            coalesce(evidence_label, ''),
            'sigma',
            coalesce(sigma_source, '')
        )) as artemis_evidence_id
    from bronze_source
),

new_rows_with_hash as (
    select
        *,
        {{ dbt_utils.generate_surrogate_key([
            "address",
            "chain",
            "sigma_source",
            "evidence_label",
            "change_ts",
            "attribute_hash"
        ]) }} as change_id
    from new_rows_pre_hash
),

{{ evidence_label_scd2(
    partition_keys=['address', 'chain', 'domain', 'sigma_source', 'evidence_label'],
    extra_columns=['sigma_source']
) }}
