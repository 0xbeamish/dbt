{# Scoping: tags mirror agg_daily_evm_token_transfer_metrics so the metrics-mart job
   selects this test via tag:metrics. Severity stays warn while the cube + orphan
   cleanup post-hook are co-evolving — same posture as the additive sibling
   test_asset_class_reclassification_bridge_coverage.
#}
{{ config(
    severity='warn',
    tags=['metrics', 'stablecoin', 'phase1'],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM'
) }}

-- §1.4 orphan cleanup coverage (subtractive sibling)
--
-- Asserts that every contract that ACTUALLY TRANSITIONED out of asset_class='stablecoin'
-- in the prior 30 days has zero rows in agg_daily_evm_token_transfer_metrics — the orphan
-- cleanup post-hook should have deleted any historical cube rows for those contracts.
--
-- A "subtractive transition" here is the SCD2 boundary where asset_class crosses from
-- 'stablecoin' (in the prior version) to anything else (in the current is_current=TRUE
-- version). Cosmetic SCD2 refreshes — where prev.asset_class='stablecoin' AND
-- curr.asset_class='stablecoin' — are NOT subtractive transitions and are correctly
-- excluded by the inner join filter.
--
-- Scope bound:
--   block_date >= cube_min_date and block_date < current_date
--
--   - cube_min_date (=MIN(block_date) in cube) keeps the assertion within the cube's
--     materialized window. A fresh `--full-refresh --vars lookback_days=1` dev build has
--     cube_min_date = yesterday; the test doesn't flag pre-yesterday gaps in that case.
--     In steady-state prod the cube spans years; the 30-day SCD2 window is a subset, so
--     the bound is effectively the orphan-transition date.
--
-- Failure mode: returns offending (chain, contract, date) rows — each one a cube row
-- present for a contract whose dim asset_class is no longer 'stablecoin'. Signals the
-- orphan cleanup didn't run — either enable_stablecoin_detection was off, the post-hook
-- didn't fire, or the watermark prevented the cleanup from reaching the date.

with cube_window as (
    select min(block_date) as earliest_cube_date
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
),

recently_orphaned as (
    -- Detects ACTUAL subtractive transitions away from 'stablecoin'. Inner join to the
    -- current SCD2 version so a row qualifies only when the contract has a current
    -- non-stablecoin classification. The prev row carries the effective_end_ts boundary
    -- equal to curr.effective_start_ts — the SCD2 transition timestamp.
    --   prev.asset_class = 'stablecoin' AND curr.asset_class != 'stablecoin'
    --   prev.is_current = FALSE (excludes still-current sentinel)
    --   prev.effective_end_ts > dateadd(-30, current_date) (within prior-30-day window)
    --   prev.effective_end_ts < '9999-12-31' (excludes never-closed sentinel rows)
    select distinct
        prev.artemis_chain_id,
        prev.contract_address,
        prev.effective_end_ts::date as orphaned_from_date
    from {{ ref('gold_protocol_contracts') }} prev
    inner join {{ ref('gold_protocol_contracts') }} curr
        on prev.artemis_chain_id = curr.artemis_chain_id
        and prev.contract_address = curr.contract_address
        and curr.is_current = true
    where prev.asset_class = 'stablecoin'
      and curr.asset_class != 'stablecoin'
      and prev.is_current = false
      and prev.effective_end_ts > dateadd(day, -30, current_date)
      and prev.effective_end_ts < '9999-12-31'::timestamp_ntz
)

select
    c.artemis_chain_id,
    c.contract_address,
    c.block_date
from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }} c
inner join recently_orphaned ro
    on c.artemis_chain_id = ro.artemis_chain_id
    and c.contract_address = ro.contract_address
cross join cube_window cw
where c.block_date >= cw.earliest_cube_date
  and c.block_date < current_date
