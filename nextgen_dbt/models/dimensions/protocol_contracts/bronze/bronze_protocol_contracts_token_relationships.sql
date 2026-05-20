{{ config(
    alias="protocol_contracts_token_relationships",
    materialized="incremental",
    unique_key=["artemis_protocol_contracts_token_relationship_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL",
    post_hook=[
        "UPDATE {{ this }}
            SET contract_artemis_protocol_contract_id =
                    concat(contract_artemis_chain_id, ':', lower(contract_address)),
                linked_artemis_protocol_contract_id =
                    concat(linked_artemis_chain_id, ':', lower(linked_token_address))
          WHERE contract_artemis_protocol_contract_id IS NULL
             OR linked_artemis_protocol_contract_id IS NULL"
    ]
) }}

{#
    SCHEMA-EVOLUTION POST-HOOK
    ===========================
    The composite-FK columns `contract_artemis_protocol_contract_id` and
    `linked_artemis_protocol_contract_id` were added in PR #4814 (2026-05-19,
    "Phase 4 composite (chain, contract_address) FK"). Because this model is
    `incremental` and the dimensions project default is
    `on_schema_change=append_new_columns`, dbt ALTER-TABLE-added the two
    columns to the existing target table with NULL on all pre-Phase-4 rows
    (~77 historical observations dated 2026-05-18). Subsequent incremental
    runs insert new observations (different `observed_at`) with the columns
    correctly populated, but they NEVER overwrite the pre-existing
    (relationship_id, observed_at) rows — and so the bronze `not_null` tests
    on these columns fail every day on the historical-observation residue.

    The post_hook above recomputes the two columns IN PLACE for any row
    where either is NULL. The formula is byte-identical to the SELECT
    expression below (`concat(<chain_id>, ':', lower(<address>))`). The
    chain_id and address columns are guaranteed non-NULL on every row by
    the bronze INNER JOIN to `gold_chains_metadata` plus the bottom WHERE
    filter, so the UPDATE produces deterministic, correct values.

    Idempotency: after the first run UPDATEs the 77 historical rows,
    subsequent runs find 0 NULL rows and the UPDATE is a no-op. Future
    schema additions of the same shape (e.g., a Phase-5 column) would be
    caught by the same defensive pattern if extended.

    Why post-hook UPDATE and not delete-and-rebuild: the bronze model is
    an append-only audit trail keyed on (relationship_id, observed_at);
    preserving the historical observations is design intent (see
    docstring header). Deleting them would lose the audit trail of when
    each relationship was first observed in bronze. Recomputing the
    derived columns in place is the minimal correction — it makes the
    pre-Phase-4 rows consistent with the model's NOT NULL contract
    without destroying observation history.

    Why not just full-refresh: would lose all `observed_at` history (the
    incremental's purpose); silver dedupes to latest anyway, so silver
    state is preserved, but the bronze audit trail is the design intent
    that the incremental + observed_at materialization pattern exists to
    serve.
#}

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

    -- ============================================================================
    -- DENORMALIZED COMPOSITE FKs to gold_protocol_contracts
    --
    -- Materialized concat of <endpoint>_artemis_chain_id + lower(<endpoint
    -- address>), mirroring the dim's own surrogate construction in
    -- `bronze_protocol_contracts` (`concat(artemis_chain_id, ':',
    -- lower(contract_address))`) byte-for-byte. Two roles:
    --
    --   1. Single-column composite-FK target. A `relationships` test in gold
    --      keyed on `gold_protocol_contracts.artemis_protocol_contract_id`
    --      (the dim's `is_current` composite surrogate) reaches the composite
    --      `(chain, contract_address)` natural key without a custom singular
    --      test. Single-column FK on `contract_address` alone is structurally
    --      false-positive-permissive for deterministic-deployment addresses
    --      hosted on multiple chains in the dim.
    --
    --   2. Downstream JOIN ergonomics. Consumers can compose
    --      `crosswalk.contract_artemis_protocol_contract_id = dim.artemis_protocol_contract_id`
    --      in one column rather than reconstructing the chain+address tuple.
    --
    -- Case-discipline note: the dim's surrogate keeps `lower()` unconditionally
    -- (regardless of vm_type) for MERGE stability — see the comment block on
    -- `bronze_protocol_contracts.contract_address`. The case-preserved
    -- `contract_address` / `linked_token_address` visible columns above ARE
    -- vm-aware, but the surrogate-targeting composite-FK columns below MUST
    -- mirror the dim's unconditional `lower()` or they will silently mismatch
    -- on every case-sensitive VM (SVM / XRPL / TVM / STELLAR / TON).
    -- ============================================================================
    concat(
        cl.artemis_chain_id,
        ':',
        lower(nullif(pcr.contract_address, ''))
    ) as contract_artemis_protocol_contract_id,

    concat(
        lcl.artemis_chain_id,
        ':',
        lower(nullif(pcr.linked_token_address, ''))
    ) as linked_artemis_protocol_contract_id,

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
