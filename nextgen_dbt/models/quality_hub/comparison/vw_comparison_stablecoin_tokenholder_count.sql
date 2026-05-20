{{ config(
    alias="vw_comparison_stablecoin_tokenholder_count",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin token-holder count (distinct addresses
    with non-zero balance) per (block_date, chain, contract_address). Long-form:
    one row per source.

    THIN — quality_hub principle #1 (compare-only, no re-derivation): per Chris tg 3631
    audit. Nextgen CTEs pull pre-aggregated columns from `agg_daily_evm_token_supply`,
    which already does the per-contract-per-day COUNT DISTINCT against the forward-filled
    snapshot (Akhil ART-7631). No re-derivation here.

    Source dispatch (three-arm shape):
      - legacy:           agg_daily_stablecoin_breakdown_with_labels_silver
                          (COUNT(DISTINCT address) WHERE stablecoin_supply > 0 —
                           jointly applies Fork-C5-equivalent zeroing upstream + a
                           2-decimal storage precision floor at ~$0.005 USD)
      - nextgen_scrubbed: agg_daily_evm_token_supply.holder_count_dust_filtered
                          (compositional: Fork C5 umbrella + $0.005 USD floor —
                           mirrors the legacy joint-filter semantic exactly; this is
                           the primary parity arm consumed by the SSOT pivot's
                           nextgen_scrubbed_value column)
      - nextgen_all:      agg_daily_evm_token_supply.holder_count_raw
                          (every address with balance_native > 0 — canonical raw)

    Why the nextgen_scrubbed source label points at the compositional dust_filtered
    column: per the compositional naming ratified for the holder_count family, each
    suffix ADDS a filter (_raw → _scrubbed → _dust_filtered = _scrubbed + dust). The
    QH parity gate needs the tightest legacy mirror, which is the compositional arm.
    The Fork-C5-only-no-dust arm (holder_count_scrubbed at the cube layer) is not
    surfaced in this comparison view — it is available as a diagnostic on the cube
    itself for analysts who want the Fork-C5-only view. See
    documentation/metrics/definitions/tokenholder_count.md for the full three-arm
    semantic.

    Status semantics + parity_status — see vw_comparison_stablecoin_transfer_volume_all.
    parity_status is pending_phase_2 (UX renders unratified badge).

    Cross-ref: Lens V1 §3.2, master plan §1 + §3 + §8 lock #3, metrics_parity_index.yml @
        stablecoin_tokenholder_count (pending_phase_2). Chris tg 3631 audit + Lumbergh
        tg 3632 violation triage + Chris tg 3633 ratify (audit) + tg 3635 (parallel PR).
        documentation/metrics/definitions/tokenholder_count.md (dust-floor narrative).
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

nextgen_scrubbed as (
    -- Primary parity arm: reads holder_count_dust_filtered (compositional — Fork C5
    -- umbrella + $0.005 USD floor). Matches legacy stablecoin_supply > 0 effective
    -- filter exactly. The source label remains `nextgen_scrubbed` because the SSOT
    -- pivot (agg_comparison_chain_contract_date) keys on this label for the
    -- nextgen_scrubbed_value column consumed by downstream parity surfaces.
    select
        block_date,
        chain,
        lower(contract_address)              as contract_address,
        holder_count_dust_filtered::float    as value
    from {{ ref('agg_daily_evm_token_supply') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
),

nextgen_all as (
    -- holder_count_raw: every distinct holder address with positive balance — no filters.
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        holder_count_raw::float         as value
    from {{ ref('agg_daily_evm_token_supply') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
),

paired as (
    select
        coalesce(l.block_date, ns.block_date, na.block_date)                          as block_date,
        coalesce(l.chain, ns.chain, na.chain)                                         as chain,
        coalesce(l.contract_address, ns.contract_address, na.contract_address)        as contract_address,
        l.value  as legacy_value,
        ns.value as nextgen_scrubbed_value,
        na.value as nextgen_raw_value
    from legacy l
    full outer join nextgen_scrubbed ns
        on  l.block_date       = ns.block_date
        and l.chain            = ns.chain
        and l.contract_address = ns.contract_address
    full outer join nextgen_all na
        on  coalesce(l.block_date, ns.block_date)             = na.block_date
        and coalesce(l.chain, ns.chain)                       = na.chain
        and coalesce(l.contract_address, ns.contract_address) = na.contract_address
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
    'nextgen_scrubbed'::varchar             as source,
    nextgen_scrubbed_value                  as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    abs(nextgen_scrubbed_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
    )::float                                 as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
    case
        when legacy_value is null or nextgen_scrubbed_value is null then 'info'
        when abs(nextgen_scrubbed_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(nextgen_scrubbed_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(nextgen_scrubbed_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                            as status,
    '{{ parity_status }}'::varchar          as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_tokenholder_count'::varchar as metric,
    'nextgen_raw'::varchar                  as source,
    nextgen_raw_value                       as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    abs(nextgen_raw_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
    )::float                                 as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
    case
        when legacy_value is null or nextgen_raw_value is null then 'info'
        when abs(nextgen_raw_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(nextgen_raw_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(nextgen_raw_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                            as status,
    '{{ parity_status }}'::varchar          as parity_status
from paired

