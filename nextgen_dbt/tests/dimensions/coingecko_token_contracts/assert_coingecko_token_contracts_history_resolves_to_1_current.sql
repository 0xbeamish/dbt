{{ config(
    severity='error',
    snowflake_warehouse='NEXT_GEN_XL'
) }}

-- Detective test (Bolton SCD2 seed audit Section 4; scope broadened per
-- Chris ratify msg 2646): for any
-- (coingecko_token_id, chain, contract_address) in
-- gold_coingecko_token_contracts, exactly 1 row must have
-- is_current = TRUE — regardless of history depth (N=1 or N>1).
--
-- The canonical SCD2 invariant: every NK that exists in the dim has
-- exactly one current row. The earlier framing (`HAVING count(*) > 1`)
-- came from Bolton's audit naming convention and was designed to
-- isolate Fix A regressions specifically — but the actual invariant
-- is broader. Catches BOTH bug shapes:
--
--   1. N>1 silent-drop / duplicate-current — Fix A regression in
--      silver windowing. Two history rows tied on (change_ts) produce
--      either 0 current (mantle bug shape) or 2 current rows.
--   2. N=1 silent-absence-of-current — a partition has exactly one
--      historical row but is_current = FALSE (the row was closed
--      without a successor opening). The narrower framing would have
--      missed this entirely.
--
-- Note: this dim's silver is partially protected by bronze MERGE on
-- natural-key (last-write-wins). The detective test catches edge cases
-- where bronze admits multiple observed_at versions of the same NK row
-- (e.g., during a backfill or upstream re-emission), or any
-- silver-layer change that breaks the invariant.
--
-- Test fails (returns rows) when current_count != 1 for any NK.
-- Test passes (0 rows) in steady state.

with histories as (
    select
        coingecko_token_id,
        chain,
        contract_address,
        count(*) as history_count,
        sum(case when is_current then 1 else 0 end) as current_count
    from {{ ref('gold_coingecko_token_contracts') }}
    group by coingecko_token_id, chain, contract_address
)

select
    coingecko_token_id,
    chain,
    contract_address,
    history_count,
    current_count,
    'Expected exactly 1 current row given history_count=' || history_count::varchar
        || ', got current_count=' || current_count::varchar as failure_reason
from histories
where current_count != 1
