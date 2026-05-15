{{ config(
    alias="vw_migration_validation_parity_cube_diff",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Parity-cube vs production-cube delta per (date, branch, chain, contract_address, metric).
    Surfaces continuous drift between the parity cube (legacy-methodology raw flow) and the
    production cube (nextgen "raw flow"). Branch ∈ {all, p2p, artemis} for stablecoin universe.

    Phase 1 ships the `all` branch only (mint+burn excluded). p2p / artemis branches are
    follow-ups once Peter confirms tolerance bands per master plan §11 A2 (mirroring
    metrics_parity_index.yml at 0.001/0.005).

    Grain: (block_date, branch, chain, contract_address, metric, magnitude_bucket).
    metric ∈ {transfer_volume_usd, transfer_count}.

    Cross-ref: Lens B §1.2 row 5; master plan §11 A2.
#}

with parity as (
    select
        block_date,
        chain,
        contract_address,
        sum(case when labeled_transfer_type not in ('mint', 'burn') then transfer_volume_usd end) as parity_volume_usd,
        sum(case when labeled_transfer_type not in ('mint', 'burn') then transfer_count       end) as parity_transfer_count
    from {{ ref('parity_agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and token_asset_class = 'stablecoin'
    group by 1, 2, 3
),

production as (
    select
        block_date,
        chain,
        contract_address,
        sum(case when labeled_transfer_type not in ('mint', 'burn') then transfer_volume_usd end) as prod_volume_usd,
        sum(case when labeled_transfer_type not in ('mint', 'burn') then transfer_count       end) as prod_transfer_count
    from {{ ref('agg_daily_evm_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
      and token_asset_class = 'stablecoin'
    group by 1, 2, 3
),

joined as (
    select
        coalesce(p.block_date, x.block_date)             as block_date,
        coalesce(p.chain, x.chain)                       as chain,
        coalesce(p.contract_address, x.contract_address) as contract_address,
        p.parity_volume_usd,
        p.parity_transfer_count,
        x.prod_volume_usd,
        x.prod_transfer_count
    from parity p
    full outer join production x
        on  p.block_date = x.block_date
        and p.chain = x.chain
        and p.contract_address = x.contract_address
)

select
    block_date,
    'all'              as branch,
    chain,
    contract_address,
    'transfer_volume_usd' as metric,
    case
        when greatest(abs(coalesce(parity_volume_usd, 0)), abs(coalesce(prod_volume_usd, 0))) >= 1e9 then 'gte_1B'
        when greatest(abs(coalesce(parity_volume_usd, 0)), abs(coalesce(prod_volume_usd, 0))) >= 1e6 then '1M_to_1B'
        else 'lt_1M'
    end                as magnitude_bucket,
    parity_volume_usd  as parity_value,
    prod_volume_usd    as prod_value,
    abs(parity_volume_usd - prod_volume_usd) as abs_diff,
    abs(parity_volume_usd - prod_volume_usd)
        / nullif(greatest(abs(parity_volume_usd), abs(prod_volume_usd)), 0) as rel_diff,
    case
        when parity_volume_usd is null and prod_volume_usd is null then 'missing_both'
        when prod_volume_usd is null then 'nextgen_new_methodology_missing'
        when parity_volume_usd is null then 'nextgen_parity_methodology_missing'
        else 'joint'
    end as join_state
from joined

union all

select
    block_date,
    'all'              as branch,
    chain,
    contract_address,
    'transfer_count'   as metric,
    case
        when greatest(coalesce(parity_transfer_count, 0), coalesce(prod_transfer_count, 0)) >= 1e6 then 'gte_1M'
        when greatest(coalesce(parity_transfer_count, 0), coalesce(prod_transfer_count, 0)) >= 1e3 then '1k_to_1M'
        else 'lt_1k'
    end                as magnitude_bucket,
    parity_transfer_count as parity_value,
    prod_transfer_count   as prod_value,
    abs(parity_transfer_count - prod_transfer_count)::float as abs_diff,
    abs(parity_transfer_count - prod_transfer_count)::float
        / nullif(greatest(parity_transfer_count, prod_transfer_count), 0) as rel_diff,
    case
        when parity_transfer_count is null and prod_transfer_count is null then 'missing_both'
        when prod_transfer_count is null then 'nextgen_new_methodology_missing'
        when parity_transfer_count is null then 'nextgen_parity_methodology_missing'
        else 'joint'
    end as join_state
from joined
