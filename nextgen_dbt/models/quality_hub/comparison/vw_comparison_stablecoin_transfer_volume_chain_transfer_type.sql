{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_chain_transfer_type",
    materialized="view"
) }}

{#
    Phase 4 (flavor-pair) comparison view — stablecoin transfer volume per
    (block_date, chain, labeled_transfer_type). Long-form: one row per source.

    Sources at chain×transfer_type grain (post 2026-05-20 Phase 4 flavor-pair extension):
      - legacy:           NULL (legacy `fact_<chain>_stablecoin_metrics_all` has NO
                          transfer_type decomposition; no per-(chain, transfer_type)
                          comparison value can be derived. Emitted explicitly so the
                          three-arm shape matches the rest of the comparison family.)
      - nextgen_scrubbed: agg_daily_evm_token_metrics_chain_transfer_type
                          .transfer_volume_usd_scrubbed (legacy `_all` filter set
                          `amount_usd_legacy > 0` baked into cube; NO mint/burn carve-out
                          because transfer_type IS in the grain — consumers filter at
                          query time).
      - nextgen_raw:      same cube, .transfer_volume_usd_raw (full universe, no filters)

    **Standalone — Option C (per Chris ratify tg 6036).** This view is NOT pivoted into
    `agg_comparison_chain_contract_date` SSOT — the chain×transfer_type cube's natural
    grain (`labeled_transfer_type`) doesn't fit the SSOT's `(block_date, chain,
    contract_address, metric)` uniqueness contract without an encoding workaround.
    Encoding `labeled_transfer_type` into the `contract_address` slot would conflate
    distinct dimensions + commit downstream consumers to a coupling that a future SSOT
    pivot (e.g., to `(metric, metric_value, aggregate_keys)`) would have to unwind.
    SSOT-integration design is a deliberate follow-up; tracked at the SSOT-design
    GitHub issue (cross-link below).

    Mirrors Phase 3 (by_entity) Option C standalone shape (PR #4991). Useful diagnostic
    axis: `_scrubbed` vs `_raw` per (chain, transfer_type) — internal-nextgen drift
    surfaces the filter shape.

    **Comparison semantic.** Because legacy lacks transfer_type, the legacy arm is
    intentionally degenerate — `legacy_value` is always NULL, and per-row status is
    'info' (no useful legacy comparison can be made at this grain without an upstream
    schema change to the legacy fact).

    Companion to `vw_comparison_stablecoin_transfer_volume_chain_token` (Phase 1
    chain×token pilot) and `vw_comparison_stablecoin_transfer_volume_all` (legacy
    all-grain). Phase 4 of the 4-PR flavor-pair initiative.

    Status semantics — same warn × 5 = fail per master plan §F-RECON.
    parity_status: parity_warn (mirrors transfer_volume_all band).

    Cross-ref: Multi-lens synthesis 2026-05-20-dbt-metrics-evm-multilens-synthesis.md;
        Phase 1 pilot vw_comparison_stablecoin_transfer_volume_chain_token (#4976);
        Phase 2 #4989 (symbol + symbol_transfer_type); Phase 3 #4991 (by_entity —
        Option C standalone precedent); Joanna's follow-up SSOT-design issue #4990
        (parallel question for by_entity grain).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_transfer_type', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_transfer_type', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_transfer_type', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_transfer_type', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_transfer_type', 'parity_status') %}

with nextgen_scrubbed as (
    -- Chain×transfer_type-grain cube reads `_scrubbed` directly — legacy `_all` filter
    -- set (`amount_usd_legacy > 0`) already baked into the cube column. NO mint/burn
    -- carve-out at this grain (transfer_type IS in grain; mint/burn ARE their own rows).
    select
        block_date,
        chain,
        labeled_transfer_type,
        transfer_volume_usd_scrubbed::float            as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_asset_class_transfer_type') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    -- `_raw` flavor: full universe, no filters.
    select
        block_date,
        chain,
        labeled_transfer_type,
        transfer_volume_usd_raw::float                 as value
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
        -- Legacy has no transfer_type decomposition; legacy_value is NULL by construction.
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
    'stablecoin_transfer_volume_chain_transfer_type'::varchar  as metric,
    'legacy'::varchar                                          as source,
    legacy_value                                               as value,
    {{ warn_relative }}::float                                 as tolerance_relative,
    {{ absolute_floor }}::float                                as tolerance_absolute,
    0::float                                                   as abs_diff_vs_lg,
    0::float                                                   as rel_diff_vs_lg,
    '{{ direction }}'::varchar                                 as direction,
    'info'::varchar                                            as status,
    '{{ parity_status }}'::varchar                             as parity_status
from paired

union all

select
    block_date,
    chain,
    labeled_transfer_type,
    'stablecoin_transfer_volume_chain_transfer_type'::varchar  as metric,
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
    -- legacy_value is always NULL at this grain → status is 'info' by construction.
    'info'::varchar                                            as status,
    '{{ parity_status }}'::varchar                             as parity_status
from paired

union all

select
    block_date,
    chain,
    labeled_transfer_type,
    'stablecoin_transfer_volume_chain_transfer_type'::varchar  as metric,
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
    -- legacy_value is always NULL at this grain → status is 'info' by construction.
    'info'::varchar                                            as status,
    '{{ parity_status }}'::varchar                             as parity_status
from paired
