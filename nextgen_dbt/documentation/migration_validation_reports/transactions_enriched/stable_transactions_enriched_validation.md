# Transactions Enriched Validation: Stable

**Date:** 2026-04-14
**Status:** PASS (with HIGH note)

## Phase 2b Assessment
- No legacy table exists for Stable transactions enriched.
- Validation is against the nextgen enriched view only (no legacy comparison).

## Coverage
- 7-day rows: 15,995
- Data only through 2026-04-10. Likely a very new or test chain.
- Date gaps: Data stops at Apr 10 (current date is Apr 14)

## Gas Pricing
- Priced: 0.00% — price_missing = 15,995 (not tx_fee=0)
- tx_fee=0 count: 22
- NULL tx_fee count: 0
- Negative gas_usd: 0
- Root cause: **No chain metadata row** in gold_chains_metadata for chain='stable'. gas_token_coingecko_id is NULL, so no price can be resolved.

## Labels (VW_TRANSACTIONS_LABELED)
- Not enough data in 3-day window (chain stops at Apr 10, current date is Apr 14).

## Data Integrity
- NULL critical columns: All clean (0 NULLs on tx_hash, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)

## Pipeline Health
- View compile: PASS
- Data freshness: Data stops at 2026-04-10 (4 days behind)

## Triage
- **Severity: HIGH**
- **Root cause:** Missing row in gold_chains_metadata for chain='stable'. The view correctly produces NULL gas_usd when no chain metadata exists -- this is not a view bug.
- **Fix:** Add stable to chains_seed.csv with correct gas_token_coingecko_id.
- **Impact:** 100% of transactions are unpriced due to missing metadata, not a logic error.

## Notes
- The pricing failure is real but caused by missing chain metadata configuration, not a view bug. The enriched view correctly handles the NULL gas_token_coingecko_id case by producing NULL gas_usd.
- Very low volume chain (16K rows over ~10 days) suggests this is a newly onboarded or test chain.
- Once chain metadata is added with the correct gas_token_coingecko_id, pricing should resolve automatically since the view re-joins at query time.
