{{ config(
    alias="dune_application",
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

-- SCD2 layer for Dune application labels.
--
-- Partition keys: (address, chain, domain, evidence_label).
--   - Namespace (evidence_label) is part of the partition, so a Dune
--     reclassification like uniswap_v2 -> uniswap_v3 produces two separate
--     timelines (additive-evidence semantic preserved at gold).
--   - Metadata changes within the same (address, chain, namespace) -- e.g.,
--     display name or source URL flips -- produce SCD2 versions within the
--     existing timeline.
--
-- change_ts: discovered_at (Dune's extraction_date). Real source-observation
-- timestamp, unlike Sigma which has no upstream timestamp and falls back to
-- bronze.ingested_at.
--
-- attribute_hash: the business-meaningful columns. Covers address + chain +
-- namespace + the fields packed into additional_label_metadata (name,
-- source_url). A change to any of these for an existing partition creates
-- a new SCD2 version.

with bronze_source as (
    select
        address,
        artemis_chain_id,
        chain,
        evidence_label,
        discovered_at,
        additional_label_metadata,
        ingested_at,
        updated_at
    from {{ ref("bronze_dune_application") }}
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
        'dune' as source,
        discovered_at,
        additional_label_metadata,
        discovered_at as change_ts,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            coalesce(evidence_label, ''),
            coalesce(additional_label_metadata:name::varchar, ''),
            coalesce(additional_label_metadata:source_url::varchar, '')
        )) as attribute_hash,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            'application',
            coalesce(evidence_label, ''),
            'dune'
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
            "change_ts",
            "attribute_hash"
        ]) }} as change_id
    from new_rows_pre_hash
),

{{ evidence_label_scd2(
    partition_keys=['address', 'chain', 'domain', 'evidence_label']
) }}
