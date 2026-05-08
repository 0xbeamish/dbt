{{ config(
    alias="vw_comparison_stablecoin_supply",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin supply per (block_date, chain, contract_address).
    THREE-WAY: legacy + nextgen + external. Long-form: one row per source.

    Source dispatch (master plan §1.6 hybrid; supply has external arm — see Lens V1 §3.3):
      - legacy:   agg_daily_stablecoin_breakdown_with_labels_silver
                  (per-(address, contract, chain, date); sum stablecoin_supply per
                   contract-day for chain-grain rollup at the cube layer)
      - nextgen:  vw_evm_address_balances_labeled DIRECT
                  (sum balance_usd per contract-day where balance_native > 0). Reads
                  from the labeled view directly because agg_daily_token_supply (the
                  dedicated nextgen supply cube, Phase 2.2) ships enabled=false until
                  the prod-enable PR ratifies. Both pipelines pull from the same
                  underlying labeled balance view per parity_index.tolerance.notes,
                  so labeled-view-direct is functionally equivalent to the cube path.
                  When agg_daily_token_supply enables, refactor the nextgen CTE to
                  ref it (equivalent results, less compute on this view).
      - external: vw_coingecko_daily_token_observations_by_chain
                  (peg value = price_usd × circulating_supply at (date, chain, contract))

    Status semantics for source='external' rows: rel_diff_vs_lg comparison vs legacy treats
    legacy as the canonical reference, matching the lg-vs-nx and ext-vs-lg axes; the cube
    layer pivots and computes the (nx, ext) pair as well per Lens V1 §3.2.

    parity_status mirrors metrics_parity_index.yml — pending_phase_2 here; UX renders
    the unratified badge.

    Cross-ref: Lens V1 §3.2 + §4.3 (3-way trace), master plan §1, metrics_parity_index.yml @
        stablecoin_supply (pending_phase_2).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_supply', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                       as block_date,
        'ethereum'                       as chain,
        lower(contract_address)          as contract_address,
        sum(stablecoin_supply)::float    as value
    from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
    where date >= dateadd('day', -90, current_date)
      and chain = 'ethereum'
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen as (
    select
        block_date,
        chain,
        lower(contract_address) as contract_address,
        sum(balance_usd)::float as value
    from {{ ref('vw_evm_address_balances_labeled') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and balance_native > 0
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

external_cg as (
    select
        cg.price_date                                       as block_date,
        cg.chain                                            as chain,
        lower(cg.contract_address)                          as contract_address,
        (cg.price_usd * cg.circulating_supply)::float       as value
    from {{ ref('vw_coingecko_daily_token_observations_by_chain') }} cg
    inner join stablecoin_universe u
        on lower(cg.contract_address) = u.contract_address
    where cg.chain = 'ethereum'
      and cg.price_date >= dateadd('day', -90, current_date)
      and cg.circulating_supply is not null
),

paired as (
    select
        coalesce(l.block_date, n.block_date, e.block_date)                      as block_date,
        coalesce(l.chain, n.chain, e.chain)                                     as chain,
        coalesce(l.contract_address, n.contract_address, e.contract_address)    as contract_address,
        l.value as legacy_value,
        n.value as nextgen_value,
        e.value as external_value
    from legacy l
    full outer join nextgen n
        on  l.block_date       = n.block_date
        and l.chain            = n.chain
        and l.contract_address = n.contract_address
    full outer join external_cg e
        on  coalesce(l.block_date, n.block_date)             = e.block_date
        and coalesce(l.chain, n.chain)                       = e.chain
        and coalesce(l.contract_address, n.contract_address) = e.contract_address
)

select
    block_date,
    chain,
    contract_address,
    'stablecoin_supply'::varchar    as metric,
    'legacy'::varchar               as source,
    legacy_value                    as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    0::float                        as abs_diff_vs_lg,
    0::float                        as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
    case when legacy_value is null then 'info' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_supply'::varchar    as metric,
    'nextgen'::varchar              as source,
    nextgen_value                   as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    abs(coalesce(nextgen_value, 0) - coalesce(legacy_value, 0))::float as abs_diff_vs_lg,
    case
        when legacy_value is null or nextgen_value is null then null
        else abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    end::float                      as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
    case
        when legacy_value is null or nextgen_value is null then 'info'
        when abs(nextgen_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                    as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_supply'::varchar    as metric,
    'external'::varchar             as source,
    external_value                  as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    abs(coalesce(external_value, 0) - coalesce(legacy_value, 0))::float as abs_diff_vs_lg,
    case
        when legacy_value is null or external_value is null then null
        else abs(external_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(external_value)), 0)
    end::float                      as rel_diff_vs_lg,
    '{{ direction }}'::varchar      as direction,
    case
        when legacy_value is null or external_value is null then 'info'
        when abs(external_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(external_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(external_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(external_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(external_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                    as status,
    '{{ parity_status }}'::varchar  as parity_status
from paired
