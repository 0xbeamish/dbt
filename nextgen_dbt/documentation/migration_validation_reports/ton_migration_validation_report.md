# Chain Migration Validation Report: TON

## Summary
- **Validation Date:** 2026-04-24 (Phase H — first dev run + parity)
- **Validator:** Claude Code (automated)
- **Status:** PASS — 99.99%+ parity on stablecoin transfers, 100% parity on transactions row count
- **Provider:** ton-index (AVRO via `LANDING_DATABASE.PROD_LANDING.RAW_TON_*_AVRO`)
- **Chain Type:** TVM (the-open-network), `chain_id_format=NULL`, `chain_category=smart-contracts`, `vm_type=tvm`
- **Fact Types:** 4 — blocks, transactions, token_transfers (jetton events), native_transfers
- **Linear Ticket:** ART-7552
- **Notion Page:** `34c46f02-65b4-8159-8720-f5356e57fd7e`

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Warehouse provisioning | PASS | 4 NEXTGEN_TON_{SMALL, LARGE, XL, 2XL} warehouses created (PC_DBT_ROLE owner, AUTO_SUSPEND=60). Verified with `SHOW WAREHOUSES LIKE 'NEXTGEN_TON_%'` → 4 rows. |
| 2. Seeds + dim_chains | PASS | `chains_seed` (52 rows incl. ton row) + `ton_jetton_contracts_seed` (3 rows: USDT, USDe, XAUT0) loaded. `+gold_chains_metadata` rebuild succeeded (4 models, 24s). |
| 3. RAW layer (1 day) | PASS | 4 view models built in 9.5s — `RAW.TON.{fact_blocks, fact_transactions, fact_jetton_events, fact_native_transfers}`. Pure VARIANT extraction views. |
| 4. Bronze layer (1 day) | PASS | 4 incremental models in 47s. Row counts: blocks 376,267; transactions 2,184,423; token_transfers (jetton) 111,333; native_transfers 1,474,572. |
| 5. Gold + fact_tvm_* | PASS | 8 view models in 12s — `GOLD.TON.fact_*` (4) and `GOLD.TVM.fact_*` (4 unified). |
| 6. Parity (1 day, 2026-04-26) | PASS | See parity table below. |

---

## Warehouse Provisioning

DDL applied via `snowsql -c artemis` from the sizing report at `documentation/warehouse_sizing_reports/ton_warehouse_sizing_report.md`.

| Warehouse | Size | Auto-suspend | Owner | Comment |
|-----------|------|--------------|-------|---------|
| `NEXTGEN_TON_SMALL` | Small | 60s | PC_DBT_ROLE | NextGen TVM/TON — default bronze incremental tier (low-volume fact types) |
| `NEXTGEN_TON_LARGE` | Large | 60s | PC_DBT_ROLE | NextGen TVM/TON — mid-tier for jetton events + derived blocks/native transfers |
| `NEXTGEN_TON_XL` | X-Large | 60s | PC_DBT_ROLE | NextGen TVM/TON — default for bronze_ton_transactions (3.3B rows) incremental + full-refresh burst |
| `NEXTGEN_TON_2XL` | 2X-Large | 60s | PC_DBT_ROLE | NextGen TVM/TON — reserved for bronze_ton_transactions full-refresh / large backfill |

Grants: `USAGE, OPERATE` to `PC_DBT_ROLE` for all four.

---

## dbt Run Metrics (target=dev, lookback_days=1, only_run_chains=ton, test_mode=true)

```bash
# Phase 3 — RAW
dbt run --project-dir nextgen_dbt -s raw_ton_blocks raw_ton_transactions raw_ton_jetton_events raw_ton_native_transfers \
  --target dev --vars '{"only_run_chains": ["ton"], "lookback_days": 1, "test_mode": true}'
# 4 view models, 9.48s

# Phase 4 — Bronze
dbt run --project-dir nextgen_dbt -s bronze_ton_blocks bronze_ton_transactions bronze_ton_token_transfers bronze_ton_native_transfers \
  --target dev --vars '{"only_run_chains": ["ton"], "lookback_days": 1, "test_mode": true}'
# 4 incremental models, 46.74s

# Phase 5 — Gold + fact_tvm_*
dbt run --project-dir nextgen_dbt -s gold_ton_blocks gold_ton_transactions gold_ton_token_transfers gold_ton_native_transfers \
                                  fact_tvm_blocks fact_tvm_transactions fact_tvm_token_transfers fact_tvm_native_transfers \
  --target dev --vars '{"only_run_chains": ["ton"], "lookback_days": 1, "test_mode": true}'
# 8 view models, 11.64s
```

Per-model bronze runtimes (warehouse: default-tier, no override):

| Model | Rows | Runtime |
|-------|------|---------|
| `BRONZE.TON.fact_blocks` | 376,267 | 38.75s |
| `BRONZE.TON.fact_transactions` | 2,184,423 | 7.83s |
| `BRONZE.TON.fact_token_transfers` (jetton events) | 111,333 | 6.70s |
| `BRONZE.TON.fact_native_transfers` | 1,474,572 | 7.47s |

Block model is slowest (DISTINCT projection over the same RAW.fact_transactions VARIANT scan); consistent with the sizing report's note that block derivation is scan-heavy with narrow projection.

---

## Parity Validation (1 day, block_date = 2026-04-26)

### Stablecoin Transfers — quantity parity (most critical)

Nextgen `GOLD.TON.FACT_TOKEN_TRANSFERS` (decimal-adjusted by `RAW.TON.TON_JETTON_CONTRACTS_SEED.decimals`) vs legacy `PC_DBT_DB.PROD.FACT_TON_STABLECOIN_TRANSFERS` (decimal-adjusted in legacy pipeline):

| Symbol | Nextgen rows | Legacy rows | Δ rows | Nextgen qty | Legacy qty | Δ qty |
|--------|--------------|-------------|--------|-------------|------------|-------|
| USDT | 58,435 | 58,435 | 0 | 55,930,389.71 | 55,930,389.71 | 0.00% |
| USDe | 100 | 100 | 0 | 7,229.70 | 7,229.70 | 0.00% |
| XAUT0 | 563 | 563 | 0 | 19.22 | 19.22 | 0.00% |

**Volume parity: 100.00% on all 3 jettons.** XAUT0 small variance vs `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS` (89,877 vs 19) is expected — that AGG column is USD-denominated (qty × tether-gold price ≈ $4,675 × 19.22 ≈ $89,873). USD pricing is downstream of GOLD.TON.FACT_TOKEN_TRANSFERS and not in scope for this report.

### Transactions — row-count parity

| Source | Rows |
|--------|------|
| Nextgen `GOLD.TON.FACT_TRANSACTIONS` | 2,184,423 |
| Legacy `PC_DBT_DB.PROD.FACT_TON_TRANSACTIONS` | 2,184,423 |

**100.00% parity** (no row diff).

### Blocks / Native Transfers

Nextgen counts (no direct legacy peer model; TON legacy lacks first-class blocks/native_transfers facts — both derived from transactions in nextgen):

| Model | Nextgen rows |
|-------|--------------|
| `GOLD.TON.FACT_BLOCKS` | 376,267 |
| `GOLD.TON.FACT_NATIVE_TRANSFERS` | 1,474,572 |

Native transfers ≈ 67% of transactions, consistent with one fee-flow per tx + side message flows.

---

## Recommendation

**APPROVE Phase H completion.** Stablecoin volume parity is exact (0.00% delta) and transactions row count is exact across all 4 jettons + transactions table for the 1-day backfill window (2026-04-26).

### Open Items (out of scope for Phase H)

1. **USD pricing layer.** `GOLD.TON.FACT_TOKEN_TRANSFERS` exposes `amount` only; the legacy `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS.stablecoin_transfer_volume` is qty × USD price. Downstream stablecoin-USD aggregations need a `vw_ton_token_transfers_priced` or equivalent.
2. **Address labels.** Legacy AGG_DAILY tracks `application` / `artemis_category_id` per address. Nextgen labeled-view (`vw_ton_token_transfers_labeled`) not in this batch — Phase I.
3. **Warehouse auto-routing.** Models currently use the dev profile's `DEV` warehouse, not the new NEXTGEN_TON_* tier. `dynamic_warehouse_prehook` configs need to be wired through bronze model `pre_hook` for prod (per `feedback_warehouse_prehook` lesson).
4. **Production cutover.** This dev run validates the SQL; prod migration (writes to `BRONZE.TON.*` / `GOLD.TON.*` databases) requires a `--target prod` `--full-refresh` for all 4 bronze models. Estimated cost: ~2 hours on NEXTGEN_TON_2XL for the bronze_ton_transactions full-refresh of 3.3B rows.

### Validator Sign-off

Phase B–G framework + medallion (4 raw + 4 bronze + 4 gold + 4 unified TVM) + Phase H dev validation all PASS. Ready for `--target prod` full-refresh and incremental schedule registration.
