{{ config(
    severity='warn',
    snowflake_warehouse='COMMON'
) }}

-- Detective test — chains SCD2 NK alignment with seed source-of-truth.
--
-- For every (chain, vm_type) natural-key tuple with is_current=TRUE in
-- gold_chains_metadata, there MUST exist a matching row in the current seed
-- (raw_chains_metadata). Surfaces SCD2 orphan rows: gold partitions with
-- is_current=TRUE that no longer have a corresponding seed entry — left over
-- from a natural-key column-value rename or a row deletion.
--
-- WHY THIS TEST EXISTS (the load-bearing mechanism)
--
-- Today's silver_chains_metadata model partitions LAG + LEAD windowing by
-- (chain, vm_type). Renaming a NK column value (PR #4596 aptos move→movevm,
-- PR #4618 near near→nearvm, PR #4626 ton ton→tvm) creates a NEW SCD2
-- partition and CANNOT close the prior partition's is_current=TRUE row:
--
--   - bronze_chains_metadata is `incremental, merge` keyed on
--     (chain, vm_type, observed_at). Old NK rows persist in bronze forever.
--   - silver_chains_metadata reads bronze with `observed_at > max(silver.ingested_at)`.
--     A deleted/renamed-away NK never produces a new bronze row → silver
--     never sees a non-arrival signal.
--   - silver line 365: `is_current = (next_change_ts IS NULL)` re-derives
--     on every rebuild via LEAD windowing. Operator-set IS_CURRENT=FALSE
--     values are silently OVERWRITTEN back to TRUE on the next Dagster run.
--
-- Net: an NK column-value rename in chains_seed.csv creates an orphan
-- is_current=TRUE row in both silver and gold for the OLD natural key.
-- See Samir's mechanism trace for the full code-path + Snowflake query_id
-- evidence: `~/farm-artemis-data/lumbergh/planning/2026-05-15-chains-scd2-rebuild-mechanism-samir.md`.
--
-- WHAT THIS TEST CATCHES (and what it doesn't)
--
-- Catches (Axis 2 — the absence axis):
--   - Orphan in gold (is_current=TRUE for (chain, vm_type)) but absent from
--     current seed. The post-#4596 / #4618 / #4626 pattern.
--
-- Does NOT catch (covered by sibling tests):
--   - >1 is_current=TRUE rows for the same (chain, vm_type) — covered by
--     `unique_current_chains` in `chains/gold/tests.yml`.
--   - Bronze caller refs to (chain, vm_type) tuples not in the dim — covered
--     by `tests/dimensions/chains/test_chain_assignment_returns_single_row.sql`
--     (EVM scope only; F6.2 in Peter's system-trace doc).
--
-- SEVERITY: WARN today (Phase 1, Chris ratify tg 3887).
--
-- Initial severity is warn because today's main has 3 orphan rows (aptos move,
-- near near, ton ton) prior to Samir's Phase 1 prod DELETE landing. The test
-- runs cleanly as a warn against any branch state while Phase 1 + Phase 2
-- sequence.
--
-- FLIP TO 'error' when:
--   - Phase 1 ops DELETE lands: orphans cleared from prod silver+gold.
--   - Phase 2 PR lands: chains_seed adopts retire-flag columns (is_active +
--     deprecated_date), silver gates is_current on the predicate so future
--     orphans close automatically.
--
-- POST-PHASE-2 BEHAVIOR
--
-- This test naturally continues to catch any drift. Once chains_seed has
-- is_active / deprecated_date columns, the operator workflow on rename is:
-- flip old row's is_active=FALSE + deprecated_date=today, add new row. Silver
-- closes the orphan automatically via the updated is_current predicate. This
-- test stays the load-bearing guard for catching divergence between seed
-- source-of-truth and dim current state.
--
-- WAREHOUSE: COMMON (sub-second runtime — ~58 seed rows × ~60 dim rows).
--
-- Pattern reference: mirrors `tests/dimensions/protocol_contracts/assert_protocol_contracts_history_resolves_to_1_current.sql`
-- shape (Bolton SCD2 seed audit Section 4; the canonical detective-test
-- convention adopted by 4 other dims).

with current_gold_nks as (
    select
        lower(chain) as chain,
        lower(vm_type) as vm_type
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
),

-- raw_chains_metadata is a thin view over chains_seed (no normalization);
-- lower() defensively to match gold's bronze-normalized chain + vm_type.
current_seed_nks as (
    select
        lower(chain) as chain,
        lower(vm_type) as vm_type
    from {{ ref('raw_chains_metadata') }}
)

-- Orphan = (chain, vm_type) is_current=TRUE in gold but absent from current seed.
select
    g.chain,
    g.vm_type,
    'orphan_in_gold_not_in_seed' as failure_reason
from current_gold_nks g
left join current_seed_nks s
    on s.chain = g.chain
    and s.vm_type = g.vm_type
where s.chain is null
