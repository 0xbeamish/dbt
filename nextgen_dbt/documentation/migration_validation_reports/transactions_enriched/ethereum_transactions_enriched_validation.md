# Transactions Enriched Validation: Ethereum

**Date:** 2026-04-13
**Status:** PASS

## Coverage
- Date range: 2026-03-14 to 2026-04-13 (31 days, 30-day window)
- Total rows (30-day): 71,789,612
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None

## Gas Pricing
- Priced: 100.00% (19,082,753 / 19,082,753 in 7-day window)
- AVG gas_usd: $0.10
- MEDIAN gas_usd: $0.009
- MAX gas_usd: $103,114 (legitimate high-gas transaction — not an overflow)
- Negative gas_usd: 0
- Native token price verification: ETH prices $2,073-$2,108 via gas_token_coingecko_id='ethereum' — reasonable
- Unpriceable dates: None

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: 19.77% (1,836,381 / 9,287,707 in 3-day window)
- Category coverage: 83.94% (7,795,849 / 9,287,707)
- Top apps: Tether (42.8%), Circle (18.8%), Uniswap (5.5%), MEXC (4.5%), OpenSea (3.2%)
- Category distribution:
  - EOA: 64.36% (simple native transfers)
  - UNLABELED: 16.06% (contract interactions without labels)
  - stablecoin: 12.19%
  - cefi: 2.73%
  - defi: 1.96%
  - nft_app: 0.70%
  - bridge: 0.46%
  - Other categories: <0.5% each
- EOA detection: is_simple_transfer logic verified (input_data='0x', value>0, to_address not null)
- EOA wallet rates: Not yet verified (eoa_addresses table needed)

## Data Integrity
- NULL critical columns: All clean (0 NULLs across tx_hash, block_date, from_address, tx_fee, chain, artemis_chain_id, source_row_hash)
- Address validation: Clean (0 bad from_address, 0 bad to_address lengths)
- Contract deployments (NULL to_address): 3,428 (expected)
- Protocol contracts join: Not yet verified (requires deployed view)

## Pipeline Health
- View compile: PASS (verified via dbt compile)
- Query performance: All queries completed in 0.6-5.7s with partition pruning
- Data freshness: 2026-04-13 (0 days behind) — OK

## Notes
- App coverage of ~20% is expected for Ethereum — most transactions are simple ETH transfers (64% EOA) or interactions with unlabeled contracts
- The max gas_usd of $103K is legitimate (complex DeFi transactions during periods of high gas prices)
- Tether and Circle dominating labeled apps aligns with Ethereum's stablecoin-heavy activity
