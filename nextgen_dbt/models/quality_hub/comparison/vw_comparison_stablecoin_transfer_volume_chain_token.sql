{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_chain_token",
    materialized="view"
) }}

{#
    Phase 1 (flavor-pair pilot) comparison view — stablecoin transfer volume per
    (block_date, chain, contract_address). Long-form: one row per source.

    Sources at chain×token grain (post 2026-05-20 flavor-pair pilot):
      - legacy:           fact_ethereum_stablecoin_metrics_all
                          (sum stablecoin_transfer_volume across address-rows per contract-day)
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_chain_contract.transfer_volume_usd_scrubbed
                          (legacy `_all` filter set + mint/burn exclusion baked into the cube;
                          no consumer-side filter needed — transfer_type is collapsed in cube grain)
      - nextgen_raw:      agg_daily_evm_transfer_metrics_chain_contract.transfer_volume_usd_raw
                          (full universe, no filters)

    Companion to `vw_comparison_stablecoin_transfer_volume_all` (which reads from the
    contract+transfer_type-grain SSOT cube and SUMs across transfer_type). This view reads
    chain×token-grain natively — eliminates the consumer-side SUM-across-transfer_type tax
    AND consumes the cube's paired `_raw`/`_scrubbed` flavor columns directly.

    Phase 1 pilot of the 4-PR flavor-pair initiative — Phases 2-4 fan out to symbol,
    by_entity, chain_transfer_type grains using the same per-metric-view + paired-column
    pattern established here.

    Status semantics — same warn × 5 = fail per master plan §F-RECON.
    parity_status: parity_warn (ratified comparison band, mirrors transfer_volume_all).

    Cross-ref: Multi-lens synthesis 2026-05-20-dbt-metrics-evm-multilens-synthesis.md;
        sibling view vw_comparison_stablecoin_transfer_volume_all.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_token', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_token', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_token', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_token', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_volume_chain_token', 'parity_status') %}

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
    -- Chain×token-grain cube reads `_scrubbed` directly — mint/burn exclusion + legacy
    -- `_all` filter set already baked into the cube column (no consumer-side filter needed).
    select
        block_date,
        chain,
        lower(contract_address)                  as contract_address,
        transfer_volume_usd_scrubbed::float      as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    -- `_raw` flavor: full universe, no filters. Reads from chain×token cube directly.
    select
        block_date,
        chain,
        lower(contract_address)             as contract_address,
        transfer_volume_usd_raw::float      as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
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
    'stablecoin_transfer_volume_chain_token'::varchar  as metric,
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
    'stablecoin_transfer_volume_chain_token'::varchar  as metric,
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
    'stablecoin_transfer_volume_chain_token'::varchar  as metric,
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
