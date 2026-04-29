{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="address_labels",
    materialized="incremental",
    unique_key=["artemis_address_label_id", "observed_at"],
    incremental_strategy="merge",
    database="BRONZE",
    schema="ADDRESS_LABELS",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

-- Bronze layer: FK resolution (chains lookup), priority dedup, standardization
-- Resolves chain natural keys to artemis_chain_id and deduplicates by source priority

with raw_source as (
    select * from {{ ref("raw_address_labels") }}
),

chains_lookup as (
    select
        chain,
        vm_type,
        artemis_chain_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

-- Deduplicate: when multiple sources label the same (address, chain), keep highest priority (lowest number)
prioritized as (
    select
        r.*,
        cl.artemis_chain_id,
        row_number() over (
            partition by lower(r.address), cl.artemis_chain_id
            order by r.source_priority asc, r.source_system asc
        ) as priority_rank
    from raw_source r
    inner join chains_lookup cl
        on r.chain = cl.chain
        and r.vm_type = cl.vm_type
    where r.address is not null
)

select
    -- ============================================================================
    -- IMMUTABLE SURROGATE KEY
    -- ============================================================================
    concat(
        artemis_chain_id,
        ':',
        lower(address)
    ) as artemis_address_label_id,

    -- ============================================================================
    -- CHAIN DIMENSION
    -- ============================================================================
    artemis_chain_id,
    chain,
    vm_type,

    -- ============================================================================
    -- ADDRESS NATURAL KEY
    -- ============================================================================
    lower(nullif(address, '')) as address,

    -- ============================================================================
    -- LABEL ATTRIBUTES
    -- ============================================================================
    lower(nullif(artemis_application_id, '')) as artemis_application_id,
    lower(nullif(artemis_category_id, '')) as artemis_category_id,
    lower(nullif(artemis_sub_category_id, '')) as artemis_sub_category_id,
    is_wallet,
    nullif(name, '') as name,
    nullif(friendly_name, '') as friendly_name,
    nullif(icon, '') as icon,

    -- ============================================================================
    -- AUDIT METADATA
    -- ============================================================================
    source_system,
    source_priority,
    current_timestamp::timestamp_ntz as observed_at,
    current_timestamp::timestamp_ntz as change_ts,
    current_timestamp::timestamp_ntz as ingested_at

from prioritized
where priority_rank = 1
