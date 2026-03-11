{{ config(
    alias="address_labels",
    materialized="view",
    database="RAW",
    schema="ADDRESS_LABELS",
    snowflake_warehouse="NEXT_GEN_XL",
    group="dimensions"
) }}

-- Raw layer: Union all label sources with type casting and source identification
-- Each source gets a source_system tag and priority ranking (lower = higher priority)
--
-- SOURCE PRIORITY:
--   1. foxxed (manual UI edits — highest trust)
--   2. protocol_derived (derived from gold_protocol_contracts)
--   3. external_dune (Dune labels)
--   4. external_flipside (Flipside labels)
--   5. seed (CSV seed — lowest priority, bootstrap data)
--
-- Future sources (foxxed, dune, flipside) are stubbed as empty CTEs.
-- Uncomment and point at the real source tables when available.

with seed_source as (
    select
        address::varchar as address,
        chain::varchar as chain,
        vm_type::varchar as vm_type,
        artemis_application_id::varchar as artemis_application_id,
        artemis_category_id::varchar as artemis_category_id,
        artemis_sub_category_id::varchar as artemis_sub_category_id,
        case
            when upper(coalesce(is_wallet::varchar, 'TRUE')) = 'TRUE' then true
            when upper(coalesce(is_wallet::varchar, 'TRUE')) = 'FALSE' then false
            else true
        end as is_wallet,
        name::varchar as name,
        friendly_name::varchar as friendly_name,
        icon::varchar as icon,
        coalesce(nullif(source_system::varchar, ''), 'seed') as source_system,
        coalesce(source_priority::number, 5) as source_priority
    from {{ ref("address_labels_seed") }}
)

-- Protocol-derived labels: Cross-reference gold_protocol_contracts to extract
-- application/category from protocol metadata. These are contracts already known
-- to belong to protocols — we derive their label from the protocol dimension.
, protocol_derived as (
    select
        pc.contract_address as address,
        pc.chain,
        pc.vm_type,
        pc.protocol_code as artemis_application_id,
        -- Derive category from contract_type
        case
            when pc.contract_type = 'bridge' then 'bridge'
            when pc.contract_type = 'token' then 'token'
            when pc.contract_type in ('treasury', 'fee_collector', 'multisig', 'pegkeeper') then 'infrastructure'
            when pc.contract_type in ('pool', 'router', 'vault', 'lending_pool', 'staking') then 'defi'
            when pc.contract_type = 'governance' then 'governance'
            when pc.contract_type = 'factory' then 'infrastructure'
            when pc.contract_type = 'nft' then 'nft'
            else 'other'
        end as artemis_category_id,
        pc.contract_subtype as artemis_sub_category_id,
        false as is_wallet,  -- Protocol contracts are not wallets
        pc.protocol_name as name,
        pc.protocol_name as friendly_name,
        null::varchar as icon,
        'protocol_derived' as source_system,
        2 as source_priority
    from {{ ref("gold_protocol_contracts") }} pc
    where pc.is_current = true
)

{#- TODO: Uncomment when foxxed staging table is available
, foxxed_source as (
    select
        address::varchar as address,
        chain::varchar as chain,
        vm_type::varchar as vm_type,
        artemis_application_id::varchar as artemis_application_id,
        artemis_category_id::varchar as artemis_category_id,
        artemis_sub_category_id::varchar as artemis_sub_category_id,
        is_wallet::boolean as is_wallet,
        name::varchar as name,
        friendly_name::varchar as friendly_name,
        icon::varchar as icon,
        'foxxed' as source_system,
        1 as source_priority
    from {{ source("foxxed", "address_labels_staging") }}
)
-#}

{#- TODO: Uncomment when Dune labels source is available
, dune_source as (
    select ...
        'external_dune' as source_system,
        3 as source_priority
    from {{ source("dune", "address_labels") }}
)
-#}

{#- TODO: Uncomment when Flipside labels source is available
, flipside_source as (
    select ...
        'external_flipside' as source_system,
        4 as source_priority
    from {{ source("flipside", "address_labels") }}
)
-#}

select * from seed_source
union all
select * from protocol_derived
-- union all select * from foxxed_source
-- union all select * from dune_source
-- union all select * from flipside_source
