{{ config(
    alias="protocol_contracts_token_relationships",
    materialized="incremental",
    unique_key="artemis_protocol_contracts_token_relationship_id",
    incremental_strategy="merge",
    database="SILVER",
    schema="PROTOCOLS_METADATA",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

{#
    Silver layer for the protocol-contracts → token relationships crosswalk.
    Current-row projection only — NO SCD2 windowing.

    Design lock (Phase 1 per `documentation/metrics/protocol_contracts_unified_design.md`
    §2.A.ii): the crosswalk uses `active_from` / `active_to` as the lifecycle
    boundary. There is intentionally NO `is_current` / `effective_start_ts` /
    `effective_end_ts` on this table — those live on the parent dim
    `gold_protocol_contracts` and bound a different semantic (address-level
    metadata SCD2 versioning vs the relationship's real-world validity).
    Keeping the two boundary mechanisms on different surfaces prevents
    consumers from having to decide which to filter by.

    MERGE on the surrogate key gives a current-row projection: when bronze
    re-observes a row with the same natural key (chain × contract × linked ×
    relationship_type × active_from) but different mutable attributes (notes,
    active_to, source_identifier), MERGE overwrites the row in place. No
    historical SCD2 versioning is preserved at this layer.

    Composite NK enforcement: bronze guarantees `active_from IS NOT NULL` via
    a WHERE filter (Option C belt-and-suspenders); the seed enforces the same
    via its own `not_null` test on `active_from`. Both layers must hold for
    the ANSI UNIQUE invariant on the natural key to survive.
#}

with bronze_source as (
    select *
    from {{ ref("bronze_protocol_contracts_token_relationships") }}
    {% if is_incremental() %}
        where observed_at > (select max(ingested_at) from {{ this }})
    {% endif %}
),

deduped as (
    select *
    from bronze_source
    qualify row_number() over (
        partition by artemis_protocol_contracts_token_relationship_id
        order by observed_at desc
    ) = 1
)

select
    artemis_protocol_contracts_token_relationship_id,

    chain,
    contract_vm_type,
    contract_artemis_chain_id,
    contract_address,
    contract_artemis_protocol_contract_id,

    linked_chain,
    linked_vm_type,
    linked_artemis_chain_id,
    linked_token_address,
    linked_artemis_protocol_contract_id,

    relationship_type,

    active_from,
    active_to,

    source_identifier,
    notes,

    source_system,

    md5(concat_ws(
        '|',
        coalesce(to_char(active_to, 'YYYY-MM-DD'), ''),
        coalesce(notes, ''),
        coalesce(source_identifier, '')
    )) as attribute_hash,

    observed_at as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from deduped
