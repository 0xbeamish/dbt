{{ config(
    alias="vw_comparison_stablecoin_dau_chain_transfer_type",
    materialized="view"
) }}

{#
    Phase 4 (flavor-pair) comparison view — stablecoin DAU per
    (block_date, chain, labeled_transfer_type). Long-form: one row per source.

    Sources at chain×transfer_type grain (post 2026-05-20 Phase 4 flavor-pair extension):
      - legacy:           NULL (legacy `fact_<chain>_stablecoin_metrics_all` has NO
                          transfer_type decomposition; per-transfer-type DAU cannot be
                          derived from per-address legacy rows without ad-hoc per-row
                          classification — out of scope for this view).
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type.unique_senders_scrubbed
                          (legacy `_all` filter set `amount_usd_legacy > 0` applied via
                          CASE-WHEN against from_address — DISTINCT count is grain-correct
                          per (chain, transfer_type)).
      - nextgen_raw:      same cube, .unique_senders_raw (full universe; DISTINCT count
                          grain-correct per (chain, transfer_type)).

    **Standalone — Option C (per Chris ratify tg 6036).** This view is NOT pivoted into
    `agg_comparison_chain_contract_date` SSOT — see
    vw_comparison_stablecoin_transfer_volume_chain_transfer_type for the full rationale.
    SSOT-integration design is a deliberate follow-up; tracked at the SSOT-design GitHub
    issue (cross-link below).

    **Comparison semantic.** Legacy NULL → per-row status is always 'info'. Useful
    diagnostic: `_scrubbed` vs `_raw` per (chain, transfer_type) — surfaces senders
    dropped by the `amount_usd_legacy > 0` filter (most often senders whose only transfers
    at that (chain, transfer_type) on the day had NULL or zero `amount_usd`).

    Companion to `vw_comparison_stablecoin_dau_chain_token` (Phase 1) and
    `vw_comparison_stablecoin_dau` (legacy all-grain). Phase 4 of the 4-PR flavor-pair
    initiative.

    Status semantics — discrete-count band; mirrors `stablecoin_dau` thresholds.
    parity_status: parity_warn.

    Cross-ref: Multi-lens synthesis 2026-05-20-dbt-metrics-evm-multilens-synthesis.md;
        Phase 3 Option C standalone precedent (#4991); Joanna's follow-up SSOT-design
        issue #4990 (parallel question for by_entity grain).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_transfer_type', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_transfer_type', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_transfer_type', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_transfer_type', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_transfer_type', 'parity_status') %}

with nextgen_scrubbed as (
    select
        block_date,
        chain,
        labeled_transfer_type,
        unique_senders_scrubbed::float                 as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    select
        block_date,
        chain,
        labeled_transfer_type,
        unique_senders_raw::float                      as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
),

keys as (
    select block_date, chain, labeled_transfer_type from nextgen_scrubbed
    union
    select block_date, chain, labeled_transfer_type from nextgen_raw
),

paired as (
    select
        k.block_date,
        k.chain,
        k.labeled_transfer_type,
        cast(null as float) as legacy_value,
        ns.value as nextgen_scrubbed_value,
        nr.value as nextgen_raw_value
    from keys k
    left join nextgen_scrubbed ns
        on  k.block_date            = ns.block_date
        and k.chain                 = ns.chain
        and k.labeled_transfer_type = ns.labeled_transfer_type
    left join nextgen_raw nr
        on  k.block_date            = nr.block_date
        and k.chain                 = nr.chain
        and k.labeled_transfer_type = nr.labeled_transfer_type
)

select
    block_date,
    chain,
    labeled_transfer_type,
    'stablecoin_dau_chain_transfer_type'::varchar              as metric,
    'legacy'::varchar                                          as source,
    legacy_value                                               as value,
    {{ warn_relative }}::float                                 as tolerance_relative,
    {{ absolute_floor }}::float                                as tolerance_absolute,
    0::float                                                   as abs_diff_vs_lg,
    0::float                                                   as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                 as direction,
    'unavailable'::varchar                       as status,
    '{{ parity_status }}'::varchar                             as parity_status
from paired

union all

select
    block_date,
    chain,
    labeled_transfer_type,
    'stablecoin_dau_chain_transfer_type'::varchar              as metric,
    'nextgen_scrubbed'::varchar                                as source,
    nextgen_scrubbed_value                                     as value,
    {{ warn_relative }}::float                                 as tolerance_relative,
    {{ absolute_floor }}::float                                as tolerance_absolute,
    coalesce(abs(nextgen_scrubbed_value - legacy_value), 0)::float  as abs_diff_vs_lg,
    coalesce(
        abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0),
        0
    )::float                                                   as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                 as direction,
    case when nextgen_scrubbed_value is null then 'unavailable' else 'legacy_missing' end::varchar as status,
    '{{ parity_status }}'::varchar                             as parity_status
from paired

union all

select
    block_date,
    chain,
    labeled_transfer_type,
    'stablecoin_dau_chain_transfer_type'::varchar              as metric,
    'nextgen_raw'::varchar                                     as source,
    nextgen_raw_value                                          as value,
    {{ warn_relative }}::float                                 as tolerance_relative,
    {{ absolute_floor }}::float                                as tolerance_absolute,
    coalesce(abs(nextgen_raw_value - legacy_value), 0)::float  as abs_diff_vs_lg,
    coalesce(
        abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0),
        0
    )::float                                                   as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                 as direction,
    case when nextgen_raw_value is null then 'unavailable' else 'legacy_missing' end::varchar as status,
    '{{ parity_status }}'::varchar                             as parity_status
from paired
