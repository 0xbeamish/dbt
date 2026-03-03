{{
    config(
        materialized='incremental',
        unique_key=['chain', 'pool_address', 'effective_from'],
        incremental_strategy='merge',
        snowflake_warehouse='FLUID',
    )
}}

/*
    Fluid DEX Pool Fee History (Slowly Changing Dimension)

    Tracks fee and revenue_cut changes over time for each Fluid DEX pool
    by combining:
    - LogInitializePoolConfig events (initial pool creation)
    - LogUpdateFeeAndRevenueCut events (dynamic fee adjustments)

    Fee units:
    - fee: parts per million (e.g. 150 = 0.015%)
    - revenue_cut: percent (e.g. 25 = 25% of fees go to protocol)

    Used by fact_fluid_dex_swaps to calculate historically-accurate fees.

    Incremental strategy:
    - Only scans decoded_events for NEW events since last run (avoids full table scan)
    - For pools with new events, re-reads their existing rows from this table
      and recomputes LEAD() to update effective_to on the previously-last row
    - Merges on (chain, pool_address, effective_from) to upsert
*/

{% set chains = ['ethereum', 'arbitrum', 'base', 'polygon', 'plasma'] %}

with pools as (
    select chain, pool_address
    from {{ ref('dim_fluid_dex_pools') }}
)

{% for chain in chains %}
, {{ chain }}_init_events as (
    select
        '{{ chain }}' as chain,
        lower(contract_address) as pool_address,
        block_timestamp,
        decoded_log:fee::number as fee,
        decoded_log:revenueCut::number / 10000 as revenue_cut
    from {{ ref('fact_' ~ chain ~ '_decoded_events') }}
    where event_name = 'LogInitializePoolConfig'
    and decoded_log_status = true
    and lower(contract_address) in (select pool_address from pools where chain = '{{ chain }}')
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, coalesce(max(effective_from), '1970-01-01')) from {{ this }} where chain = '{{ chain }}')
    {% endif %}
)

, {{ chain }}_update_events as (
    select
        '{{ chain }}' as chain,
        lower(contract_address) as pool_address,
        block_timestamp,
        decoded_log:fee::number as fee,
        decoded_log:revenueCut::number / 10000 as revenue_cut
    from {{ ref('fact_' ~ chain ~ '_decoded_events') }}
    where event_name = 'LogUpdateFeeAndRevenueCut'
    and decoded_log_status = true
    and lower(contract_address) in (select pool_address from pools where chain = '{{ chain }}')
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, coalesce(max(effective_from), '1970-01-01')) from {{ this }} where chain = '{{ chain }}')
    {% endif %}
)
{% endfor %}

, new_events as (
    {% for chain in chains %}
    select * from {{ chain }}_init_events
    union all
    select * from {{ chain }}_update_events
    {% if not loop.last %} union all {% endif %}
    {% endfor %}
)

{% if is_incremental() %}
, affected_pools as (
    select distinct chain, pool_address
    from new_events
)

, all_events_raw as (
    select chain, pool_address, effective_from as block_timestamp, fee, revenue_cut
    from {{ this }}
    where (chain, pool_address) in (select chain, pool_address from affected_pools)
    union all
    select * from new_events
)

, all_events as (
    select *
    from all_events_raw
    qualify row_number() over (
        partition by chain, pool_address, block_timestamp
        order by block_timestamp, fee, revenue_cut
    ) = 1
)
{% else %}
, all_events as (
    select * from new_events
)
{% endif %}

, with_ranges as (
    select
        chain,
        pool_address,
        block_timestamp as effective_from,
        lead(block_timestamp) over (
            partition by chain, pool_address
            order by block_timestamp
        ) as effective_to,
        fee,
        revenue_cut
    from all_events
)

select
    chain,
    pool_address,
    effective_from,
    effective_to,
    fee,
    revenue_cut,
    fee / 1000000.0 as fee_pct,
    fee / 1000000.0 * revenue_cut / 100.0 as revenue_pct
from with_ranges
