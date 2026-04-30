{{ config(
    alias="dune_application",
    materialized="view",
    database="GOLD",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

-- Current slice of silver_dune_application SCD2 history.
--
-- Semantics:
--   - Scenario "namespace change" (e.g., Dune reclassifies 0xabc from
--     uniswap_v2 to uniswap_v3): each namespace is a separate partition in
--     silver, each with its own is_current=true → additive evidence preserved
--     at gold.
--   - Scenario "metadata change" (e.g., display name or source_url flips
--     within an existing namespace): silver creates a new SCD2 version within
--     the existing partition; gold surfaces only the latest via is_current.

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
from {{ ref("silver_dune_application") }}
where is_current = true
