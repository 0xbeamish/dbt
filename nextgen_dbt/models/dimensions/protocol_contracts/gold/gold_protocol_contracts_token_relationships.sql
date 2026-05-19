{{ config(
    alias="protocol_contracts_token_relationships",
    materialized="view",
    database="GOLD",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

{#
    Gold layer for the protocol-contracts → token relationships crosswalk.
    Published view of the silver current-row projection.

    Materialized as a view (not an incremental table) per
    `models/dimensions/CLAUDE.md` guidance for new dim authors — eliminates
    the latent-poison vector around surrogate-key derivation on operator
    UPDATEs. The crosswalk is naturally small (hundreds of rows at full Phase
    4 coverage); a view is cheap and removes a class of failure mode.

    Schema is locked to the 9 design-doc columns (§2.A.ii) plus audit
    metadata. Downstream consumers should reach for
    `vw_protocol_contracts_token_relationships_enriched` for the analyst
    surface (joins back to `gold_protocol_contracts` on both endpoints).
#}

select
    -- ============================================================================
    -- CROSSWALK NATURAL KEY
    -- ============================================================================
    chain,
    contract_address,
    linked_chain,
    linked_token_address,
    relationship_type,
    active_from,

    -- ============================================================================
    -- TIME-BOUND VALIDITY
    -- ============================================================================
    active_to,

    -- ============================================================================
    -- PROVENANCE
    -- ============================================================================
    source_identifier,
    notes,

    -- ============================================================================
    -- DENORMALIZED CHAIN FKs (convenience for downstream joins)
    -- ============================================================================
    contract_vm_type,
    contract_artemis_chain_id,
    linked_vm_type,
    linked_artemis_chain_id,

    -- ============================================================================
    -- DENORMALIZED COMPOSITE FKs to gold_protocol_contracts.artemis_protocol_contract_id
    -- (chain-aware composite over the (chain, contract_address) tuple — derived in bronze)
    -- ============================================================================
    contract_artemis_protocol_contract_id,
    linked_artemis_protocol_contract_id,

    -- ============================================================================
    -- SURROGATE KEY + AUDIT METADATA
    -- ============================================================================
    artemis_protocol_contracts_token_relationship_id,
    source_system,
    attribute_hash,
    ingested_at,
    updated_at
from {{ ref("silver_protocol_contracts_token_relationships") }}
