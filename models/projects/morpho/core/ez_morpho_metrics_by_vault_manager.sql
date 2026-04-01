{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO",
        database="MORPHO",
        schema="core",
        alias="ez_metrics_by_vault_manager",
        group="ez_metrics",
        tags=["ez_metrics", "production"]
    )
}}

{#
    Fees calculation: TVL * APY * fee_rate / 365
    - TVL: accurate historical (on-chain UpdateLastTotalAssets events)
    - fee_rate: accurate historical (API historicalState:fee timeseries, forward-filled)
    - APY: current snapshot only (API state:apy — no historical APY available)
    TODO: Replace estimated fees with actual on-chain fee accrual events (AccrueFee logs)
    for fully accurate historical fee data.

    Vault manager attribution uses two strategies:
    1. Name matching: v2 API curator names matched against v1 vault names
       (e.g., "Sentora PYUSD" → curator "Sentora")
    2. Owner address: on-chain owner address joined to dim_morpho_curators

    Name matching is preferred since the v2 API's curator list represents
    Morpho's official curator associations, matching their dashboard.
    Owner address is the fallback for vaults whose names don't match.
#}

with v2_curator_names as (
    select distinct
        curator_name,
        split_part(curator_name, ' ', 1) as first_word
    from {{ ref("dim_morpho_vault_curators_v2") }}
    where curator_name != 'Unknown'
    and length(split_part(curator_name, ' ', 1)) >= 3
)

, vault_name_curator_match as (
    select distinct
        f.vault_address,
        c.curator_name
    from (
        select distinct vault_address, vault_name
        from {{ ref("fact_morpho_vault_curator_data") }}
    ) f
    inner join v2_curator_names c
        on lower(f.vault_name) like concat(lower(c.first_word), '%')
    qualify row_number() over (
        partition by f.vault_address
        order by length(c.curator_name) desc
    ) = 1
)

, curator_names as (
    select distinct
        curator_address,
        curator_name
    from {{ ref("dim_morpho_curators") }}
)

, vault_manager_data as (
    select
        f.date,
        f.vault_address,
        f.chain,
        coalesce(nm.curator_name, cn.curator_name, 'Unknown') as vault_manager,
        coalesce(f.total_assets_usd, 0) as total_assets_usd,
        coalesce(f.fee_rate, 0) as fee_rate,
        least(coalesce(f.apy, 0), 1.0) as apy
    from {{ ref("fact_morpho_vault_curator_data") }} f
    left join vault_name_curator_match nm
        on f.vault_address = nm.vault_address
    left join curator_names cn
        on f.owner_address = cn.curator_address
)

, verified_curators as (
    select distinct curator_name, true as is_verified
    from {{ ref("dim_morpho_curators") }}
    where is_verified = true
)

, manager_daily_metrics as (
    select
        date,
        vault_manager,
        coalesce(vc.is_verified, false) as is_verified,
        count(distinct vault_address) as num_vaults,
        count(distinct chain) as num_chains,
        sum(total_assets_usd) as tvl,
        sum(total_assets_usd * apy * fee_rate) / 365 as fees
    from vault_manager_data vmd
    left join verified_curators vc
        on vmd.vault_manager = vc.curator_name
    group by 1, 2, 3
)

select
    date,
    vault_manager,
    is_verified,
    coalesce(num_vaults, 0) as num_vaults,
    coalesce(num_chains, 0) as num_chains,
    coalesce(tvl, 0) as tvl,
    coalesce(fees, 0) as fees
from manager_daily_metrics
