{{ config(
    alias="sigma_application_tagged_scanner",
    materialized="view",
    database="GOLD",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

select
    address,
    artemis_chain_id,
    chain,
    domain,
    evidence_label,
    source,
    artemis_evidence_id,
    evidence_sk,
    discovered_at,
    additional_label_metadata
from {{ ref("silver_sigma_application_tagged_scanner") }}
where is_current = true
