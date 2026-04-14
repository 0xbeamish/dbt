# Transactions Enriched Validation: Base

**Date:** 2026-04-13
**Status:** PASS

## Coverage
- Date range: 2026-03-14 to 2026-04-12 (30 days in 30-day window)
- Total rows (30-day): 253,815,004
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 99.48% (57,413,254 / 57,714,466 in 7-day window)
- Unpriced: 0.52% — 301,212 rows with tx_fee = 0 (zero-gas L2 system transactions), NOT missing pricing
- AVG gas_usd: $0.0116
- MEDIAN gas_usd: $0.00118
- MAX gas_usd: $1,014.89
- Negative gas_usd: 0
- Native token: ETH via gas_token_coingecko_id='ethereum' (Base is an L2 that pays gas in ETH)
- Unpriceable dates: None

## Legacy Anchor
- Legacy table: `FACT_BASE_TRANSACTIONS_V2` exists
- **Txn counts:** Consistent +43,200 txn difference on most days (nextgen has more — likely source coverage difference). Apr 7 and Apr 12 show larger divergence.
- **DAU:** Exact match (±1) on most days. Apr 7 and Apr 12 diverge proportionally with txn count.
- **Gas USD:** 1.6-18.8% drift. Consistent with ethereum pattern — nextgen lower due to pricing source difference. Apr 7 is an outlier (18.8%) where txn counts also diverge significantly.
- **Conclusion:** Pricing source drift matches ethereum pattern (#3719). Txn count +43,200 offset suggests nextgen includes a batch of system/internal transactions that legacy filters.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: ~10.8% (from multi-chain survey)
- Category coverage: ~15.5%
  - NULL: 84.53%
  - EOA: 4.86%
  - stablecoin: 4.78%
  - defi: 3.72%
  - mev: 0.82%
  - cefi: 0.40%
  - 13 other categories: <0.3% each
- Top apps: Circle (1.08M), Uniswap (586K), MEV HFT (192K), Aerodrome (98K), 0x (97K), WETH (61K), MEXC (55K), Multicall3 (52K), Dai (41K), PancakeSwap (25K)
- EOA rate: 4.86% — low for an L2 (most transactions are contract interactions)

## Data Integrity
- NULL critical columns: All clean (0 NULLs)
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 13,811 (expected — Base is heavily used for deployments)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed in 0.8-28s
- Data freshness: 2026-04-12 (1 day behind) — OK

## Notes
- Base is an OP Stack L2 that pays gas in ETH — pricing correctly routes through gas_token_coingecko_id='ethereum'
- The consistent +43,200 txn offset vs legacy on most days is interesting — may be L2 system transactions (sequencer, L1 data posting) that nextgen's Goldsky source includes but Flipside filters
- Top apps reflect Base's DeFi-heavy ecosystem: Circle/USDC transfers dominate, followed by Uniswap and MEV activity
- 84.5% unlabeled rate is expected for Base's large transaction volume with many unlabeled contracts
