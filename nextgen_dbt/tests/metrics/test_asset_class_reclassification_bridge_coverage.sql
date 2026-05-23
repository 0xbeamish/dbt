{# Scoping: tags mirror agg_daily_evm_token_transfer_metrics so the metrics-mart job
   selects this test via tag:metrics. The test refs vw_evm_token_transfers_labeled
   (rebuilt every core/evm run) AND agg_daily_evm_token_transfer_metrics (only rebuilt
   by the metrics-mart job), so by default eager indirect-selection pulls it into
   core/evm runs against a stale cube — currently the test fires as a warn there
   pending a Dagster selector change to exclude tag:metrics from the core/evm dbt
   step (tracked as a separate follow-up). Severity stays warn while the cube +
   bridge are co-evolving.
#}
{{ config(
    severity='warn',
    tags=['metrics', 'stablecoin', 'phase1'],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM'
) }}

-- §1.4 detection bridge coverage
--
-- Asserts that every contract that ACTUALLY TRANSITIONED to asset_class='stablecoin'
-- in the prior 30 days has agg_daily_evm_token_transfer_metrics coverage at every
-- (block_date, artemis_chain_id, contract_address) where vw_evm_token_transfers_labeled
-- shows stablecoin transfers since the transition — scoped to dates the cube is
-- expected to cover.
--
-- A "transition" here is the SCD2 boundary where asset_class crosses from
-- non-stablecoin (or no prior version) to 'stablecoin'. Cosmetic SCD2 refreshes
-- (a new is_current=TRUE row whose asset_class equals the immediately-prior row's
-- asset_class) are NOT transitions — the bridge has no work to do for those, and
-- flagging them here false-positives on every dim re-stamp.
--
-- Scope bound (per Porter C1 refinement):
--   block_date >= greatest(rc.classified_from_date, cube_min_date) and block_date < current_date
--
--   - rc.classified_from_date (=effective_start_ts) guarantees we only check dates the
--     contract was actually in-scope as a stablecoin.
--   - cube_min_date (=MIN(block_date) in cube) guarantees we only check dates the cube
--     was built to cover. A fresh `--full-refresh --vars lookback_days=1` dev build has
--     cube_min_date = yesterday; the test doesn't flag pre-yesterday gaps in that case.
--     In steady-state prod the cube spans years; the 30-day window is a subset, so the
--     bound is effectively the classified_from_date.
--
-- Failure mode: returns offending (chain, contract, date) rows — each one a transfer
-- present in the labeled view but missing from the cube within the expected window.
-- Signals the bridge failed to pick up the contract — either enable_stablecoin_detection
-- was off, watermark didn't advance, or the bridge temp table didn't materialize.

with cube_window as (
    select min(block_date) as earliest_cube_date
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
),

recently_classified as (
    -- Detects ACTUAL asset_class transitions to 'stablecoin', not cosmetic SCD2
    -- refreshes. The LEFT JOIN finds the immediately-prior SCD2 version via
    -- prev.effective_end_ts = cur.effective_start_ts (SCD2 boundary semantic).
    -- A row qualifies when:
    --   (a) prev is NULL                    -- first-time classification (no prior version)
    --   (b) prev.asset_class <> 'stablecoin' -- real transition into stablecoin
    -- Cosmetic refresh (prev.asset_class = 'stablecoin') is correctly excluded —
    -- the bridge has no backfill work to do for a no-op asset_class change.
    select distinct
        cur.artemis_chain_id,
        cur.contract_address,
        cur.effective_start_ts::date as classified_from_date
    from {{ ref('gold_protocol_contracts') }} cur
    left join {{ ref('gold_protocol_contracts') }} prev
        on prev.artemis_chain_id = cur.artemis_chain_id
        and prev.contract_address = cur.contract_address
        and prev.effective_end_ts = cur.effective_start_ts
    where cur.asset_class = 'stablecoin'
      and cur.is_current = true
      and cur.effective_start_ts > dateadd(day, -30, current_date)
      and (prev.asset_class is null or prev.asset_class <> 'stablecoin')
),

labeled_transfers as (
    select distinct
        lv.artemis_chain_id,
        lv.contract_address,
        lv.block_date
    from {{ ref('vw_evm_token_transfers_labeled') }} lv
    inner join recently_classified rc
        on lv.artemis_chain_id = rc.artemis_chain_id
        and lv.contract_address = rc.contract_address
    cross join cube_window cw
    where lv.block_date >= greatest(rc.classified_from_date, cw.earliest_cube_date)
      and lv.block_date < current_date
      and lv.token_asset_class = 'stablecoin'
),

cube_coverage as (
    select distinct
        artemis_chain_id,
        contract_address,
        block_date
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
    where block_date > dateadd(day, -31, current_date)
)

select
    lt.artemis_chain_id,
    lt.contract_address,
    lt.block_date
from labeled_transfers lt
left join cube_coverage cc
    on lt.artemis_chain_id = cc.artemis_chain_id
    and lt.contract_address = cc.contract_address
    and lt.block_date = cc.block_date
where cc.contract_address is null
