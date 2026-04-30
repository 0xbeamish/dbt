{{ config(
    alias="flipside_application_avalanche",
    materialized="incremental",
    unique_key=["address", "chain", "label_type", "label_subtype", "evidence_label"],
    incremental_strategy="merge",
    merge_exclude_columns=["ingested_at"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['address']) }}"],
    database="BRONZE",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='AVALANCHE'
) }}

with raw_source as (
    select * from {{ ref("raw_flipside_application_avalanche") }}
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
    r.address_name,
    lower(r.label) as evidence_label,
    lower(r.label_type) as label_type,
    lower(r.label_subtype) as label_subtype,
    lower(r.creator) as creator,
    cl.artemis_chain_id,
    lower(r.blockchain) as chain,
    r.inserted_timestamp,
    r.dim_labels_id,
    null::variant as additional_label_metadata,
    md5(concat_ws('|', lower(r.address), lower(r.blockchain), lower(r.label), lower(r.label_type), coalesce(lower(r.label_subtype), ''))) as source_row_hash,
    r.ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_source r
inner join chains_lookup cl
    on lower(r.blockchain) = cl.chain
where r.label is not null
qualify row_number() over (
    partition by lower(r.address), lower(r.blockchain), lower(r.label_type), lower(r.label_subtype), lower(r.label)
    order by r.ingested_at desc
) = 1
