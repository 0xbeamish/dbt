{{ config(
    alias="vw_comparison_stablecoin_tokenholder_count",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin token-holder count (distinct addresses
    with non-zero balance) per (block_date, chain, contract_address). Long-form:
    one row per source.

    Source dispatch (master plan §1.6 hybrid):
      - legacy:  agg_daily_stablecoin_breakdown_with_labels_silver
                 (per-(address, contract, chain, date) breakdown; COUNT(DISTINCT address)
                  WHERE stablecoin_supply > 0 mirrors parity_index legacy query)
      - nextgen: vw_evm_address_balances_labeled DIRECT (BALANCE-side, NOT transfer-side)

    BALANCE-SIDE FILTER NOTE — apply_legacy_methodology_filters macro DOES NOT apply here.
    The macro consolidates 4 transfer-only semantic filters (COALESCE-to-1 pricing, NULL/
    zero amount, self-transfer, intra-CEX/MM exclusion) — none have balance-side analogues
    on a balance snapshot. Inline the 3-predicate balance filter (`chain`, `token_asset_class`,
    `balance_native > 0`) per parity_index legacy query verbatim.
    Decision rationale: master plan §3 lock targets transfer-methodology drift surface;
    balance-side has no methodology stack to drift. Wrapping 3 trivial predicates in a
    sibling macro adds indirection without reducing drift risk. Documented per
    /weigh-development-paths review (PR-B authoring).
    Flip condition: if Phase 2 introduces non-trivial balance-side semantics (dust-threshold
    reconciliation, label exclusion), extract the macro and refactor consumers in one PR.

    Status semantics + parity_status — see vw_comparison_stablecoin_transfer_volume_all.
    parity_status is pending_phase_2 (UX renders unratified badge).

    Cross-ref: Lens V1 §3.2, master plan §1 + §3 + §8 lock #3, metrics_parity_index.yml @
        stablecoin_tokenholder_count (pending_phase_2).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_tokenholder_count', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                                                                  as block_date,
        'ethereum'                                                                  as chain,
        lower(contract_address)                                                     as contract_address,
        count(distinct case when stablecoin_supply > 0 then address end)::float     as value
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
        lower(contract_address)                 as contract_address,
        count(distinct address)::float          as value
    from {{ ref('vw_evm_address_balances_labeled') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and balance_native > 0
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

paired as (
    select
        coalesce(l.block_date, n.block_date)             as block_date,
        coalesce(l.chain, n.chain)                       as chain,
        coalesce(l.contract_address, n.contract_address) as contract_address,
        l.value as legacy_value,
        n.value as nextgen_value
    from legacy l
    full outer join nextgen n
        on  l.block_date       = n.block_date
        and l.chain            = n.chain
        and l.contract_address = n.contract_address
)

select
    block_date,
    chain,
    contract_address,
    'stablecoin_tokenholder_count'::varchar as metric,
    'legacy'::varchar                       as source,
    legacy_value                            as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    0::float                                as abs_diff_vs_lg,
    0::float                                as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
    case when legacy_value is null then 'info' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar          as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_tokenholder_count'::varchar as metric,
    'nextgen'::varchar                      as source,
    nextgen_value                           as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    abs(coalesce(nextgen_value, 0) - coalesce(legacy_value, 0))::float as abs_diff_vs_lg,
    case
        when legacy_value is null or nextgen_value is null then null
        else abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    end::float                              as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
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
    end::varchar                            as status,
    '{{ parity_status }}'::varchar          as parity_status
from paired
