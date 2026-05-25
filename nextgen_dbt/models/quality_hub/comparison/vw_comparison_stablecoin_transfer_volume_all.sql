{{ config(
    alias="vw_comparison_stablecoin_transfer_volume_all",
    materialized="view"
) }}

{#
    Migration-validation comparison view — stablecoin transfer volume (all branch)
    per (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (post-wide-cube cutover — parity surface folded into the production
    cube via paired `_raw` + `_scrubbed` columns; separate parity cube retired):
      - legacy:           fact_ethereum_stablecoin_metrics_all
                          (sum stablecoin_transfer_volume across address-rows per contract-day)
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_chain_contract_transfer_type
                          (`transfer_volume_usd_scrubbed` column — legacy `_all` methodology
                          applied at the cube layer; replaces the prior parity-cube arm)
      - nextgen_raw:      same cube, `transfer_volume_usd_raw` column
                          (full universe; intentional methodology divergences surface here)

    Status semantics — warn × 5 = fail per master plan §F-RECON (Bolton reconciliation):
      - source='legacy':           rel_diff_vs_lg=0, status='pass' (canonical reference)
      - source='nextgen_scrubbed': primary A↔B signal — rel_diff_vs_lg = |scrubbed - legacy| /
                                   max(|legacy|, |scrubbed|), thresholded against warn_relative /
                                   fail_relative, with absolute_floor as the noise-floor
                                   short-circuit
      - source='nextgen_raw':      diagnostic only — rel_diff_vs_lg = |raw - legacy| /
                                   max(|legacy|, |raw|); status='info' when either side null
                                   (one source missing the day)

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

nextgen_scrubbed as (
    -- 3-WAY axis: legacy methodology mirror — reads transfer_volume_usd_scrubbed
    -- from the wide cube (replaces the retired parity cube). Consumer-side
    -- mint/burn filter preserved (cube keeps labeled_transfer_type in grain).
    select
        block_date,
        chain,
        lower(contract_address)                  as contract_address,
        sum(transfer_volume_usd_scrubbed)::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
    where chain = 'ethereum'
      and labeled_transfer_type not in ('mint', 'burn')
      and block_date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
),

nextgen_all as (
    -- 3-WAY axis: raw flow — reads transfer_volume_usd_raw from the wide cube.
    select
        block_date,
        chain,
        lower(contract_address)             as contract_address,
        sum(transfer_volume_usd_raw)::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
    where chain = 'ethereum'
      and labeled_transfer_type not in ('mint', 'burn')
      and block_date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
),

keys as (
    select block_date, chain, contract_address from legacy
    union
    select block_date, chain, contract_address from nextgen_scrubbed
    union
    select block_date, chain, contract_address from nextgen_all
),

paired as (
    select
        k.block_date,
        k.chain,
        k.contract_address,
        l.value  as legacy_value,
        ns.value as nextgen_scrubbed_value,
        na.value as nextgen_raw_value
    from keys k
    left join legacy l
        on  k.block_date       = l.block_date
        and k.chain            = l.chain
        and k.contract_address = l.contract_address
    left join nextgen_scrubbed ns
        on  k.block_date       = ns.block_date
        and k.chain            = ns.chain
        and k.contract_address = ns.contract_address
    left join nextgen_all na
        on  k.block_date       = na.block_date
        and k.chain            = na.chain
        and k.contract_address = na.contract_address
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
    case when legacy_value is null then 'unavailable' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar              as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_volume_all'::varchar  as metric,
    'nextgen_scrubbed'::varchar                 as source,
    nextgen_scrubbed_value                      as value,
    {{ warn_relative }}::float                  as tolerance_relative,
    {{ absolute_floor }}::float                 as tolerance_absolute,
    abs(nextgen_scrubbed_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
    )::float                                    as rel_diff_vs_lg,
    '{{ direction }}'::varchar                  as direction,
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
    end::varchar                                as status,
    '{{ parity_status }}'::varchar              as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_volume_all'::varchar  as metric,
    'nextgen_raw'::varchar                      as source,
    nextgen_raw_value                           as value,
    {{ warn_relative }}::float                  as tolerance_relative,
    {{ absolute_floor }}::float                 as tolerance_absolute,
    abs(nextgen_raw_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_raw_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_raw_value)), 0)
    )::float                                    as rel_diff_vs_lg,
    '{{ direction }}'::varchar                  as direction,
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
    end::varchar                                as status,
    '{{ parity_status }}'::varchar              as parity_status
from paired
