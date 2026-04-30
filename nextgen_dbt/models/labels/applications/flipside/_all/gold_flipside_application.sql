{{ config(
    alias="flipside_application",
    materialized="view",
    database="GOLD",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

-- Static UNION of per-chain gold views.
-- When adding a new chain: add +enabled config in dbt_project.yml AND add a SELECT block here.
-- When disabling a chain: add +enabled: false in dbt_project.yml AND remove its SELECT block.

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_arbitrum") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_avalanche") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_base") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_bsc") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_ethereum") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_optimism") }}

union all

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from {{ ref("gold_flipside_application_polygon") }}
