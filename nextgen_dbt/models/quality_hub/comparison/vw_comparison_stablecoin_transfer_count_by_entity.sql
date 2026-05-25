{{ config(
    alias="vw_comparison_stablecoin_transfer_count_by_entity",
    materialized="view"
) }}

{#
    Phase 3 (flavor-pair) comparison view — stablecoin transfer count per
    (block_date, chain, artemis_protocol_id). Long-form: one row per source.

    Sources at by_entity grain (post 2026-05-20 flavor-pair Phase 3):
      - legacy:           fact_ethereum_stablecoin_metrics_all + JOIN to
                          gold_protocol_contracts.artemis_protocol_id, then
                          SUM(stablecoin_daily_txns) GROUP BY entity-day. (Legacy column
                          is stablecoin_daily_txns; stablecoin_transfer_count is the
                          hub-facing metric name — see models/legacy_sources.yml:239-241
                          recurrence-prevention comment from PR #4447.)
      - nextgen_scrubbed: agg_daily_evm_transfer_metrics_chain_protocol_transfer_type.transfer_count_scrubbed
                          SUM-across-transfer_type. Cube column already bakes legacy
                          `_all` filter set (amount_usd_legacy > 0).
      - nextgen_raw:      same cube, transfer_count_raw SUM-across-transfer_type.

    Phase 3 of the 4-PR flavor-pair initiative. Standalone for now per Chris ratify
    2026-05-20 (Option C): NOT pivoted into agg_comparison_chain_contract_date SSOT —
    see the PR cross-link for the SSOT-integration follow-up issue.

    Cross-ref: sibling view vw_comparison_stablecoin_transfer_count_chain_token (Phase 1
    chain×token grain); sibling vw_comparison_stablecoin_transfer_count (legacy all-grain).
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count_by_entity', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count_by_entity', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count_by_entity', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count_by_entity', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count_by_entity', 'parity_status') %}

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
    select
        l.date::date                          as block_date,
        'ethereum'                            as chain,
        e.artemis_protocol_id                 as artemis_protocol_id,
        -- Legacy column is `stablecoin_daily_txns` — NOT `stablecoin_transfer_count`
        -- (the latter is the hub-facing metric name; mismatch caught in PR #4447
        -- recurrence-prevention comment at models/legacy_sources.yml:239-241).
        sum(l.stablecoin_daily_txns)::float as value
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
        sum(transfer_count_scrubbed)::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol_transfer_type') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
),

nextgen_raw as (
    select
        block_date,
        chain,
        artemis_protocol_id,
        sum(transfer_count_raw)::float as value
    from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol_transfer_type') }}
    where chain = 'ethereum'
      and block_date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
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
    'stablecoin_transfer_count_by_entity'::varchar     as metric,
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
    artemis_protocol_id,
    'stablecoin_transfer_count_by_entity'::varchar     as metric,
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
    artemis_protocol_id,
    'stablecoin_transfer_count_by_entity'::varchar     as metric,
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
