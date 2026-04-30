{{ config(
    alias="quicknode_geography_ethereum",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    merge_exclude_columns=["ingested_at"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['address']) }}"],
    database="SILVER",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='QUICKNODE'
) }}

with bronze_source as (
    select * from {{ ref("bronze_quicknode_geography_ethereum") }}
    {% if is_incremental() %}
        where updated_at > greatest(
            dateadd('hour', -{{ var('silver_lookback_hours', 6) }}, (select max(ingested_at) from {{ this }})),
            dateadd('day', -{{ var('silver_max_lookback_days', 7) }}, current_timestamp)
        )
    {% endif %}
),

-- discovered_at = last_loaded_timestamp = when row landed in Snowflake's LANDING_DATABASE,
-- NOT when geo evidence was actually observed. Quicknode source doesn't expose an
-- observation timestamp.
new_rows_pre_hash as (
    select
        address,
        artemis_chain_id,
        chain,
        'geography' as domain,
        evidence_label,
        'quicknode' as source,
        stablecoin,
        geo_region,
        isp_name,
        network,
        last_loaded_timestamp as discovered_at,
        -- geo_region, isp_name, network preserve original case from source for display.
        object_construct_keep_null(
            'geo_region', geo_region,
            'isp_name', isp_name,
            'stablecoin', stablecoin,
            'network', network
        )::variant as additional_label_metadata,
        last_loaded_timestamp as change_ts,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            coalesce(evidence_label, ''),
            coalesce(stablecoin, ''),
            coalesce(geo_region, ''),
            coalesce(isp_name, ''),
            coalesce(network, '')
        )) as attribute_hash,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            'geography',
            coalesce(evidence_label, ''),
            'quicknode',
            coalesce(stablecoin, '')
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
            "stablecoin",
            "change_ts",
            "attribute_hash"
        ]) }} as change_id
    from new_rows_pre_hash
),

{{ evidence_label_scd2(
    partition_keys=['address', 'chain', 'domain', 'evidence_label', 'stablecoin'],
    extra_columns=['stablecoin', 'geo_region', 'isp_name', 'network']
) }}
