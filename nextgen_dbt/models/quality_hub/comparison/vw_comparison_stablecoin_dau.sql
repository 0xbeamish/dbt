{{ config(
    alias="vw_comparison_stablecoin_dau",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin DAU (distinct senders) per
    (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (master plan §1.6 hybrid + §3 lock):
      - legacy:  fact_ethereum_stablecoin_metrics_all
                 (per-(address, contract, date); COUNT(DISTINCT from_address) per
                  contract-day mirrors parity_index legacy DAU query)
      - nextgen: vw_evm_token_transfers_labeled DIRECT (cube can't serve distinct
                 counts due to non-additivity of COUNT(DISTINCT) across labeled_
                 transfer_type rows). Consumes `legacy_all_filter` macro for
                 apples-to-apples legacy `_all` semantic filtering before the
                 COUNT(DISTINCT) aggregation. The same per-branch macro feeds the
                 parity cube and this view, byte-identical compiled SQL for the
                 Phase 1+2 filter chain.

                 Pre-2026-05-13 (#4515): this view + the parity cube both consumed
                 `apply_legacy_methodology_filters` which applied the strict p2p
                 filter chain (self-transfer + intra-CEX/MM exclusion) universally.
                 That dropped rows legacy `_all` keeps, producing -12.8% drift on
                 USDC, -14% on USDT. Fix: per-branch macro family.

    Methodology — DAU aggregation does NOT exclude mint/burn senders here. Reason:
    legacy fact_ethereum_stablecoin_metrics_all has no labeled_transfer_type column,
    so its COUNT(DISTINCT from_address) is taken across all transfer rows including
    mint/burn. Parity requires apples-to-apples; nextgen mirrors legacy's universe.
    (Per parity_index NOTE on stablecoin_dau metric.)

    Status semantics + parity_status — see vw_comparison_stablecoin_transfer_volume_all.
    parity_status is parity_warn (ratified comparison band).

    Cross-ref: Lens V1 §3.2, master plan §1 + §3 + §8 lock #3, metrics_parity_index.yml @
        stablecoin_dau (parity_warn), apply_legacy_methodology_filters macro.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_dau', 'parity_status') %}

{# Legacy `_all` filter chain — Phase 1 (priced) + Phase 2 (NULL/zero amount only).
   DAU semantically aligns to legacy `_all` branch (fact_ethereum_stablecoin_metrics_all
   has no labeled_transfer_type column; its COUNT(DISTINCT from_address) is taken across
   all transfer rows except mint/burn). Previous call to apply_legacy_methodology_filters
   over-filtered self-transfer + intra-CEX/MM rows that legacy DAU includes (#4515). #}
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=90,
    only_run_chains=['ethereum'],
    bridge_table_name='_sc_detected_contracts'
) }}

stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                          as block_date,
        'ethereum'                          as chain,
        lower(contract_address)             as contract_address,
        count(distinct from_address)::float as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

nextgen as (
    select
        block_date,
        chain,
        lower(contract_address)             as contract_address,
        count(distinct from_address)::float as value
    from stablecoin_transfers_clean
    where lower(contract_address) in (select contract_address from stablecoin_universe)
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
    'stablecoin_dau'::varchar       as metric,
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
    'stablecoin_dau'::varchar       as metric,
    'nextgen'::varchar              as source,
    nextgen_value                   as value,
    {{ warn_relative }}::float      as tolerance_relative,
    {{ absolute_floor }}::float     as tolerance_absolute,
    -- NULL semantics: arithmetic propagates NULL through abs() / `-` (JY trace).
    abs(nextgen_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    )::float                         as rel_diff_vs_lg,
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
