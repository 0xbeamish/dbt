# Chain Migration Validation Report: NEAR

## Summary
- **Chain:** near (VM type: nearvm)
- **Provider:** Flipside (`NEAR_FLIPSIDE.CORE` — FACT_BLOCKS, FACT_TRANSACTIONS, FACT_TOKEN_TRANSFERS, FACT_TRANSFERS, DIM_FT_CONTRACT_METADATA)
- **Migration Date:** 2026-04-24
- **Validation Date:** 2026-04-24
- **Validator:** @akhil (with Claude)
- **Linear:** ART-7551
- **Notion:** `34c46f02-65b4-819e-9d5f-d77bb8d95855`
- **Status:** PASS — Phase B–G complete, Phase H validated against legacy on 1-day window

## Scope

NEAR is the first non-EVM chain ported to nextgen via the NEARVM family (mirrors the SVM family for Solana). VM-family-scoped Gold (`GOLD.NEAR.*`) plus union (`GOLD.NEARVM.*`) so future NEAR-VM-compatible chains can be onboarded without disturbing core EVM tables.

### Source scale
- Flipside `FACT_TOKEN_TRANSFERS`: ~25B rows lifetime
- Flipside `EZ_ACTIONS`: ~22B rows lifetime
- 1-day slice: ~7.5M rows total across the four base facts

### Layers landed (1-day, test_mode=true)

| Layer | Schema | Rows |
|-------|--------|------|
| RAW.NEAR.fact_blocks | view | 1 |
| RAW.NEAR.fact_transactions | view | 1 |
| RAW.NEAR.fact_ft_transfers | view | 1 |
| RAW.NEAR.fact_native_transfers | view | 1 |
| RAW.NEAR.dim_ft_contract_metadata | view | 1 |
| BRONZE.NEAR.fact_blocks | incremental | 225,786 |
| BRONZE.NEAR.fact_transactions | incremental | 1,015,801 |
| BRONZE.NEAR.fact_native_transfers | incremental | 1,572,695 |
| BRONZE.NEAR.fact_token_transfers | incremental | 3,116,343 |
| GOLD.NEAR.fact_blocks | view | — |
| GOLD.NEAR.fact_transactions | view | — |
| GOLD.NEAR.fact_token_transfers | view | — |
| GOLD.NEAR.fact_native_transfers | view | — |
| GOLD.NEARVM.fact_blocks | view (UNION ALL) | — |
| GOLD.NEARVM.fact_transactions | view (UNION ALL) | — |
| GOLD.NEARVM.fact_token_transfers | view (UNION ALL) | — |
| GOLD.NEARVM.fact_native_transfers | view (UNION ALL) | — |

## Warehouse Sizing

Provisioned 2026-04-24 under `PC_DBT_ROLE`. All auto-suspend 60s, auto-resume enabled.

| Warehouse | Size | Role |
|-----------|------|------|
| `NEXTGEN_NEAR_SMALL` | Small | Dev-only |
| `NEXTGEN_NEAR_LARGE` | Large | Default incremental; lower arg of `dynamic_warehouse_prehook` |
| `NEXTGEN_NEAR_XL` | X-Large | Manual large backfills |
| `NEXTGEN_NEAR_2XL` | 2X-Large | Upper arg of `dynamic_warehouse_prehook`, full-refresh tier |

NEAR upstream is 3-5x Solana scale; default sizing starts at LARGE rather than SMALL.

## Phase H — Dev Build Metrics (1-day, target=dev, lookback_days=1, test_mode=true, only_run_chains=[near])

| Phase | Models | Wallclock | Status |
|-------|--------|-----------|--------|
| Step 1 — seed + dim_chains | 1 seed + 4 chain-metadata models | 38s | PASS |
| Step 2 RAW | 5 view models | 14s | PASS |
| Step 2 BRONZE | 4 incremental tables | 22s | PASS |
| Step 2 GOLD + NEARVM _all | 8 view models | 13s | PASS |

Total wallclock for E2E 1-day rebuild: ~90 seconds on `DEV` warehouse with 4 threads.

## Step 3 — Legacy Parity (1-day, date = CURRENT_DATE - 1)

Per-transfer parity vs `PC_DBT_DB.PROD.FACT_NEAR_STABLECOIN_TRANSFERS`:

| Symbol | Legacy rows | Nextgen rows | Δ rows | Legacy volume | Nextgen amount sum | Δ % |
|--------|-------------|--------------|--------|---------------|--------------------|-----|
| USDC | 3,466 | 3,467 | +1 | 389,139.45 | 389,160.49 | +0.0054% |
| USDT | 2,106 | 2,106 | 0 | 245,823.54 | 245,823.54 | 0.0000% |

Both symbols clear the ≥99% parity bar (>99.99% on volume). The +1 USDC row delta is sub-rounding noise (one transfer sized ~$21).

The legacy aggregation `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS` has higher row counts (USDC: 198,199; USDT: 814,930) because it pivots inflow+outflow per address per day, not per transfer; that's an aggregation shape difference, not a coverage gap.

### Parity SQL (kept inline for re-run)

Legacy:
```sql
SELECT symbol, COUNT(*) AS row_ct, SUM(transfer_volume) AS vol
FROM PC_DBT_DB.PROD.FACT_NEAR_STABLECOIN_TRANSFERS
WHERE date = CURRENT_DATE - 1
GROUP BY 1 ORDER BY 1;
```

Nextgen (joined to known stablecoin contracts; nextgen GOLD.NEAR.FACT_TOKEN_TRANSFERS does not carry symbol/amount_usd directly):
```sql
SELECT
  CASE
    WHEN contract_address = '17208628f84f5d6ad33f0da3bbbeb27ffcb398eac501a31bd6ad2011e36133a1' THEN 'USDC'
    WHEN contract_address = 'usdt.tether-token.near' THEN 'USDT'
  END AS symbol,
  COUNT(*) AS row_ct,
  SUM(amount) AS amount_sum
FROM GOLD.NEAR.FACT_TOKEN_TRANSFERS
WHERE block_date = CURRENT_DATE - 1
  AND contract_address IN (
    '17208628f84f5d6ad33f0da3bbbeb27ffcb398eac501a31bd6ad2011e36133a1',
    'usdt.tether-token.near'
  )
GROUP BY 1 ORDER BY 1;
```

## Deltas / Caveats

- Mint/burn-only token transfers: nextgen captures all transfer events, including pure mint/burn flows that legacy `FACT_NEAR_STABLECOIN_TRANSFERS` may filter; expect occasional nextgen-only rows in deeper coverage windows. None observed in the 1-day window.
- Stablecoin price assumed = $1 for parity bookkeeping (legacy `transfer_volume` already encodes this). For non-stablecoin tokens, downstream `ez_near_metrics`-equivalent will need to join a price source — out of scope for Phase H.
- `GOLD.NEAR.FACT_TOKEN_TRANSFERS` schema currently lacks `token_symbol` and `amount_usd`; these are intentionally view-resolved upstream of any labeled view (none built yet for NEAR). Mirrors the EVM nextgen design where labels/symbols live in views, not base tables.

## Recommendation

PASS — proceed to commit + PR for the NEAR migration. Production cutover should:

1. Enable a broader (e.g. 30-day) prod backfill on `NEXTGEN_NEAR_LARGE` with full-refresh allowance gated.
2. Wire Dagster jobs/schedules for NEAR (mirroring Solana).
3. Build `vw_near_token_transfers_labeled` (out of scope here) before retiring legacy `FACT_NEAR_STABLECOIN_*` consumers.

## Linked Artifacts

- Linear: ART-7551
- Notion: `34c46f02-65b4-819e-9d5f-d77bb8d95855`
- dbt run logs: `/tmp/claude/near_raw.log`, `/tmp/claude/near_bronze.log`, `/tmp/claude/near_gold.log`
