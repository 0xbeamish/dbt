{{ config(
    alias="sigma_application_tagged_scanner",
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

-- Evidence domain is 'application' even though tagged_scanner includes non-app entries
-- (MEV bots, null addresses, block explorer labels). The downstream consumer interprets
-- evidence_label values directly; MEV/null entries appear as separate labels rather than
-- a different domain. Promoting them to their own domain would fragment the schema
-- without a downstream consumer that distinguishes them.

with raw_source as (
    select * from {{ ref("raw_sigma_application_tagged_scanner") }}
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
    r.name,
    lower(coalesce(r.new_namespace, r.namespace)) as evidence_label,
    cl.artemis_chain_id,
    lower(r.chain) as chain,
    'sigma_tagged_scanner_contracts' as sigma_source,
    null::variant as additional_label_metadata,
    md5(concat_ws('|', lower(r.address), lower(r.chain), lower(coalesce(r.new_namespace, r.namespace)))) as source_row_hash,
    r.ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_source r
inner join chains_lookup cl
    on lower(r.chain) = cl.chain
where coalesce(r.new_namespace, r.namespace) is not null
qualify row_number() over (
    partition by lower(r.address), lower(r.chain), lower(coalesce(r.new_namespace, r.namespace))
    order by r.ingested_at desc
) = 1
