{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_all",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin transfer volume (all branch) per
    (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (master plan §1.6 hybrid):
      - legacy:  fact_ethereum_stablecoin_metrics_all
                 (sum stablecoin_transfer_volume across address-rows per contract-day)
      - nextgen: parity_agg_daily_token_transfer_metrics
                 (parity cube already applies legacy methodology via the apply_legacy_
                  methodology_filters macro from PR #4380; sum transfer_volume_usd across
                  labeled_transfer_type ≠ mint/burn per contract-day)

    Status semantics — warn × 5 = fail per master plan §F-RECON (Bolton reconciliation):
      - source='legacy':  rel_diff_vs_lg=0, status='pass' (canonical reference)
      - source='nextgen': rel_diff_vs_lg = |nx-lg| / max(|lg|,|nx|)
                          status thresholded against warn_relative / fail_relative,
                          with absolute_floor as the noise-floor short-circuit.
                          status='info' when either side null (one source missing the day).

    parity_status mirrors metrics_parity_index.yml — UX renders an "unratified" badge
    for pending_phase_2 rows. Phase 1.5 ETH-only.

    Cross-ref: Lens V1 §3.2, master plan §1, metrics_parity_index.yml @
        stablecoin_transfer_volume_all (parity_warn).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_all', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_all', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_all', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_all', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_all', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                              as block_date,
        'ethereum'                              as chain,
        lower(contract_address)                 as contract_address,
        sum(stablecoin_transfer_volume)::float  as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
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
      and labeled_transfer_type not in ('mint', 'burn')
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
    'stablecoin_transfer_volume_all'::varchar  as metric,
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
    'stablecoin_transfer_volume_all'::varchar  as metric,
    'nextgen'::varchar                          as source,
    nextgen_value                               as value,
    {{ warn_relative }}::float                  as tolerance_relative,
    {{ absolute_floor }}::float                 as tolerance_absolute,
    abs(coalesce(nextgen_value, 0) - coalesce(legacy_value, 0))::float as abs_diff_vs_lg,
    case
        when legacy_value is null or nextgen_value is null then null
        else abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    end::float                                  as rel_diff_vs_lg,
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
