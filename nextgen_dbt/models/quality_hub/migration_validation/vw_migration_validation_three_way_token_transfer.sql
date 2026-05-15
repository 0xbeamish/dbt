{{ config(
    alias="vw_migration_validation_three_way_token_transfer",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Three-way migration-validation drilldown for transfer-side stablecoin metrics.

    Sources:
      - legacy: actual LEGACY_PROD facts.
      - parity: parity cube, legacy methodology on nextgen substrate.
      - nextgen: raw new-flow cube.

    One row per (block_date, chain, contract_address, metric) for:
      - transfer_volume_all
      - transfer_volume_p2p
      - transfer_count

    The legacy-vs-parity axis is the primary migration-validation signal.
    legacy-vs-nextgen and parity-vs-nextgen are diagnostic cutover context.
#}

{%- set parity_status_all   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_all', 'parity_status') %}
{%- set parity_status_p2p   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_p2p', 'parity_status') %}
{%- set parity_status_count = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy_all as (
    select
        date::date                             as block_date,
        'ethereum'::varchar                    as chain,
        lower(contract_address)                as contract_address,
        sum(stablecoin_transfer_volume)::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -30, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

parity_all as (
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        sum(transfer_volume_usd)::float as value
    from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
    group by 1, 2, 3
),

nextgen_all as (
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        sum(transfer_volume_usd)::float as value
    from {{ ref('agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
    group by 1, 2, 3
),

joined_all as (
    select
        coalesce(l.block_date, p.block_date, n.block_date)                   as block_date,
        coalesce(l.chain, p.chain, n.chain)                                  as chain,
        coalesce(l.contract_address, p.contract_address, n.contract_address) as contract_address,
        'transfer_volume_all'::varchar                                       as metric,
        l.value                                                              as legacy_value,
        p.value                                                              as parity_value,
        n.value                                                              as nextgen_value
    from legacy_all l
    full outer join parity_all p
        on  l.block_date       = p.block_date
        and l.chain            = p.chain
        and l.contract_address = p.contract_address
    full outer join nextgen_all n
        on  coalesce(l.block_date, p.block_date)             = n.block_date
        and coalesce(l.chain, p.chain)                       = n.chain
        and coalesce(l.contract_address, p.contract_address) = n.contract_address
),

legacy_p2p as (
    select
        date::date                             as block_date,
        'ethereum'::varchar                    as chain,
        lower(contract_address)                as contract_address,
        sum(stablecoin_transfer_volume)::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_p2p') }}
    where date >= dateadd('day', -30, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

parity_p2p as (
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        sum(transfer_volume_usd)::float as value
    from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type = 'p2p'
    group by 1, 2, 3
),

nextgen_p2p as (
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        sum(transfer_volume_usd)::float as value
    from {{ ref('agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type = 'p2p'
    group by 1, 2, 3
),

joined_p2p as (
    select
        coalesce(l.block_date, p.block_date, n.block_date)                   as block_date,
        coalesce(l.chain, p.chain, n.chain)                                  as chain,
        coalesce(l.contract_address, p.contract_address, n.contract_address) as contract_address,
        'transfer_volume_p2p'::varchar                                       as metric,
        l.value                                                              as legacy_value,
        p.value                                                              as parity_value,
        n.value                                                              as nextgen_value
    from legacy_p2p l
    full outer join parity_p2p p
        on  l.block_date       = p.block_date
        and l.chain            = p.chain
        and l.contract_address = p.contract_address
    full outer join nextgen_p2p n
        on  coalesce(l.block_date, p.block_date)             = n.block_date
        and coalesce(l.chain, p.chain)                       = n.chain
        and coalesce(l.contract_address, p.contract_address) = n.contract_address
),

legacy_count as (
    select
        date::date                           as block_date,
        'ethereum'::varchar                  as chain,
        lower(contract_address)              as contract_address,
        sum(stablecoin_daily_txns)::float    as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -30, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

parity_count as (
    select
        block_date,
        chain,
        lower(contract_address)    as contract_address,
        sum(transfer_count)::float as value
    from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
    group by 1, 2, 3
),

nextgen_count as (
    select
        block_date,
        chain,
        lower(contract_address)    as contract_address,
        sum(transfer_count)::float as value
    from {{ ref('agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
    group by 1, 2, 3
),

joined_count as (
    select
        coalesce(l.block_date, p.block_date, n.block_date)                   as block_date,
        coalesce(l.chain, p.chain, n.chain)                                  as chain,
        coalesce(l.contract_address, p.contract_address, n.contract_address) as contract_address,
        'transfer_count'::varchar                                            as metric,
        l.value                                                              as legacy_value,
        p.value                                                              as parity_value,
        n.value                                                              as nextgen_value
    from legacy_count l
    full outer join parity_count p
        on  l.block_date       = p.block_date
        and l.chain            = p.chain
        and l.contract_address = p.contract_address
    full outer join nextgen_count n
        on  coalesce(l.block_date, p.block_date)             = n.block_date
        and coalesce(l.chain, p.chain)                       = n.chain
        and coalesce(l.contract_address, p.contract_address) = n.contract_address
),

unioned as (
    select * from joined_all
    union all
    select * from joined_p2p
    union all
    select * from joined_count
)

select
    block_date,
    chain,
    contract_address,
    metric,
    legacy_value,
    parity_value,
    nextgen_value,

    abs(parity_value - legacy_value)::float as abs_diff_lg_parity,
    (abs(parity_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(parity_value)), 0)
    )::float as rel_diff_lg_parity,
    case
        when legacy_value is null or parity_value is null then 'missing_side'
        when parity_value > legacy_value then 'parity_above_legacy'
        when parity_value < legacy_value then 'parity_below_legacy'
        else 'equal'
    end::varchar as direction_lg_parity,

    abs(nextgen_value - legacy_value)::float as abs_diff_lg_nx,
    (abs(nextgen_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    )::float as rel_diff_lg_nx,
    case
        when legacy_value is null or nextgen_value is null then 'missing_side'
        when nextgen_value > legacy_value then 'nextgen_above_legacy'
        when nextgen_value < legacy_value then 'nextgen_below_legacy'
        else 'equal'
    end::varchar as direction_lg_nx,

    abs(nextgen_value - parity_value)::float as abs_diff_parity_nx,
    (abs(nextgen_value - parity_value)
        / nullif(greatest(abs(parity_value), abs(nextgen_value)), 0)
    )::float as rel_diff_parity_nx,
    case
        when parity_value is null or nextgen_value is null then 'missing_side'
        when nextgen_value > parity_value then 'nextgen_above_parity'
        when nextgen_value < parity_value then 'nextgen_below_parity'
        else 'equal'
    end::varchar as direction_parity_nx,

    case
        when legacy_value is not null and parity_value is not null and nextgen_value is not null
            then 'all_three'
        when legacy_value is not null and parity_value is null and nextgen_value is null
            then 'legacy_only'
        when legacy_value is null and parity_value is not null and nextgen_value is null
            then 'parity_only'
        when legacy_value is null and parity_value is null and nextgen_value is not null
            then 'nextgen_only'
        when legacy_value is null and parity_value is not null and nextgen_value is not null
            then 'legacy_methodology_missing'
        when legacy_value is not null and parity_value is null and nextgen_value is not null
            then 'parity_methodology_missing'
        when legacy_value is not null and parity_value is not null and nextgen_value is null
            then 'nextgen_methodology_missing'
        else 'unknown'
    end::varchar as join_state,

    case metric
        when 'transfer_volume_all' then '{{ parity_status_all }}'
        when 'transfer_volume_p2p' then '{{ parity_status_p2p }}'
        when 'transfer_count'      then '{{ parity_status_count }}'
    end::varchar as parity_status
from unioned
