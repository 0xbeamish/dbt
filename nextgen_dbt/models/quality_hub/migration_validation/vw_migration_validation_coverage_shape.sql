{{ config(
    alias="vw_migration_validation_coverage_shape",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Coverage shape — row-presence counts per (date, universe, chain, source_path)
    over the trailing 30 days. Surfaces b_only / c_only / a_only deltas during cube
    swap windows.

    Phase 1 surfaces the C path (nextgen) row counts only; the A path (legacy
    waterfall) requires registering legacy `fact_<chain>_stablecoin_metrics_all`
    sources, which is out of scope for this PR (lens B §1.2 had it; master plan §3
    scopes only DefiLlama legacy registration via A4). When Bolton/Peter want full
    A vs C surfacing, they can extend this view + register the legacy facts in a
    follow-up PR.

    Universe filter: `'stablecoin'` from `gold_protocol_contracts` — Phase 1 only.
    Phase 2 expands to non-stablecoin + native_gas_token universes.

    Cross-ref: Lens B §1.2; master plan §11 A5 follow-up scope.
#}

with stablecoin_universe as (
    select distinct
        chain,
        lower(contract_address) as contract_address
    from {{ ref('gold_protocol_contracts') }}
    where asset_class = 'stablecoin'
      and is_current = true
),

c_path as (
    select
        block_date,
        chain,
        contract_address,
        sum(transfer_count)        as row_count
    from {{ ref('agg_daily_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and token_asset_class = 'stablecoin'
      and labeled_transfer_type not in ('mint', 'burn')
    group by 1, 2, 3
)

select
    c.block_date,
    'stablecoin'  as universe,
    c.chain,
    'c'           as source_path,
    count(*)      as contract_count,
    sum(c.row_count) as row_count
from c_path c
inner join stablecoin_universe u
    on c.chain = u.chain
   and c.contract_address = u.contract_address
group by 1, 2, 3, 4
