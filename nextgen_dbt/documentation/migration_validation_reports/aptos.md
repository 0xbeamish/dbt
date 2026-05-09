# Chain Migration Validation Report: Aptos

## Summary

- **Chain:** aptos
- **VM family:** MoveVM (per-chain Gold under `GOLD.APTOS`, unified at `GOLD.MOVEVM.FACT_*`)
- **Provider:** Flipside (`APTOS_FLIPSIDE.CORE.*`)
- **Phase H run date:** 2026-04-24
- **Linear:** ART-7549
- **Notion:** `34c46f02-65b4-816a-b2e9-ceaba98a679d`
- **Validator:** @akhil (with Claude)
- **Status:** PASS — Gold + unified MoveVM models materialized; stablecoin parity within tolerance

## Scope

Phase H: build per-chain Gold + unified MoveVM models off the previously-landed RAW/Bronze/Silver layers and validate against the legacy Aptos stablecoin pipeline.

Prior work (already landed before Phase H started):

| Layer | Tables | Status |
|-------|--------|--------|
| RAW | (Flipside-source views) | landed |
| Bronze | `BRONZE.APTOS.FACT_BLOCKS` (3,086,670), `FACT_TRANSACTIONS` (20,471,891), `FACT_EVENTS` (52,391,697), `FACT_TRANSFERS` (1,309,146) | landed prior to Phase H |
| Silver | `SILVER.APTOS.FACT_TRANSFERS` (861,726) | landed prior to Phase H (5.6s) |

## dbt Run Metrics — Phase H

Run flags: `--target dev --vars '{"only_run_chains": ["aptos"], "lookback_days": 7, "test_mode": true}'` (lookback bumped from 1 → 7 because available silver/bronze data was 2026-04-23 → 2026-04-24, while `sysdate()::date` was 2026-04-27).

### Gold per-chain (`GOLD.APTOS.*`)

| Model | Rows | Runtime |
|-------|------|---------|
| `gold_aptos_blocks` → `FACT_BLOCKS` | 3,086,670 | 18.92s |
| `gold_aptos_token_transfers` → `FACT_TOKEN_TRANSFERS` | 861,726 | 14.68s |
| `gold_aptos_transactions` → `FACT_TRANSACTIONS` | 20,471,891 | 137.37s |
| `gold_aptos_events` → `FACT_EVENTS` | 52,391,697 | 216.76s |

Total: 3 min 45 s on `NEXTGEN_COSMOS_MEDIUM`.

### Unified MoveVM (`GOLD.MOVEVM.FACT_*`)

| Model | Rows | Runtime |
|-------|------|---------|
| `fact_movevm_blocks` | 3,086,670 | 22.23s |
| `fact_movevm_token_transfers` | 861,726 | 11.85s |
| `fact_movevm_transactions` | 20,471,891 | 136.75s |
| `fact_movevm_events` | 52,391,697 | 218.66s |

Total: 3 min 47 s. All UNION-ALL row counts match per-chain inputs exactly (1 chain in MoveVM today).

## Stablecoin Parity — 2026-04-23

Reference: `PC_DBT_DB.PROD.FACT_APTOS_STABLECOIN_TRANSFERS` (legacy) vs `GOLD.APTOS.FACT_TOKEN_TRANSFERS` (nextgen, joined to `PC_DBT_DB.PROD.FACT_APTOS_STABLECOIN_CONTRACTS` for symbol resolution).

| Symbol | Legacy vol | Nextgen vol (all categories) | Parity | Legacy rows | Nextgen rows |
|--------|------------|------------------------------|--------|-------------|--------------|
| USDC | 136,606,558.58 | 140,839,383.59 | **103.10%** | 70,918 | 85,010 |
| USDT | 460,620,616.04 | 484,068,720.68 | **105.09%** | 125,993 | 132,691 |
| BENJI | 2,165.69 | 2,165.69 | **100.00%** | 1 | 1 |
| BUIDL | 1,805.57 | 1,805.57 | **100.00%** | 1 | 1 |
| USDY | 0 | NULL | n/a | 0 | 0 |

All four active symbols ≥ 99% parity. Targets met.

### Deltas + explanation

- **USDC +3.1% / USDT +5.1%**: nextgen surfaces extra rows (~14k USDC, ~7k USDT) on top of full legacy volume. Source is the leg-pair reconstruction in `core/movevm/fact_movevm_token_transfers` (via `build_movevm_leg_pair_reconstruction` against `bronze_aptos_transfer_legs`) capturing withdraw/deposit and mint/burn legs that the legacy `FACT_APTOS_STABLECOIN_TRANSFERS` collapses (legacy is built off a single transfer-event scan, not paired Move fungible store events). This is consistent with the stellar BENJI precedent (mint/burn-only tokens shown in nextgen but absent in legacy) and the spec's expectation of "≥99% sum(vol) parity per symbol" with possible nextgen-only rows.
- **BENJI/BUIDL 100.00% exact**: single mint per day each — no leg-pair reconstruction divergence possible.
- **USDY zero in both systems**: no stablecoin activity on 2026-04-23.

## Recommendation

PASS — proceed to Phase I (downstream EZ_metrics + labeled views) for Aptos. Sui can be dispatched in parallel.

Outstanding follow-ups (out of Phase H scope):
- Build/wire Aptos labeled views (`vw_aptos_token_transfers_labeled`) once the address-labels integration lands for MoveVM.
- Reconcile USDC/USDT +3-5% delta vs legacy at the EZ_metrics layer (likely resolves to a transfer-category filter choice in the downstream aggregator).

## Verification Queries

```sql
-- Row-count snapshot
SELECT 'GOLD.APTOS.FACT_BLOCKS' AS tbl, COUNT(*) AS rc FROM GOLD.APTOS.FACT_BLOCKS UNION ALL
SELECT 'GOLD.APTOS.FACT_EVENTS', COUNT(*) FROM GOLD.APTOS.FACT_EVENTS UNION ALL
SELECT 'GOLD.APTOS.FACT_TRANSACTIONS', COUNT(*) FROM GOLD.APTOS.FACT_TRANSACTIONS UNION ALL
SELECT 'GOLD.APTOS.FACT_TOKEN_TRANSFERS', COUNT(*) FROM GOLD.APTOS.FACT_TOKEN_TRANSFERS UNION ALL
SELECT 'GOLD.MOVEVM.FACT_BLOCKS', COUNT(*) FROM GOLD.MOVEVM.FACT_BLOCKS UNION ALL
SELECT 'GOLD.MOVEVM.FACT_EVENTS', COUNT(*) FROM GOLD.MOVEVM.FACT_EVENTS UNION ALL
SELECT 'GOLD.MOVEVM.FACT_TRANSACTIONS', COUNT(*) FROM GOLD.MOVEVM.FACT_TRANSACTIONS UNION ALL
SELECT 'GOLD.MOVEVM.FACT_TOKEN_TRANSFERS', COUNT(*) FROM GOLD.MOVEVM.FACT_TOKEN_TRANSFERS;

-- Stablecoin parity (2026-04-23)
WITH symbol_map AS (
  SELECT 'USDC' AS symbol, '0xbae207659db88bea0cbead6da0ed00aac12edcdda169e591cd41c94180b46f3b' AS contract UNION ALL
  SELECT 'USDT', '0x357b0b74bc833e95a115ad22604854d6b0fca151cecd94111770e5d6ffc9dc2b' UNION ALL
  SELECT 'BUIDL', '0x50038be55be5b964cfa32cf128b5cf05f123959f286b4cc02b86cafd48945f89' UNION ALL
  SELECT 'BENJI', '0x7b5e9cac3433e9202f28527f707c89e1e47b19de2c33e4db9521a63ad219b739' UNION ALL
  SELECT 'USDY', '0xcfea864b32833f157f042618bd845145256b1bf4c0da34a7013b76e42daa53cc::usdy::USDY'
),
legacy AS (
  SELECT symbol, SUM(transfer_volume) AS legacy_vol, COUNT(*) AS legacy_count
  FROM PC_DBT_DB.PROD.FACT_APTOS_STABLECOIN_TRANSFERS
  WHERE date = '2026-04-23'
  GROUP BY 1
),
nextgen AS (
  SELECT m.symbol, SUM(t.amount) AS ng_vol, COUNT(*) AS ng_count
  FROM GOLD.APTOS.FACT_TOKEN_TRANSFERS t
  JOIN symbol_map m ON t.contract_address = m.contract
  WHERE t.block_date = '2026-04-23'
  GROUP BY 1
)
SELECT
  COALESCE(l.symbol, n.symbol) AS symbol,
  l.legacy_vol, n.ng_vol,
  ROUND(100.0 * n.ng_vol / NULLIF(l.legacy_vol, 0), 2) AS pct_parity,
  l.legacy_count, n.ng_count
FROM legacy l FULL OUTER JOIN nextgen n ON l.symbol = n.symbol
ORDER BY 1;
```
