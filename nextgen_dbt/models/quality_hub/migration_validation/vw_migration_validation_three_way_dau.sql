{{ config(
    alias="vw_migration_validation_three_way_dau",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Three-way migration-validation drilldown for stablecoin DAU.

    DAU is derived directly at contract-day grain because distinct sender counts
    are not closed under downstream SUM. As in the comparison DAU view, legacy has
    no labeled_transfer_type column, so parity and nextgen count senders over the
    same stablecoin universe rather than excluding mint/burn senders.

    Macro choice — `legacy_all_filter` (not `legacy_p2p_filter`): DAU semantically
    aligns to legacy `_all` branch per #4516 + `vw_comparison_stablecoin_dau`. The
    deprecated `apply_legacy_methodology_filters` over-filtered self-transfer +
    intra-CEX/MM rows that legacy DAU keeps; #4516 split the macro into per-branch
    siblings so DAU's parity arm reads the same `_all` semantic filter chain as
    the parity cube. See `legacy_all_filter.sql` docstring for the rationale.
#}

{%- set parity_status = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'parity_status') %}

{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=30,
    only_run_chains=['ethereum'],
    bridge_table_name='_sc_detected_contracts'
) }}

stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                          as block_date,
        'ethereum'::varchar                 as chain,
        lower(contract_address)             as contract_address,
        count(distinct from_address)::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -30, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

parity as (
    select
        block_date,
        chain,
        lower(contract_address)             as contract_address,
        count(distinct from_address)::float as value
    from stablecoin_transfers_clean
    where lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen as (
    select
        ttl.block_date,
        ttl.chain,
        lower(ttl.contract_address)         as contract_address,
        count(distinct ttl.from_address)::float as value
    from {{ ref('vw_evm_token_transfers_labeled') }} ttl
    where ttl.block_date >= dateadd('day', -30, current_date)
      and ttl.chain = 'ethereum'
      and ttl.token_asset_class = 'stablecoin'
      and lower(ttl.contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

joined as (
    select
        coalesce(l.block_date, p.block_date, n.block_date)                   as block_date,
        coalesce(l.chain, p.chain, n.chain)                                  as chain,
        coalesce(l.contract_address, p.contract_address, n.contract_address) as contract_address,
        'dau'::varchar                                                       as metric,
        l.value                                                              as legacy_value,
        p.value                                                              as parity_value,
        n.value                                                              as nextgen_value
    from legacy l
    full outer join parity p
        on  l.block_date       = p.block_date
        and l.chain            = p.chain
        and l.contract_address = p.contract_address
    full outer join nextgen n
        on  coalesce(l.block_date, p.block_date)             = n.block_date
        and coalesce(l.chain, p.chain)                       = n.chain
        and coalesce(l.contract_address, p.contract_address) = n.contract_address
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

    '{{ parity_status }}'::varchar as parity_status
from joined
