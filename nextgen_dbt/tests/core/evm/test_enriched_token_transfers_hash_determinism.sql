-- Test: Enriched token transfers hash determinism (regression test)
--
-- This test validates that the hash computation in fact_evm_enriched_token_transfers
-- is deterministic by recomputing hashes on existing data and comparing.
--
-- Why this matters:
-- - If the stored hash differs from recomputed hash, it indicates:
--   a) Hash computation logic changed (intentional - needs backfill)
--   b) Float precision causing non-deterministic output (BUG - normalize_numeric_for_hash should prevent)
--   c) Data drift in upstream tables (investigate)
--
-- The test FAILS if any stored hash doesn't match the recomputed hash.
--
-- Reference: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md - Section 1.3, Fix 3

{% set lookback_days = 3 %}

with stored_hashes as (
    -- Get stored hashes from the enriched token transfers table
    select
        transaction_hash,
        event_index,
        artemis_chain_id,
        block_date,
        source_row_hash as stored_hash
    from {{ ref('fact_evm_enriched_token_transfers') }}
    where block_date >= dateadd(day, -{{ lookback_days }}, current_date())
      and block_date < current_date()  -- Exclude today (incomplete data)
),

-- Chain metadata to map artemis_chain_id to coingecko_id for pricing lookup
chain_metadata as (
    select
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
),

-- Prices joined via coingecko_id (matches the model logic)
prices as (
    select
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref('daily_token_prices_by_chain') }} p
    inner join chain_metadata c
        on p.coingecko_id = c.chain_ecosystem_id
),

recomputed_hashes as (
    -- Recompute hashes using the same logic as the model
    -- This mirrors the hash computation in fact_evm_enriched_token_transfers.sql:151-156
    select
        ct.transaction_hash,
        ct.event_index,
        ct.artemis_chain_id,
        ct.block_date,
        ct.source_row_hash as classified_hash,
        p.price,
        p.decimals,
        p.symbol,
        md5(concat_ws('|',
            ct.source_row_hash,                                      -- Upstream hash from classified_transfers
            {{ normalize_numeric_for_hash('p.price', precision=18) }},  -- Pricing output (deterministic)
            coalesce(p.decimals::varchar, ''),                       -- Pricing output (integer - safe)
            coalesce(p.symbol::varchar, '')                          -- Pricing output (string - safe)
        )) as recomputed_hash
    from {{ ref('fact_evm_classified_token_transfers') }} ct
    left join prices p
        on ct.block_date = p.date
        and lower(ct.contract_address) = lower(p.contract_address)
        and ct.artemis_chain_id = p.artemis_chain_id
    where ct.block_date >= dateadd(day, -{{ lookback_days }}, current_date())
      and ct.block_date < current_date()
),

mismatches as (
    -- Find rows where stored hash doesn't match recomputed hash
    select
        s.transaction_hash,
        s.event_index,
        s.artemis_chain_id,
        s.block_date,
        s.stored_hash,
        r.recomputed_hash,
        r.classified_hash,
        r.price,
        r.decimals,
        r.symbol,
        'HASH_MISMATCH: stored hash does not match recomputed hash' as failure_reason
    from stored_hashes s
    inner join recomputed_hashes r
        on s.transaction_hash = r.transaction_hash
        and s.event_index = r.event_index
        and s.artemis_chain_id = r.artemis_chain_id
    where s.stored_hash != r.recomputed_hash
)

-- Return mismatches (test passes if no rows returned)
-- Limit to 100 rows to avoid overwhelming output on large failures
select * from mismatches
limit 100
