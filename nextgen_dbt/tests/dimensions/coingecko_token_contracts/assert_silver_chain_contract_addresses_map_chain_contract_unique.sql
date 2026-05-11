{{ config(
    severity='error',
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- Detective test for the legacy B-path silver helper
-- `silver_chain_contract_addresses_map`. Asserts that every
-- (chain, contract_address) appears exactly once in the silver
-- mapping table — the (chain, contract_address) JOIN-key uniqueness
-- invariant downstream consumers (`coingecko_contract_metadata`
-- legacy view + the legacy B-path
-- `silver_coingecko_token_unified_by_chain` → `daily_token_prices_by_chain`)
-- expect.
--
-- Pre-fix (PR #4411 → main as of acc0d501): this silver was vulnerable
-- to tied-priority QUALIFY + 3-col `unique_key` + NOT-IN incremental
-- filter → silent accumulation of multiple cg_id rows per
-- (chain, contract_address) across runs. The Bolton silver
-- first-principles audit Section 6 re-classified this silver as
-- VULNERABLE (revised from yesterday's "non-SCD2 helper, not vulnerable").
--
-- Post-fix (this PR — `unique_key=[chain, contract_address]` +
-- `incremental_strategy='delete+insert'` + NOT-IN filter removed +
-- tertiary `recomputed_attribute_hash` tiebreak in QUALIFY): per-run
-- collapse guarantees one row per (chain, contract_address). This
-- detective test asserts that invariant at severity=error — fails
-- loud if a future regression reintroduces the accumulation bug.
--
-- Parallel shape to PR #4411's broadened Fix D detective tests
-- (`assert_<dim>_history_resolves_to_1_current.sql`). Differences:
--   - This silver is non-SCD2 (no `is_current` flag); test asserts
--     `count(*) = 1` per NK rather than
--     `count(case when is_current then 1 else 0 end) = 1`.
--   - NK is `(chain, contract_address)` rather than the SCD2 silver's
--     `(coingecko_token_id, chain, contract_address)`.
--
-- Test fails (returns rows) when count(*) != 1 for any
-- (chain, contract_address) pair.
-- Test passes (0 rows) in steady state.

with row_counts as (
    select
        chain,
        contract_address,
        count(*) as row_count
    from {{ ref('silver_chain_contract_addresses_map') }}
    group by chain, contract_address
)

select
    chain,
    contract_address,
    row_count,
    'Expected exactly 1 row per (chain, contract_address), got ' || row_count::varchar as failure_reason
from row_counts
where row_count != 1
