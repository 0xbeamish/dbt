{{ config(
    alias="vw_comparison_stablecoin_transfer_count",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "comparison"]
) }}

{#
    Migration-validation comparison view — stablecoin transfer count (all branch)
    per (block_date, chain, contract_address). Long-form: one row per source.

    Source dispatch (dbt#4469 three-way contract):
      - legacy:  fact_ethereum_stablecoin_metrics_all
                 (sum stablecoin_daily_txns across address-rows per contract-day)
      - parity:  parity_agg_daily_evm_token_transfer_metrics
                 (legacy methodology applied to the nextgen substrate)
      - nextgen: agg_daily_evm_token_transfer_metrics
                 (raw new-flow cube; intentional methodology differences live here)

    The parity-index metric is named stablecoin_daily_txns; the hub-facing metric
    name is stablecoin_transfer_count so the UI vocabulary matches the cube column.

    Lookback note: comparison cubes keep the existing 90-day history contract.
    The new migration-validation drilldown views intentionally use 30 days for
    compute-bounded row-level triage.
#}

{%- set warn_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count', 'warn_relative') %}
{%- set fail_relative   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count', 'fail_relative') %}
{%- set absolute_floor  = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count', 'absolute_floor') %}
{%- set direction       = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count', 'direction') %}
{%- set parity_status   = read_validation_threshold('comparison', 'metrics.stablecoin_transfer_count', 'parity_status') %}

with stablecoin_universe as (
    {{ get_stablecoin_contracts('ethereum') }}
),

legacy as (
    select
        date::date                          as block_date,
        'ethereum'                          as chain,
        lower(contract_address)             as contract_address,
        sum(stablecoin_daily_txns)::float   as value
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -90, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

parity as (
    select
        block_date,
        chain,
        lower(contract_address)     as contract_address,
        sum(transfer_count)::float  as value
    from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
      and block_date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
),

nextgen as (
    select
        block_date,
        chain,
        lower(contract_address)     as contract_address,
        sum(transfer_count)::float  as value
    from {{ ref('agg_daily_evm_token_transfer_metrics') }}
    where chain = 'ethereum'
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
      and block_date >= dateadd('day', -90, current_date)
    group by 1, 2, 3
),

keys as (
    select block_date, chain, contract_address from legacy
    union
    select block_date, chain, contract_address from parity
    union
    select block_date, chain, contract_address from nextgen
),

paired as (
    select
        k.block_date,
        k.chain,
        k.contract_address,
        l.value as legacy_value,
        p.value as parity_value,
        n.value as nextgen_value
    from keys k
    left join legacy l
        on  k.block_date       = l.block_date
        and k.chain            = l.chain
        and k.contract_address = l.contract_address
    left join parity p
        on  k.block_date       = p.block_date
        and k.chain            = p.chain
        and k.contract_address = p.contract_address
    left join nextgen n
        on  k.block_date       = n.block_date
        and k.chain            = n.chain
        and k.contract_address = n.contract_address
)

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_count'::varchar as metric,
    'legacy'::varchar                    as source,
    legacy_value                         as value,
    {{ warn_relative }}::float           as tolerance_relative,
    {{ absolute_floor }}::float          as tolerance_absolute,
    0::float                             as abs_diff_vs_lg,
    0::float                             as rel_diff_vs_lg,
    '{{ direction }}'::varchar           as direction,
    case when legacy_value is null then 'info' else 'pass' end::varchar as status,
    '{{ parity_status }}'::varchar       as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_count'::varchar as metric,
    'parity'::varchar                    as source,
    parity_value                         as value,
    {{ warn_relative }}::float           as tolerance_relative,
    {{ absolute_floor }}::float          as tolerance_absolute,
    abs(parity_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(parity_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(parity_value)), 0)
    )::float                             as rel_diff_vs_lg,
    '{{ direction }}'::varchar           as direction,
    case
        when legacy_value is null or parity_value is null then 'info'
        when abs(parity_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(parity_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(parity_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(parity_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(parity_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                         as status,
    '{{ parity_status }}'::varchar       as parity_status
from paired

union all

select
    block_date,
    chain,
    contract_address,
    'stablecoin_transfer_count'::varchar as metric,
    'nextgen'::varchar                   as source,
    nextgen_value                        as value,
    {{ warn_relative }}::float           as tolerance_relative,
    {{ absolute_floor }}::float          as tolerance_absolute,
    abs(nextgen_value - legacy_value)::float as abs_diff_vs_lg,
    (abs(nextgen_value - legacy_value)
        / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
    )::float                             as rel_diff_vs_lg,
    '{{ direction }}'::varchar           as direction,
    case
        when legacy_value is null or nextgen_value is null then 'info'
        when abs(nextgen_value - legacy_value) < {{ absolute_floor }} then 'pass'
        when abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
             >= {{ fail_relative }} then 'fail'
        when abs(nextgen_value - legacy_value)
             / nullif(greatest(abs(legacy_value), abs(nextgen_value)), 0)
             >= {{ warn_relative }} then 'warn'
        else 'pass'
    end::varchar                         as status,
    '{{ parity_status }}'::varchar       as parity_status
from paired
