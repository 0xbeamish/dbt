{{ config(
    alias="protocol_contracts_token_relationships",
    materialized="incremental",
    unique_key=["artemis_protocol_contracts_token_relationship_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

{#
    Bronze layer for the protocol-contracts → token relationships crosswalk.
    Normalizes the seed and resolves chain FKs.

    Address-case discipline:
      EVM contract addresses are case-insensitive on-chain but case-variant in
      upstream sources (depends on the seed editor's hand). Phase 1 design lock
      (per §7.1) requires LOWER() on BOTH `contract_address` and
      `linked_token_address` here in bronze so downstream FK joins to
      `gold_protocol_contracts.(chain, contract_address)` match regardless of
      source-side case. The lowercase rule is gated by vm_type: case-sensitive
      VMs (svm, xrpl, tvm, stellar, ton) preserve case; everything else lowers.
      Matches the sibling `bronze_protocol_contracts` convention.

    Surrogate-key shape:
      Content-hash via `dbt_utils.generate_surrogate_key()` — not a
      `concat(derived_fk, ':', nk)` form. This avoids the surrogate-key
      derivation hazard documented in `models/dimensions/CLAUDE.md` (an
      operator UPDATE that fixes a parent-dim FK without recomputing the
      surrogate strands rows). The crosswalk's natural key is six columns —
      chain × contract × linked_chain × linked_token × relationship_type ×
      active_from — and the hash absorbs all six in a derivation-stable way.
#}

with raw_source as (
    select * from {{ ref("raw_protocol_contracts_token_relationships") }}
),

chains_lookup as (
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
)

select
    -- ============================================================================
    -- CROSSWALK NATURAL KEY (vm-aware case normalization)
    -- ============================================================================
    pcr.chain,
    cl.vm_type as contract_vm_type,
    cl.artemis_chain_id as contract_artemis_chain_id,
    case
        when cl.vm_type in ('svm', 'xrpl', 'tvm', 'stellar', 'ton')
            then nullif(pcr.contract_address, '')
        else lower(nullif(pcr.contract_address, ''))
    end as contract_address,

    pcr.linked_chain,
    lcl.vm_type as linked_vm_type,
    lcl.artemis_chain_id as linked_artemis_chain_id,
    case
        when lcl.vm_type in ('svm', 'xrpl', 'tvm', 'stellar', 'ton')
            then nullif(pcr.linked_token_address, '')
        else lower(nullif(pcr.linked_token_address, ''))
    end as linked_token_address,

    pcr.relationship_type,

    -- ============================================================================
    -- TIME-BOUND VALIDITY (relationship lifecycle; not SCD2 boundary)
    -- ============================================================================
    -- active_from is part of the composite NK; NOT NULL enforced at the seed
    -- level (Option C belt-and-suspenders per design §2.A.ii — NULL would
    -- defeat ANSI UNIQUE on the composite key).
    pcr.active_from,
    pcr.active_to,

    -- ============================================================================
    -- PROVENANCE
    -- ============================================================================
    pcr.source_identifier,
    pcr.notes,

    -- ============================================================================
    -- SURROGATE KEY (content-hash form; see header docstring)
    -- ============================================================================
    {{ dbt_utils.generate_surrogate_key([
        "pcr.chain",
        "case when cl.vm_type in ('svm', 'xrpl', 'tvm', 'stellar', 'ton') then nullif(pcr.contract_address, '') else lower(nullif(pcr.contract_address, '')) end",
        "pcr.linked_chain",
        "case when lcl.vm_type in ('svm', 'xrpl', 'tvm', 'stellar', 'ton') then nullif(pcr.linked_token_address, '') else lower(nullif(pcr.linked_token_address, '')) end",
        "pcr.relationship_type",
        "pcr.active_from",
    ]) }} as artemis_protocol_contracts_token_relationship_id,

    -- ============================================================================
    -- AUDIT METADATA
    -- ============================================================================
    'seed' as source_system,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as ingested_at

from raw_source pcr
inner join chains_lookup cl
    on pcr.chain = cl.chain
inner join chains_lookup lcl
    on pcr.linked_chain = lcl.chain
where pcr.contract_address is not null
  and pcr.linked_token_address is not null
  and pcr.relationship_type is not null
  and pcr.active_from is not null
