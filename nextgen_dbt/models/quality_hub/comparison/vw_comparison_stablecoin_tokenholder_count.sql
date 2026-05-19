{{ config(
    alias="vw_comparison_stablecoin_tokenholder_count",
    materialized="view"
) }}

{#
    Phase 1.5 comparison view — stablecoin token-holder count (distinct addresses
    with non-zero balance) per (block_date, chain, contract_address). Long-form:
    one row per source.

    THIN — quality_hub principle #1 (compare-only, no re-derivation): per Chris tg 3631
    audit. The nextgen CTE pulls `holder_count` from `agg_daily_evm_token_supply`, which
    already does the per-contract-per-day COUNT DISTINCT against the forward-filled
    snapshot (Akhil ART-7631). No re-derivation here.

    Source dispatch (master plan §1.6 hybrid):
      - legacy:  agg_daily_stablecoin_breakdown_with_labels_silver
                 (per-(address, contract, chain, date) breakdown; COUNT(DISTINCT address)
                  WHERE stablecoin_supply > 0 mirrors parity_index legacy query — kept
                  inline because legacy source IS per-address grain, the COUNT is the
                  rollup, not a re-computation)
      - nextgen: agg_daily_evm_token_supply.holder_count (production supply cube)

    Status semantics + parity_status — see vw_comparison_stablecoin_transfer_volume_all.
    parity_status is pending_phase_2 (UX renders unratified badge).

    Cross-ref: Lens V1 §3.2, master plan §1 + §3 + §8 lock #3, metrics_parity_index.yml @
        stablecoin_tokenholder_count (pending_phase_2). Chris tg 3631 audit + Lumbergh
        tg 3632 violation triage + Chris tg 3633 ratify (audit) + tg 3635 (parallel PR).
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
    -- holder_count_scrubbed mirrors legacy parity: Fork C5 umbrella zeros
    -- treasury/bridge/peg_stability_mechanism/premint addresses out of the DISTINCT count.
    -- Replaces the retired parity cube path.
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        holder_count_scrubbed::float    as value
    from {{ ref('agg_daily_evm_token_supply') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
),

nextgen_all as (
    -- holder_count_all: raw — every distinct holder address with positive balance.
    select
        block_date,
        chain,
        lower(contract_address)         as contract_address,
        holder_count_all::float         as value
    from {{ ref('agg_daily_evm_token_supply') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
),

paired as (
    select
        coalesce(l.block_date, ns.block_date, na.block_date)             as block_date,
        coalesce(l.chain, ns.chain, na.chain)                            as chain,
        coalesce(l.contract_address, ns.contract_address, na.contract_address) as contract_address,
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
