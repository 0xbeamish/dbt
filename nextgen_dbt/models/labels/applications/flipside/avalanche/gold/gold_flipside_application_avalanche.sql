{{ config(
    alias="flipside_application_avalanche",
    materialized="view",
    database="GOLD",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='AVALANCHE'
) }}

-- Gold collapses label_type/subtype variants per (address, chain, evidence_label).
-- Multiple Flipside rows can exist with same natural key but different label_type/subtype
-- (bronze unique_key includes both). We aggregate them into metadata arrays rather than
-- picking one arbitrarily. Same pattern as Quicknode gold stablecoin aggregation.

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
        'application',
        coalesce(evidence_label, ''),
        'flipside'
    )) as artemis_evidence_id,
    md5(concat_ws('|',
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(chain, ''),
            'application',
            coalesce(evidence_label, ''),
            'flipside'
        )),
        md5(concat_ws('|',
            coalesce(listagg(distinct label_type, '|') within group (order by label_type), ''),
            coalesce(listagg(distinct label_subtype, '|') within group (order by label_subtype), ''),
            coalesce(listagg(distinct address_name, '|') within group (order by address_name), ''),
            coalesce(listagg(distinct creator, '|') within group (order by creator), '')
        ))
    )) as evidence_sk,
    max(discovered_at) as discovered_at,
    object_construct(
        'label_types', array_compact(array_agg(distinct label_type) within group (order by label_type)),
        'label_subtypes', array_compact(array_agg(distinct label_subtype) within group (order by label_subtype)),
        'address_names', array_compact(array_agg(distinct address_name) within group (order by address_name)),
        'creators', array_compact(array_agg(distinct creator) within group (order by creator))
    )::variant as additional_label_metadata
from {{ ref("silver_flipside_application_avalanche") }}
where is_current = true
group by address, artemis_chain_id, chain, domain, evidence_label, source
