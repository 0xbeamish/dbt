{{ config(
    alias="vw_protocol_contracts_token_relationships_enriched",
    materialized="view",
    database="GOLD",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

{#
    Analyst-facing enriched view. Denormalizes the crosswalk by joining BOTH
    endpoints back to `gold_protocol_contracts`:
      - the address-side row (chain + contract_address)
      - the linked-token-side row (linked_chain + linked_token_address)

    Per design `documentation/metrics/protocol_contracts_unified_design.md`
    §10 + §8 Q19 — ships at Phase 1 so analysts have an ergonomic surface
    from day 1, well before derivation rewrites consume the crosswalk.

    Multi-relationship-row case:
      A single (chain, contract_address, linked_chain, linked_token_address)
      triple can have MULTIPLE rows, differentiated by `relationship_type`
      AND/OR `active_from`. The schema permits the same address-token pair
      to carry distinct relationship_type values (e.g., one row as
      `token_issuer_held` for token A and a separate row as
      `token_bridge_lock` for the same token B — rare but valid). The schema
      also permits the same (NK 5-tuple) to repeat across `active_from`
      epochs when a relationship rotates (e.g., bridge V1 → bridge V2 holds
      the same token under different active windows).

      Consumers MUST NOT assume one row per (chain, contract_address,
      linked_token_address). Group by the full natural key — `chain`,
      `contract_address`, `linked_chain`, `linked_token_address`,
      `relationship_type`, `active_from` — when counting unique rows.

    Boundary semantics — two distinct mechanisms; do not conflate:
      - `pc_addr.is_current` / `pc_token.is_current` mark the latest SCD2
        version of the parent dim's ADDRESS-LEVEL METADATA (contract_type,
        protocol_code, etc.). A row flipping is_current=FALSE means the
        ADDRESS's descriptive labels changed — not that the relationship
        itself ended.
      - `active_to` on the crosswalk marks the END of the
        (address, token, relationship_type) RELATIONSHIP itself. NULL =
        currently active. A row with `active_to <= current_date` means
        the relationship has ended even if the parent dim row is still
        `is_current = TRUE`.

      For "currently-active relationships with current address metadata,"
      filter both:

          WHERE pc_addr_is_current = TRUE
            AND pc_token_is_current = TRUE
            AND (active_to IS NULL OR active_to > current_date)

      This view leaves all rows in place; callers apply the filters they
      need for their use case.

    LEFT JOIN rationale: the crosswalk row should always have a matching
    address-side row on `gold_protocol_contracts` (enforced by the schema
    `relationships` FK test on `contract_address`). The linked-token-side
    JOIN is also `relationships`-tested but a LEFT JOIN here preserves
    crosswalk rows where the linked token is on a chain whose
    `protocol_contracts` coverage is incomplete (NULL token-side metadata
    surfaces to the analyst rather than silently dropping the row).
#}

select
    rel.artemis_protocol_contracts_token_relationship_id,

    -- ============================================================================
    -- CROSSWALK NATURAL KEY
    -- ============================================================================
    rel.chain,
    rel.contract_address,
    rel.linked_chain,
    rel.linked_token_address,
    rel.relationship_type,

    -- ============================================================================
    -- TIME-BOUND VALIDITY (crosswalk-side; not SCD2 boundary)
    -- ============================================================================
    rel.active_from,
    rel.active_to,

    -- ============================================================================
    -- PROVENANCE
    -- ============================================================================
    rel.source_identifier,
    rel.notes,
    rel.source_system,
    rel.ingested_at,
    rel.updated_at,

    -- ============================================================================
    -- ADDRESS-SIDE METADATA (from gold_protocol_contracts)
    -- ============================================================================
    pc_addr.artemis_protocol_contract_id as contract_artemis_protocol_contract_id,
    pc_addr.artemis_chain_id as contract_artemis_chain_id,
    pc_addr.vm_type as contract_vm_type,
    pc_addr.artemis_protocol_id as contract_artemis_protocol_id,
    pc_addr.protocol_code as contract_protocol_code,
    pc_addr.protocol_name as contract_protocol_name,
    pc_addr.contract_type as contract_type,
    pc_addr.contract_subtype as contract_subtype,
    pc_addr.description as contract_description,
    pc_addr.is_current as contract_is_current,
    pc_addr.effective_start_ts as contract_effective_start_ts,
    pc_addr.effective_end_ts as contract_effective_end_ts,

    -- ============================================================================
    -- LINKED-TOKEN-SIDE METADATA (from gold_protocol_contracts)
    -- ============================================================================
    pc_token.artemis_protocol_contract_id as token_artemis_protocol_contract_id,
    pc_token.artemis_chain_id as token_artemis_chain_id,
    pc_token.vm_type as token_vm_type,
    pc_token.artemis_protocol_id as token_artemis_protocol_id,
    pc_token.protocol_code as token_protocol_code,
    pc_token.protocol_name as token_protocol_name,
    pc_token.contract_type as token_contract_type,
    pc_token.contract_subtype as token_contract_subtype,
    pc_token.asset_class as token_asset_class,
    pc_token.peg_currency as token_peg_currency,
    pc_token.token_symbol as token_symbol,
    pc_token.token_name as token_name,
    pc_token.decimals as token_decimals,
    pc_token.is_current as token_is_current,
    pc_token.effective_start_ts as token_effective_start_ts,
    pc_token.effective_end_ts as token_effective_end_ts

from {{ ref("gold_protocol_contracts_token_relationships") }} as rel
left join {{ ref("gold_protocol_contracts") }} as pc_addr
    on rel.chain = pc_addr.chain
    and rel.contract_address = pc_addr.contract_address
    and pc_addr.is_current = true
left join {{ ref("gold_protocol_contracts") }} as pc_token
    on rel.linked_chain = pc_token.chain
    and rel.linked_token_address = pc_token.contract_address
    and pc_token.is_current = true
