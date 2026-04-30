{{ config(
    alias="quicknode_geography_ethereum",
    materialized="view",
    database="GOLD",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='QUICKNODE'
) }}

-- Gold collapses across stablecoin observations to one row per (address, chain, evidence_label).
-- Stablecoins are aggregated into the metadata array (preserves all observations).
-- Geo metadata (region, ISP, network) is collapsed via max() for determinism.
-- The invariant we expect: geo metadata is constant per (address, chain, country) since
-- those are address-level facts. If they vary across stablecoin observations (e.g., VPN
-- user, IP changed mid-window), max() picks lexicographic max deterministically.

select
    address,
    artemis_chain_id,
    chain,
    domain,
    evidence_label,
    source,
    md5(concat_ws('|',
        coalesce(address, ''),
        coalesce(chain, ''),
        'geography',
        coalesce(evidence_label, ''),
        'quicknode'
    )) as artemis_evidence_id,
    md5(concat_ws('|',
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            'geography',
            coalesce(evidence_label, ''),
            'quicknode'
        )),
        md5(concat_ws('|',
            coalesce(listagg(distinct stablecoin, '|') within group (order by stablecoin), ''),
            coalesce(max(geo_region), ''),
            coalesce(max(isp_name), ''),
            coalesce(max(network), '')
        ))
    )) as evidence_sk,
    max(discovered_at) as discovered_at,
    object_construct(
        'stablecoins', array_compact(array_agg(distinct stablecoin) within group (order by stablecoin)),
        'geo_region', max(geo_region),
        'isp_name', max(isp_name),
        'network', max(network)
    )::variant as additional_label_metadata
from {{ ref("silver_quicknode_geography_ethereum") }}
where is_current = true
group by address, artemis_chain_id, chain, domain, evidence_label, source
