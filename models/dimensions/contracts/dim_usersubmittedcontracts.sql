{{ config(snowflake_warehouse='TRON') }}

with
    existing as (
        select old.address, old.name, pn.namespace, chain.artemis_id
        from {{ source("POSTGRES_REPLICATED", "core_usersubmittedcontracts") }} as old
        left join {{ ref("dim_chain") }} as chain on old.asset_link_id = chain.id
        left join
            {{ source("POSTGRES_REPLICATED", "core_protocolnamespaces") }} as pn
            on old.namespace_link_id = pn.id
    ),
    frontend_labeled as (
        select
            lower(address) as address,
            name,
            artemis_application_id as namespace,
            chain,
            last_updated,
            2 as priority
        from {{ ref("dim_all_frontend_labeled_addresses_changelog") }}
        where last_updated_by ilike '%@artemisanalytics.%'
        -- QUALIFY with action = 'ADD' placed here (not WHERE) to select only
        -- addresses whose most-recent action is ADD (i.e., not soft-deleted)
        qualify row_number() over (partition by lower(address), chain order by last_updated desc) = 1
            and action = 'ADD'
    ),
    sigma_and_existing as (
        select
            lower(coalesce(sigma.address, existing.address)) as address,
            coalesce(sigma.name, existing.name) as name,
            coalesce(sigma.chain, existing.artemis_id) as chain,
            coalesce(sigma.app, existing.namespace) as namespace,
            null::timestamp_ntz as last_updated,
            1 as priority
        from {{ source("SIGMA", "sigma_contracts_to_apps") }} as sigma
        full join
            existing on lower(sigma.address) = lower(existing.address) and sigma.chain = existing.artemis_id
        where sigma.address is not null or existing.address is not null
    ),
    all_contracts as (
        select address, name, chain, namespace, last_updated, priority
        from sigma_and_existing
        union all
        select address, name, chain, namespace, last_updated, priority
        from frontend_labeled
        where address is not null
    )
select address, name, chain, namespace
from all_contracts
qualify row_number() over (partition by address, chain order by priority, last_updated desc nulls last) = 1
