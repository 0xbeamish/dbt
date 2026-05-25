{{ config(
    alias="vw_migration_validation_coverage_shape",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Coverage shape — row-presence drift between the legacy A path
    (`fact_<chain>_stablecoin_metrics_all`) and the nextgen C path
    (`agg_daily_evm_transfer_metrics_chain_contract_transfer_type`) per (block_date, universe, chain) over
    the trailing 30 days.

    Surfaces b_only / c_only counts during cube swap windows. Names follow the
    threshold YAML keys (`migration_validation.coverage_gap.b_only` /
    `c_only`) per the existing convention; semantically:
      - b_only = contracts present in legacy A path but NOT in nextgen C path
      - c_only = contracts present in nextgen C path but NOT in legacy A path
    The `b` key is a historical artifact of an earlier B-path naming; threshold
    YAML semantics carry the legacy-only meaning regardless of the letter.
    Naming inconsistency tracked as a follow-up; not in this PR's scope.

    Phase 1 ETH-only: scopes both A and C reads to chain='ethereum' + the
    `stablecoin` universe via `gold_protocol_contracts` is_current=TRUE rows.
    Multi-chain rollout is post-Phase-1.

    Cross-ref:
    - Master plan §11 A5 follow-up — coverage_gap signal wired in this PR.
    - Threshold YAML: `validation_thresholds.yml.migration_validation.coverage_gap.{b_only, c_only}`.
    - Legacy A path source: `LEGACY_PROD.fact_ethereum_stablecoin_metrics_all` (registered in `legacy_sources.yml:227`).
#}

with stablecoin_universe as (
    select distinct
        chain,
        lower(contract_address) as contract_address
    from {{ ref('gold_protocol_contracts') }}
    where asset_class = 'stablecoin'
      and is_current = true
      and chain = 'ethereum'
),

a_path as (
    select
        date::date              as block_date,
        'ethereum'              as chain,
        lower(contract_address) as contract_address,
        sum(stablecoin_daily_txns) as row_count
    from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
    where date >= dateadd('day', -30, current_date)
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
),

c_path as (
    select
        block_date,
        chain,
        contract_address,
        sum(transfer_count_raw) as row_count
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
    where block_date >= dateadd('day', -30, current_date)
      and labeled_transfer_type not in ('mint', 'burn')
      and chain = 'ethereum'
    group by 1, 2, 3
),

joined as (
    -- FULL OUTER JOIN — each (date, chain, contract) appears once with whichever
    -- side(s) populated. NULL row_count indicates the contract is missing from
    -- that side on that day.
    select
        coalesce(a.block_date, c.block_date)              as block_date,
        coalesce(a.chain, c.chain)                        as chain,
        coalesce(a.contract_address, c.contract_address)  as contract_address,
        a.row_count                                       as a_row_count,
        c.row_count                                       as c_row_count
    from a_path a
    full outer join c_path c
        on  a.block_date       = c.block_date
        and a.chain            = c.chain
        and a.contract_address = c.contract_address
)

select
    block_date,
    'stablecoin'::varchar                                                   as universe,
    chain,
    count(*)                                                                as total_contract_count,
    sum(case when a_row_count is not null and c_row_count is not null then 1 else 0 end)
                                                                            as both_count,
    -- b_only = legacy-only (A-only). Naming follows threshold YAML keys (legacy
    -- artifact); semantically "contracts in legacy fact but missing from nextgen
    -- cube on this day."
    sum(case when a_row_count is not null and c_row_count is null then 1 else 0 end)
                                                                            as b_only_count,
    -- c_only = nextgen-only. Contracts in nextgen cube but missing from legacy
    -- fact (post-cube-swap onboarding signal).
    sum(case when a_row_count is null and c_row_count is not null then 1 else 0 end)
                                                                            as c_only_count
from joined
group by 1, 2, 3
