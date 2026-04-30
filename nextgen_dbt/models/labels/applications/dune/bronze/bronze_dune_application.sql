{{ config(
    alias="dune_application",
    materialized="incremental",
    unique_key=["address", "chain", "evidence_label"],
    incremental_strategy="merge",
    merge_exclude_columns=["ingested_at"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['address']) }}"],
    database="BRONZE",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

with raw_source as (
    select * from {{ ref("raw_dune_application") }}
    {% if is_incremental() %}
        where ingested_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),

chains_lookup as (
    select chain, artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
)

select
    lower(r.address) as address,
    cl.artemis_chain_id,
    lower(r.chain) as chain,
    lower(r.namespace) as evidence_label,
    r.extraction_date as discovered_at,
    object_construct_keep_null(
        'name', lower(r.name),
        'source_url', r.source_url
    )::variant as additional_label_metadata,
    md5(concat_ws('|',
        lower(r.address),
        lower(r.chain),
        lower(r.namespace),
        coalesce(lower(r.name), ''),
        coalesce(r.source_url, '')
    )) as source_row_hash,
    r.ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_source r
inner join chains_lookup cl
    on lower(r.chain) = cl.chain
where r.namespace is not null
qualify row_number() over (
    partition by lower(r.address), lower(r.chain), lower(r.namespace)
    order by r.ingested_at desc
) = 1
