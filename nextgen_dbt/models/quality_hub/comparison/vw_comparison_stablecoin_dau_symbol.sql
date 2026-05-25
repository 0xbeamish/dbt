{{ config(
    alias="vw_comparison_stablecoin_dau_symbol",
    materialized="view"
) }}

{#
    Phase 2 (flavor-pair fan-out) comparison view — stablecoin DAU (distinct senders)
    per (block_date, chain, contract_address) sourced from the symbol-grain cube.
    Long-form: one row per source.

    Sources at symbol grain (post 2026-05-20 Phase 2 flavor-pair extension):
      - legacy:           fact_ethereum_stablecoin_metrics_all
                          (COUNT(DISTINCT from_address) per (contract, date) — mirrors
                          parity_index legacy DAU query)
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_symbol.unique_senders_scrubbed
                          (STRICT-A: mint/burn rows excluded entirely from DISTINCT count;
                          legacy `_all` filter set + mint/burn carve-out baked into cube)
      - nextgen_raw:      agg_daily_evm_transfer_metrics_symbol.unique_senders_raw
                          (full universe — every from_address that appeared on a stablecoin
                          transfer at any labeled_transfer_type)

    Key shape: emits `chain='ethereum'` literal + per-contract `contract_address` to fit
    the SSOT key. v1 ETH-only assumption: each symbol resolves 1:1 to a single (chain,
    contract_address). Cross-chain expansion will produce per-symbol DAU != per-(chain,
    contract) DAU (a wallet active on the same symbol across two chains counts once at
    the symbol grain, twice at chain×contract grain) — Phase 3+ revisit needed; today
    symbol cube DAU == chain×token cube DAU for ETH-only single-contract symbols.

    Companion to `vw_comparison_stablecoin_dau` (address-grain source) and
    `vw_comparison_stablecoin_dau_chain_token` (chain×token-grain source). This view
    consumes symbol-grain pre-aggregated DAU directly — eliminates the consumer-side
    COUNT(DISTINCT) computation. Symbol cube DAU is grain-correct (GROUP BY collapses
    transfer_type so cross-type-sender double-counting is precluded).

    Methodology note: legacy fact_ethereum_stablecoin_metrics_all has no
    labeled_transfer_type column — DAU is taken across all rows including mint/burn senders.
    The `_scrubbed` arm here mirrors the LEGACY semantic via STRICT-A (exclude mint/burn),
    matching the existing vw_comparison_stablecoin_dau{,_chain_token} mint/burn-exclusion convention.

    Cross-ref: see vw_comparison_stablecoin_transfer_volume_symbol for the Phase 2 framing.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_symbol', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_symbol', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_dau_symbol', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_dau_symbol', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_symbol', 'parity_status') %}

with stablecoin_universe as (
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

nextgen_scrubbed as (
    -- Symbol cube reads `unique_senders_scrubbed` directly — STRICT-A (mint/burn
    -- exclusion + legacy `_all` filter set) is baked into the cube column. No
    -- consumer-side filter / re-derivation needed.
    select
        block_date,
        'ethereum'                           as chain,
        lower(contract_address)              as contract_address,
        unique_senders_scrubbed::float       as value
    from {{ ref('agg_daily_evm_transfer_metrics_symbol') }}
    where block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    -- `_raw` flavor: full universe — every from_address that appeared on a stablecoin
    -- transfer at any labeled_transfer_type. No filters.
    select
        block_date,
        'ethereum'                           as chain,
        lower(contract_address)              as contract_address,
        unique_senders_raw::float            as value
    from {{ ref('agg_daily_evm_transfer_metrics_symbol') }}
    where block_date >= dateadd('day', -90, current_date)
),

keys as (
    select block_date, chain, contract_address from legacy
    union
    select block_date, chain, contract_address from nextgen_scrubbed
    union
    select block_date, chain, contract_address from nextgen_raw
),

paired as (
    select
        k.block_date,
        k.chain,
        k.contract_address,
        l.value  as legacy_value,
        ns.value as nextgen_scrubbed_value,
        nr.value as nextgen_raw_value
    from keys k
    left join legacy l
        on  k.block_date       = l.block_date
        and k.chain            = l.chain
        and k.contract_address = l.contract_address
    left join nextgen_scrubbed ns
        on  k.block_date       = ns.block_date
        and k.chain            = ns.chain
        and k.contract_address = ns.contract_address
    left join nextgen_raw nr
        on  k.block_date       = nr.block_date
        and k.chain            = nr.chain
        and k.contract_address = nr.contract_address
)

select
    block_date,
    chain,
    contract_address,
    'stablecoin_dau_symbol'::varchar       as metric,
    'legacy'::varchar                       as source,
    legacy_value                            as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    0::float                                as abs_diff_vs_lg,
    0::float                                as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
    case when legacy_value is null then 'unavailable' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar          as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_dau_symbol'::varchar       as metric,
    'nextgen_scrubbed'::varchar             as source,
    nextgen_scrubbed_value                  as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    abs(nextgen_scrubbed_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
    )::float                                as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
    case
        when legacy_value is null and nextgen_scrubbed_value is null then 'unavailable'
        when legacy_value is null then 'legacy_missing'
        when nextgen_scrubbed_value is null then 'parity_missing'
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
    'stablecoin_dau_symbol'::varchar       as metric,
    'nextgen_raw'::varchar                  as source,
    nextgen_raw_value                       as value,
    {{ warn_relative }}::float              as tolerance_relative,
    {{ absolute_floor }}::float             as tolerance_absolute,
    abs(nextgen_raw_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
    )::float                                as rel_diff_vs_lg,
    '{{ direction }}'::varchar              as direction,
    case
        when legacy_value is null and nextgen_raw_value is null then 'unavailable'
        when legacy_value is null then 'legacy_missing'
        when nextgen_raw_value is null then 'parity_missing'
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
