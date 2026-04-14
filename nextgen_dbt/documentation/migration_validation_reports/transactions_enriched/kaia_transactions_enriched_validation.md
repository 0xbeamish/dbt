# Transactions Enriched Validation: Kaia

**Date:** 2026-04-13
**Status:** PASS

## Coverage
- Date range: 2026-03-14 to 2026-04-13 (31 days, 30-day window)
- Total rows (30-day): 4,714,994
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 100.00% (1,113,457 / 1,113,457 in 7-day window)
- AVG gas_usd: $0.00079
- MEDIAN gas_usd: $0.000165
- MAX gas_usd: $4.18
- Negative gas_usd: 0
- Native token price: KLAY ~$0.048 via gas_token_coingecko_id='klay-token' — reasonable
- Unpriceable dates: None

## Legacy Anchor
- No legacy `FACT_KAIA_TRANSACTIONS_V2` table found — Phase 2b skipped
- Kaia was migrated directly to nextgen (Dune source), no legacy _transactions_v2 model exists

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: ~0.1% (only Stargate bridge labeled, 517 txns / 479,844)
- Category coverage: ~1.6% (EOA 1.52%, bridge 0.11%)
- Top apps: Stargate (517 txns) — only labeled app
- Category distribution:
  - NULL: 98.37% (unlabeled contract interactions)
  - EOA: 1.52% (simple KLAY transfers)
  - bridge: 0.11% (Stargate)
- EOA detection: Very low EOA rate — Kaia is heavily contract-interaction driven
- EOA wallet rates: Not yet verified (requires deployed view)

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 15 (expected)

## Pipeline Health
- View compile: PASS (verified via dbt compile)
- Query performance: All queries completed in 1-5s with partition pruning
- Data freshness: 2026-04-13 (0 days behind) — OK

## Notes
- Kaia has extremely low label coverage (~0.1% app) — this reflects the address labels dim's coverage for this chain, not a view issue
- The 98.4% unlabeled rate means downstream `by_application` and `by_category` breakdowns will be nearly empty for Kaia
- KLAY native token pricing works correctly via gas_token_coingecko_id='klay-token'
- No legacy anchor available — Kaia was a nextgen-native chain (Dune source, never had a _transactions_v2 model)
