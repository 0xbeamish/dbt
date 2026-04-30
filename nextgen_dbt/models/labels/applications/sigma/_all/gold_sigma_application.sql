{{ config(
    alias="sigma_application",
    materialized="view",
    database="GOLD",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

-- Static UNION of per-source gold views, deduped on (address, chain, evidence_label).
-- When adding a new source: add a SELECT block in `unioned` and update the dedup tiebreak.
-- When disabling a source: add +enabled: false in dbt_project.yml AND remove its SELECT block.
--
-- Dedup rationale: silver partitions on sigma_source, so the same (address, chain,
-- evidence_label) can appear in both contracts_to_apps and tagged_scanner_contracts
-- with distinct silver rows. The unified view's contract requires one row per
-- (address, chain, evidence_label, source); we collapse the per-source duplicates
-- here, picking contracts_to_apps first (alphabetically) as a deterministic tiebreak.

with unioned as (
    select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata,
           'contracts_to_apps' as _sigma_source
    from {{ ref("gold_sigma_application_contracts_to_apps") }}

    union all

    select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata,
           'tagged_scanner' as _sigma_source
    from {{ ref("gold_sigma_application_tagged_scanner") }}
)

select address, artemis_chain_id, chain, domain, evidence_label, source, artemis_evidence_id, evidence_sk, discovered_at, additional_label_metadata
from unioned
qualify row_number() over (
    partition by address, chain, evidence_label
    order by _sigma_source
) = 1
