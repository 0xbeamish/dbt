{{ config(
    alias="quicknode_geography_ethereum",
    materialized="incremental",
    unique_key=["address", "chain", "evidence_label", "stablecoin"],
    incremental_strategy="merge",
    merge_exclude_columns=["ingested_at"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['address']) }}"],
    database="BRONZE",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='QUICKNODE'
) }}

with raw_source as (
    select * from {{ ref("raw_quicknode_geography_ethereum") }}
    {% if is_incremental() %}
        where ingested_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),

chains_lookup as (
    select chain, artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

unpivoted as (
    select lower(signer1) as address, chain, network, stablecoin, geo_country, geo_region, isp_name, last_loaded_timestamp, ingested_at
    from raw_source where signer1 is not null
    union all
    select lower(signer2) as address, chain, network, stablecoin, geo_country, geo_region, isp_name, last_loaded_timestamp, ingested_at
    from raw_source where signer2 is not null
    union all
    select lower(signer3) as address, chain, network, stablecoin, geo_country, geo_region, isp_name, last_loaded_timestamp, ingested_at
    from raw_source where signer3 is not null
)

select
    u.address,
    cl.artemis_chain_id,
    lower(u.chain) as chain,
    lower(u.geo_country) as evidence_label,
    u.geo_region,
    u.isp_name,
    u.stablecoin,
    u.network,
    u.last_loaded_timestamp,
    null::variant as additional_label_metadata,
    md5(concat_ws('|', u.address, lower(u.chain), lower(u.geo_country), u.stablecoin, u.network)) as source_row_hash,
    u.ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from unpivoted u
inner join chains_lookup cl
    on lower(u.chain) = cl.chain
where u.geo_country is not null
qualify row_number() over (
    partition by u.address, lower(u.chain), lower(u.geo_country), u.stablecoin
    order by u.ingested_at desc
) = 1
