{{ config(
    severity='error',
    snowflake_warehouse='COMMON'
) }}

-- Detective test — every chain with observed stablecoin address-balance data
-- MUST carry a non-NULL supply_start_date on its current chains dim row.
--
-- WHY THIS TEST EXISTS
--
-- supply_start_date is the per-chain anchor that `build_supply_date_spine` uses
-- to bound the forward-fill date axis for the supply cubes
-- (agg_daily_evm_token_supply, agg_daily_evm_token_supply_chain,
-- parity_agg_daily_evm_token_supply). The date_spine filters
-- `WHERE supply_start_date IS NOT NULL` — if a chain has stablecoin balance
-- rows in `vw_evm_address_balances_enriched` but no supply_start_date in
-- chains_seed.csv, the cube emits ZERO rows for that chain instead of forward-
-- filling the supply curve.
--
-- This test catches operator omission on new-chain rollout: once stablecoin
-- balance data lands upstream for a chain, the chain's supply_start_date must
-- be populated in `chains_seed.csv` (and propagated through the medallion).
--
-- WHAT THIS TEST DOES
--
-- Returns one row per chain that has stablecoin balances observed in
-- `vw_evm_address_balances_enriched` but a NULL supply_start_date on its
-- is_current=TRUE row in `gold_chains_metadata`. Empty result = pass.
--
-- RESOLUTION (when the test fires)
--
-- 1. Confirm the chain has genuine stablecoin balance data by inspecting
--    `SELECT MIN(block_date) FROM GOLD.EVM.vw_address_balances_enriched
--     WHERE chain = '<chain>' AND token_asset_class = 'stablecoin'`.
-- 2. Edit `chains_seed.csv` — set the chain's `supply_start_date` to the
--    observed MIN(block_date) above. The seed CSV propagates through the
--    chains medallion on the next chains_metadata_job Dagster run.
-- 3. After the next dagster cycle, re-run the supply cubes with --full-refresh
--    per `nextgen_dbt/models/metrics/CLAUDE.md` runbook to materialize the
--    chain's supply curve.
--
-- WAREHOUSE: COMMON (sub-second — anti-JOIN against ~60-row dim + a chain-level
-- count from vw_evm_address_balances_enriched bounded to recent dates).

-- JOIN-KEY NOTE: chains_seed legitimately carries multi-VM rows for the same
-- chain slug (sei: evm + cosmos; tron: evm + tvm — see
-- `nextgen_dbt/models/dimensions/chains/CLAUDE.md` Guardrail 2). Joining on
-- `chain` alone fans out the dim and false-positives the partition whose VM
-- does not carry stablecoin balances (e.g. sei-cosmos has NULL supply_start_date
-- by design; only sei-evm carries the anchor). Join on `(chain, vm_type)` to
-- scope each side to the same VM partition.

with observed_stablecoin_chains as (
    -- A chain is "observed stablecoin-eligible" if it has any stablecoin
    -- balance row in the last 30 days. Bounded window keeps the test cheap
    -- + catches recent rollouts; longer-window catch-up is implicit because
    -- supply_start_date is set ONCE per chain.
    select distinct chain, vm_type
    from {{ ref('vw_evm_address_balances_enriched') }}
    where token_asset_class = 'stablecoin'
      and block_date >= dateadd('day', -30, current_date)
),

dim_supply_anchors as (
    select chain, vm_type, supply_start_date
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
)

select
    o.chain,
    o.vm_type,
    'observed_stablecoin_data_without_supply_start_date_anchor' as failure_reason
from observed_stablecoin_chains o
left join dim_supply_anchors d
    on d.chain = o.chain
   and d.vm_type = o.vm_type
where d.supply_start_date is null
