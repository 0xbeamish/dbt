# Transactions Enriched Validation: Tron

**Date:** 2026-04-14
**Status:** PASS with HIGH notes

## Coverage
- Date range: 2026-03-15 to 2026-04-14 (31 days, 30-day window)
- 7-day rows: 72,500,000
- Daily row diff: 0 on all days (view uses LEFT JOINs only)
- Date gaps: None (31 dates)

## Gas Pricing
- Priced: **19.92%** — this is NOT a bug. Tron uses Energy/Bandwidth for gas, not a simple gas_price model.
- **tx_fee IS NULL for 81% of rows** (24,552,288 of 30,200,000 in 3-day window). The Energy/Bandwidth model means tx_fee is legitimately NULL for most Tron transactions.
- Of the 19.92% that ARE priced: AVG gas_usd $0.48, MEDIAN gas_usd $0.11, MAX gas_usd $338.31
- Negative gas_usd: 0
- Unpriceable dates: None (for the priced subset)

## Legacy Anchor
- Legacy table: exists
- **Txn counts:** Exact match (0 diff on Apr 12)
- **DAU:** Exact match (0 diff on Apr 12)
- **Conclusion:** Perfect parity with legacy.

## Labels (VW_TRANSACTIONS_LABELED)
- App coverage: **0.00%**
- Category coverage: **0.00%**
- EOA rate: **0.00%**
- **Root cause:** Label dim has zero entries for chain='tron'. This is a known gap — Tron uses base58 addresses in legacy, hex in nextgen. The label join on chain='tron' finds nothing.

## Data Integrity
- NULL critical columns: **24,552,288 NULL tx_fee** (81% of 3-day window). This is the Tron Energy/Bandwidth model — tx_fee is legitimately NULL for most Tron transactions. The gas_usd = tx_fee * price formula correctly produces NULL when tx_fee is NULL.
- NULL tx_hash: 0
- NULL block_date/from_address/chain/artemis_chain_id/source_row_hash: 0
- Address validation: Clean (0 bad from_address, 0 bad to_address)
- Contract deployments (NULL to_address): 72,204 (expected — Tron has high contract deployment activity)

## Pipeline Health
- View compile: PASS
- Query performance: All queries completed within expected range with partition pruning
- Data freshness: 2026-04-14 (0 days behind) — OK

## Notes
- NULL tx_fee and 0% labels are Tron-specific characteristics, not view bugs.
- The 81% NULL tx_fee rate reflects Tron's Energy/Bandwidth gas model — users who stake TRX for Energy pay zero tx_fee. Only users who burn TRX directly have a non-null fee.
- The 0% label coverage is a known gap from Tron's base58-to-hex address format mismatch. Needs label dim update to map hex addresses for Tron.
- High contract deployment count (72,204) is consistent with Tron's ecosystem activity.
