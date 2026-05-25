{{ config(
    alias="vw_migration_validation_legacy_vs_raw_agreement",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Legacy ↔ raw agreement per (block_date, universe, chain) — surfaces drift
    between the legacy waterfall and the nextgen raw flow.

    Sourced from `agg_comparison_chain_contract_date` (Phase 1.5 comparison cube
    family, PR #4382) — implements LEVERAGE 1 from Bolton's Lens V1 review (PR #38).
    Reads the per-contract `rel_diff_legacy_vs_raw` + `status_legacy_vs_raw` from the comparison
    cube on the headline parity metric (`stablecoin_transfer_volume_all`); aggregates
    to (date, universe, chain) grain with pass/warn/fail counts + the headline
    agreement_rate.

    Why this metric: `stablecoin_transfer_volume_all` is the canonical "is the
    nextgen data right?" signal — it carries the highest semantic weight on the
    parity surface and is the primary driver of legacy→nextgen migration
    confidence. Other metrics (p2p, supply, dau, holders) get drill-down via
    direct queries on `agg_comparison_chain_contract_date`; the headline
    legacy_vs_raw_agreement signal stays single-metric for clear semantics.

    Status semantic uses `status_legacy_vs_raw` from the comparison cube (already applies
    the threshold YAML's `comparison.metrics.<metric>.warn_relative` / `fail_relative`
    bands per master plan §F-RECON warn × 5 = fail). 'pass' rows have
    rel_diff_legacy_vs_raw within the warn band; 'warn' / 'fail' rows breach. 'info' rows
    have NULL rel_diff (legacy or nextgen value missing).

    Cross-ref:
    - Lens V1 §LEVERAGE 1 (PR #38 review).
    - Master plan §11 A5 — this view's deferral now closed.
    - PR-B comparison cube family: `agg_comparison_chain_contract_date`.
#}

with comparable as (
    select
        block_date,
        chain,
        contract_address,
        rel_diff_legacy_vs_raw,
        status_legacy_vs_raw
    from {{ ref('agg_comparison_chain_contract_date') }}
    where metric = 'stablecoin_transfer_volume_all'
      and run_date = (
          select max(run_date) from {{ ref('agg_comparison_chain_contract_date') }}
      )
      and block_date >= dateadd('day', -30, current_date)
)

select
    block_date,
    'stablecoin'::varchar                                                       as universe,
    chain,
    count(*)                                                                    as comparable_row_count,
    sum(case when status_legacy_vs_raw = 'pass' then 1 else 0 end)                      as pass_count,
    sum(case when status_legacy_vs_raw = 'warn' then 1 else 0 end)                      as warn_count,
    sum(case when status_legacy_vs_raw = 'fail' then 1 else 0 end)                      as fail_count,
    sum(case when status_legacy_vs_raw = 'info' then 1 else 0 end)                      as info_count,
    -- Headline agreement_rate: fraction of contracts whose legacy_vs_raw comparison is
    -- within the warn band on the comparison cube. Excludes info rows (NULL
    -- rel_diff_legacy_vs_raw) from both numerator and denominator so missing-data
    -- contracts don't depress the headline. status='pass' = within warn band.
    sum(case when status_legacy_vs_raw = 'pass' then 1 else 0 end)::float
        / nullif(sum(case when status_legacy_vs_raw in ('pass', 'warn', 'fail') then 1 else 0 end), 0)
        as agreement_rate,
    -- Drill-down: agreement at tighter tolerance bands than the comparison
    -- cube's warn threshold. Operators eyeballing tile drift can see how
    -- many contracts are within 1% / 5% / 10% to triangulate.
    sum(case when rel_diff_legacy_vs_raw < 0.01  then 1 else 0 end)::float
        / nullif(sum(case when rel_diff_legacy_vs_raw is not null then 1 else 0 end), 0)
        as agree_within_1pct_rate,
    sum(case when rel_diff_legacy_vs_raw < 0.05  then 1 else 0 end)::float
        / nullif(sum(case when rel_diff_legacy_vs_raw is not null then 1 else 0 end), 0)
        as agree_within_5pct_rate,
    sum(case when rel_diff_legacy_vs_raw < 0.10  then 1 else 0 end)::float
        / nullif(sum(case when rel_diff_legacy_vs_raw is not null then 1 else 0 end), 0)
        as agree_within_10pct_rate
from comparable
group by 1, 2, 3
