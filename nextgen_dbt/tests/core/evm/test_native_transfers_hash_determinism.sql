-- Test: Native transfers hash stability (regression test)
--
-- This test validates that hashes in fact_evm_native_transfers are stable
-- (no duplicate rows with different hashes for the same unique key).
--
-- Why this matters:
-- - Native transfers include pricing fields (price, fallback_price) in the hash
-- - These are float types that could cause non-deterministic hashing
-- - The normalize_numeric_for_hash macro should ensure consistency
--
-- Note: Full hash recomputation would require expensive joins to traces/transactions.
-- This test focuses on detecting instability in the stored data.
--
-- The test FAILS if any unique key has multiple distinct hashes.
--
-- Reference: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md - Section 1.3

{% set lookback_days = 3 %}

with stored_data as (
    -- Get stored hashes from the native transfers table
    select
        transaction_hash,
        trace_index,
        artemis_chain_id,
        block_date,
        source_row_hash
    from {{ ref('fact_evm_native_transfers') }}
    where block_date >= dateadd(day, -{{ lookback_days }}, current_date())
      and block_date < current_date()  -- Exclude today (incomplete data)
),

hash_stability_check as (
    -- Check that stored hashes are consistent (no duplicates with different hashes)
    -- If the same (transaction_hash, trace_index, artemis_chain_id) has multiple
    -- different source_row_hash values, it indicates hash instability
    select
        transaction_hash,
        trace_index,
        artemis_chain_id,
        count(distinct source_row_hash) as distinct_hashes,
        count(*) as row_count
    from stored_data
    group by transaction_hash, trace_index, artemis_chain_id
    having count(distinct source_row_hash) > 1
)

-- Return failures (test passes if no rows returned)
select
    transaction_hash,
    trace_index,
    artemis_chain_id,
    distinct_hashes,
    row_count,
    'HASH_INSTABILITY: Multiple distinct hashes found for same unique key' as failure_reason
from hash_stability_check
limit 100
