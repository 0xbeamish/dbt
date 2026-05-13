{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_p2p",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin transfer volume (p2p branch) per
    (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (master plan §1.6 hybrid):
      - legacy:  fact_ethereum_stablecoin_metrics_p2p
                 (legacy applies tx-level cex_filter + contract-address exclusion at
                  the materialized level — see legacy_sources.yml description)
      - nextgen: parity_agg_daily_token_transfer_metrics
                 (parity cube applies legacy `_all` methodology via `legacy_all_filter`
                  macro at the cube layer; this view's `labeled_transfer_type='p2p'`
                  filter naturally excludes mint/burn/cex_internal via the labeling
                  taxonomy. ~0.05% self-transfer residual accepted per Joanna's
                  empirical decomp; strict legacy `_p2p` semantic available via
                  `legacy_p2p_filter` macro for future consumers).

    Status semantics + parity_status — see vw_comparison_stablecoin_transfer_volume_all.

    Cross-ref: Lens V1 §3.2, master plan §1, metrics_parity_index.yml @
        stablecoin_transfer_volume_p2p (parity_warn).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_p2p', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_p2p', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_p2p', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_p2p', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_p2p', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                              as block_date,
        'ethereum'                              as chain,
        lower(contract_address)                 as contract_address,
        sum(stablecoin_transfer_volume)::float  as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_p2p') }}
    where date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen as (
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        sum(transfer_volume_usd)::float as value
    from {{ ref('parity_agg_daily_token_transfer_metrics') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type = 'p2p'
      and block_date >= dateadd('day', -90, current_date)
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
    'stablecoin_transfer_volume_p2p'::varchar  as metric,
    'legacy'::varchar                           as source,
    legacy_value                                as value,
    {{ warn_relative }}::float                  as tolerance_relative,
    {{ absolute_floor }}::float                 as tolerance_absolute,
    0::float                                    as abs_diff_vs_lg,
    0::float                                    as rel_diff_vs_lg,
    '{{ direction }}'::varchar                  as direction,
    case when legacy_value is null then 'info' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar              as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_volume_p2p'::varchar  as metric,
    'nextgen'::varchar                          as source,
    nextgen_value                               as value,
    {{ warn_relative }}::float                  as tolerance_relative,
    {{ absolute_floor }}::float                 as tolerance_absolute,
    -- NULL semantics: arithmetic propagates NULL through abs() / `-` (JY trace).
    abs(nextgen_value - legacy_value)::float    as abs_diff_vs_lg,
    (abs(nextgen_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    )::float                                    as rel_diff_vs_lg,
    '{{ direction }}'::varchar                  as direction,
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
    end::varchar                                as status,
    '{{ parity_status }}'::varchar              as parity_status
from paired
