{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_symbol",
    materialized="view"
) }}

{#
    Phase 2 (flavor-pair fan-out) comparison view — stablecoin transfer volume per
    (block_date, chain, contract_address) sourced from the symbol-grain cube. Long-form:
    one row per source.

    Sources at symbol grain (post 2026-05-20 Phase 2 flavor-pair extension):
      - legacy:           fact_ethereum_stablecoin_metrics_all
                          (sum stablecoin_transfer_volume across address-rows per contract-day)
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_symbol.transfer_volume_usd_scrubbed
                          (legacy `_all` filter set + mint/burn exclusion baked into the cube;
                          no consumer-side filter needed — transfer_type is collapsed in cube grain)
      - nextgen_raw:      agg_daily_evm_transfer_metrics_symbol.transfer_volume_usd_raw
                          (full universe, no filters)

    Key shape: emits `chain='ethereum'` literal + per-contract `contract_address` to fit
    the SSOT `agg_comparison_chain_contract_date` key (block_date, chain, contract_address,
    metric). At v1 ETH-only scope each symbol resolves 1:1 to a single (chain,
    contract_address) tuple — symbol cube rows fit the SSOT key cleanly. Cross-chain
    expansion will surface a multi-contract-per-symbol case that this view shape will
    NOT survive without a key-shape revisit; tracked as Phase 3+ follow-up. The metric
    NAME `stablecoin_transfer_volume_symbol` discriminates symbol-grain rows from
    chain×token-grain rows on the same key.

    Companion to `vw_comparison_stablecoin_transfer_volume_all` (which reads from the
    contract+transfer_type-grain SSOT cube and SUMs across transfer_type) and
    `vw_comparison_stablecoin_transfer_volume_chain_token` (which reads from the
    chain×token-grain cube). This view reads the symbol-grain cube directly — at
    ETH-only scope identical to chain×token; at cross-chain rollout would aggregate
    across chains.

    Phase 2 of the 4-PR flavor-pair initiative — Phase 3 (by_entity) + Phase 4
    (chain×transfer_type) fan out using the same per-metric-view + paired-column pattern.

    Status semantics — same warn × 5 = fail per master plan §F-RECON.
    parity_status: parity_warn (ratified comparison band, mirrors transfer_volume_all).

    Cross-ref: Multi-lens synthesis 2026-05-20-dbt-metrics-evm-multilens-synthesis.md;
        Phase 1 pilot vw_comparison_stablecoin_transfer_volume_chain_token (#4976).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_symbol', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_symbol', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_symbol', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_symbol', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_symbol', 'parity_status') %}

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

nextgen_scrubbed as (
    -- Symbol-grain cube reads `_scrubbed` directly — mint/burn exclusion + legacy
    -- `_all` filter set already baked into the cube column. Emits `chain='ethereum'`
    -- literal (symbol cube is chainless; v1 scope is ETH-only).
    select
        block_date,
        'ethereum'                               as chain,
        lower(contract_address)                  as contract_address,
        transfer_volume_usd_scrubbed::float      as value
    from {{ ref('agg_daily_evm_transfer_metrics_symbol') }}
    where block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    -- `_raw` flavor: full universe, no filters. Reads from symbol cube directly.
    select
        block_date,
        'ethereum'                          as chain,
        lower(contract_address)             as contract_address,
        transfer_volume_usd_raw::float      as value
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
    'stablecoin_transfer_volume_symbol'::varchar       as metric,
    'legacy'::varchar                                   as source,
    legacy_value                                        as value,
    {{ warn_relative }}::float                          as tolerance_relative,
    {{ absolute_floor }}::float                         as tolerance_absolute,
    0::float                                            as abs_diff_vs_lg,
    0::float                                            as rel_diff_vs_lg,
    '{{ direction }}'::varchar                          as direction,
    case when legacy_value is null then 'unavailable' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar                      as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_volume_symbol'::varchar       as metric,
    'nextgen_scrubbed'::varchar                         as source,
    nextgen_scrubbed_value                              as value,
    {{ warn_relative }}::float                          as tolerance_relative,
    {{ absolute_floor }}::float                         as tolerance_absolute,
    abs(nextgen_scrubbed_value - legacy_value)::float   as abs_diff_vs_lg,
    (abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
    )::float                                            as rel_diff_vs_lg,
    '{{ direction }}'::varchar                          as direction,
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
    end::varchar                                        as status,
    '{{ parity_status }}'::varchar                      as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_volume_symbol'::varchar       as metric,
    'nextgen_raw'::varchar                              as source,
    nextgen_raw_value                                   as value,
    {{ warn_relative }}::float                          as tolerance_relative,
    {{ absolute_floor }}::float                         as tolerance_absolute,
    abs(nextgen_raw_value - legacy_value)::float        as abs_diff_vs_lg,
    (abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
    )::float                                            as rel_diff_vs_lg,
    '{{ direction }}'::varchar                          as direction,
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
    end::varchar                                        as status,
    '{{ parity_status }}'::varchar                      as parity_status
from paired
