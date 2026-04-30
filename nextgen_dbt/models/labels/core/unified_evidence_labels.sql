{{ config(
    alias="evidence_provider_labels",
    materialized="view",
    database="CORE",
    schema="DISCOVERY",
    group="address_label_sources",
    snowflake_warehouse='CORE'
) }}

-- Master union of all evidence types and providers.
-- This is the primary interface for downstream consumers.

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_dune_application") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_sigma_application") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_quicknode_geography") }}
