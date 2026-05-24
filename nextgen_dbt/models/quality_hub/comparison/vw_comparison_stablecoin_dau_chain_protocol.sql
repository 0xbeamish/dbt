{{ config(
    alias="vw_comparison_stablecoin_dau_chain_protocol",
    materialized="view"
) }}

{#
    Row #12 comparison view — stablecoin DAU per (block_date, chain, artemis_protocol_id).
    Reads the chain × protocol cube directly — cube's unique_senders_{raw,scrubbed} are
    already COUNT(DISTINCT) at protocol-grain, so view-side SUM-across-transfer_type
    NOT applicable here (DAU not closed under SUM).

    Sources:
      - legacy:           fact_ethereum_stablecoin_metrics_all (per-address grain) +
                          JOIN to gold_protocol_contracts.artemis_protocol_id → COUNT(DISTINCT
                          from_address) per (chain, protocol)-day. Mirrors the all-grain DAU
                          view's derivation — DAU is computed from the per-address-grain
                          fact, NOT a pre-aggregated column on it (no such column exists;
                          see column documentation in legacy_sources.yml for the canonical
                          column list).
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_chain_protocol.unique_senders_scrubbed
      - nextgen_raw:      same cube, .unique_senders_raw

    Semantic note — COUNT(DISTINCT from_address) at protocol grain dedupes a user
    active on multiple contracts within a single protocol-day; they're counted ONCE.
    A naive cross-contract SUM of per-contract counts would over-count such users.
    The COUNT(DISTINCT) baseline is the accurate one; parity thresholds (parity_warn +
    warn_relative / fail_relative in validation_thresholds.yml) were calibrated against
    the original specification — review threshold values once both arms populate
    against real data and surface drift if the empirical band differs.

    parity_status: parity_warn.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_protocol', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_protocol', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_protocol', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_protocol', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_dau_chain_protocol', 'parity_status') %}

with stablecoin_entities as (
    select
        artemis_chain_id,
        chain,
        lower(contract_address) as contract_address,
        artemis_protocol_id
    from {{ ref('gold_protocol_contracts') }}
    where is_current = true
      and asset_class = 'stablecoin'
      and artemis_protocol_id is not null
      and chain = 'ethereum'
),

legacy as (
    -- Recurrence-prevention: fact_ethereum_stablecoin_metrics_all is at
    -- per-(from_address, contract, date) grain. It has NO pre-aggregated DAU column;
    -- DAU must be derived via COUNT(DISTINCT from_address). Mirrors the all-grain
    -- DAU view's canonical pattern. Before SUMming any *_daily_* or *_addresses
    -- column on this fact table, verify against the column documentation in
    -- legacy_sources.yml — those names are hub-facing output aliases on aggregated
    -- views, not source-table columns.
    select
        l.date::date                                  as block_date,
        'ethereum'                                    as chain,
        e.artemis_protocol_id                         as artemis_protocol_id,
        count(distinct l.from_address)::float         as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }} l
    join stablecoin_entities e
        on lower(l.contract_address) = e.contract_address
    where l.date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
),

nextgen_scrubbed as (
    select
        block_date,
        chain,
        artemis_protocol_id,
        unique_senders_scrubbed::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
),

nextgen_raw as (
    select
        block_date,
        chain,
        artemis_protocol_id,
        unique_senders_raw::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
),

keys as (
    select block_date, chain, artemis_protocol_id from legacy
    union
    select block_date, chain, artemis_protocol_id from nextgen_scrubbed
    union
    select block_date, chain, artemis_protocol_id from nextgen_raw
),

paired as (
    select
        k.block_date,
        k.chain,
        k.artemis_protocol_id,
        l.value  as legacy_value,
        ns.value as nextgen_scrubbed_value,
        nr.value as nextgen_raw_value
    from keys k
    left join legacy l
        on  k.block_date          = l.block_date
        and k.chain               = l.chain
        and k.artemis_protocol_id = l.artemis_protocol_id
    left join nextgen_scrubbed ns
        on  k.block_date          = ns.block_date
        and k.chain               = ns.chain
        and k.artemis_protocol_id = ns.artemis_protocol_id
    left join nextgen_raw nr
        on  k.block_date          = nr.block_date
        and k.chain               = nr.chain
        and k.artemis_protocol_id = nr.artemis_protocol_id
)

select
    block_date,
    chain,
    artemis_protocol_id,
    'stablecoin_dau_chain_protocol'::varchar  as metric,
    'legacy'::varchar                         as source,
    legacy_value                              as value,
    {{ warn_relative }}::float                as tolerance_relative,
    {{ absolute_floor }}::float               as tolerance_absolute,
    0::float                                  as abs_diff_vs_lg,
    0::float                                  as rel_diff_vs_lg,
    '{{ direction }}'::varchar                as direction,
    case when legacy_value is null then 'unavailable' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar            as parity_status
from paired

union all

select
    block_date,
    chain,
    artemis_protocol_id,
    'stablecoin_dau_chain_protocol'::varchar          as metric,
    'nextgen_scrubbed'::varchar                       as source,
    nextgen_scrubbed_value                            as value,
    {{ warn_relative }}::float                        as tolerance_relative,
    {{ absolute_floor }}::float                       as tolerance_absolute,
    abs(nextgen_scrubbed_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_scrubbed_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_scrubbed_value)), 0)
    )::float                                          as rel_diff_vs_lg,
    '{{ direction }}'::varchar                        as direction,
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
    end::varchar                                      as status,
    '{{ parity_status }}'::varchar                    as parity_status
from paired

union all

select
    block_date,
    chain,
    artemis_protocol_id,
    'stablecoin_dau_chain_protocol'::varchar    as metric,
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
