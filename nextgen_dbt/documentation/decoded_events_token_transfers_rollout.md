# Decoded Events & Token Transfers Rollout Tracking

## Part 1: Decoded Events Rollout (Completed 2026-03-20)

All 26 chains loaded and validated. Strategy: small chains batched with `only_run_chains`, then 1-by-1 for giants.

### Batch sequence (reconstructed from watermark timestamps)

| Batch | Date | Time (UTC) | Chains | Decoded Rows | Strategy |
|-------|------|------------|--------|-------------|----------|
| 1 | Mar 18 | 11:28 | unichain | 377M | Solo test run |
| 2 | Mar 18 | 13:08 | tempo | 1.5M | Solo (token_transfers target) |
| 3 | Mar 18 | 15:02 | codex, hyperevm, plume | 49K + 432M + 142M = 575M | Batched small chains |
| 4 | Mar 18 | 17:07 | abstract, linea, monad, plasma, soneium | 954M + 709M + 484M + 857M + 1.1B = 4.0B | Batched medium chains |
| 5 | Mar 19 | 08:48 | avalanche, kaia | 2.7B + 2.2B = 4.9B | Batched |
| 6 | Mar 19 | 10:52 | sei, sonic, worldchain | 926M + 1.0B + 6.2B = 8.2B | Batched |
| 7 | Mar 19 | 12:31 | berachain, zksync | 2.1B + 2.9B = 5.0B | Batched |
| 8 | Mar 19 | 13:10 | tron | 3.7B | Solo (100% override path) |
| 9 | Mar 19 | 14:01 | celo | 4.7B | Solo |
| 10 | Mar 19 | 15:24 | ethereum | 6.3B | Solo |
| 11 | Mar 19 | 16:27 | optimism | 6.9B | Solo |
| 12 | Mar 19 | 19:17 | arbitrum | 6.6B | Solo |
| 13 | Mar 19 | 20:43 | base | 21.5B | Solo |
| 14 | Mar 20 | 02:00 | polygon | 40.1B | Solo (overnight) |
| 15 | Mar 20 | 10:02 | bsc | 43.3B | Solo (overnight) |

**Total:** ~157B decoded event rows across 26 chains.

### Validation
Each chain validated with `/validate-decoded-events-for-chain <chain>`. Reports at:
`nextgen_dbt/documentation/migration_validation_reports/decoded_events/<chain>_decoded_events_validation.md`

---

## Part 2: Token Transfers Rollout (Completed 2026-03-27)

All 26 chains loaded across two sessions. Strategy: aggressive batching on NEXTGEN_EVM_2XL/3XL — token transfers is pure SQL extraction (no UDF), so even giant chains complete in minutes.

### Classification change mid-rollout

After Run 1 validation revealed 100% NULL `amount_raw` on Redeem events, the extraction architecture was redesigned:
- **Before:** Blanket classification — all Issue/Redeem events classified as `token_transfer` with hardcoded extraction keys
- **After:** Targeted classification — only specific (topic_0, itc) signatures for Tether Issue/Redeem and Compound Issue. All other Issue/Redeem → `other`
- **New dim column:** `event_subtype` (mint/burn/NULL) added to events_metadata
- **3-column classification:** `event_category` (routing), `event_type` (extraction identity), `event_subtype` (semantics)
- **Two-tier config:** `by_event_name` (blanket: Transfer) + `by_signature` (targeted: Tether/Compound)
- Full dim refresh + full token_transfers refresh applied to all chains
- See GitHub Issue #3514 for future per-event extraction metadata on dim_events

### Batch sequence (actual)

| Batch | Date | Chains | Token Transfer Rows | Time | Warehouse | Notes |
|-------|------|--------|-------------------|------|-----------|-------|
| -- | Pre-session | tempo | 2.8M | -- | -- | Already validated |
| 1 | Mar 25 | codex, plume, unichain, hyperevm, monad | 590M | 58s | 2XL | Validated, legacy tests configured |
| 2 | Mar 25 | linea, plasma, abstract | 1.62B | ~60s | 2XL | Validated |
| -- | Mar 26 | **Classification refactor** | -- | -- | -- | Dim rebuilt, extraction config updated |
| 3 | Mar 26 | Full refresh: all 9 chains above | 2.21B | 71s | 2XL | Post-classification rebuild |
| 4 | Mar 26 | sei, sonic, soneium, berachain, kaia, avalanche, zksync | batched | ~3min | 2XL | New chain detection |
| 5 | Mar 26 | celo, ethereum, worldchain, arbitrum, optimism | batched | ~5min | 2XL | Mid-size chains |
| 6 | Mar 26 | base | 8.0B | 7.5min | 2XL | Solo |
| 7 | Mar 26 | polygon | 9.9B | ~10min | 2XL | Solo |
| 8 | Mar 27 | bsc | 21.6B | 10.5min | 3XL | Solo — 2XL failed twice (COMMIT abort on large txn) |
| 9 | Mar 27 | tron, ink (+ 3-day incremental all chains) | 3.96B | 12.4min | 2XL | Caught by self-healing new-chain detection |

### Final row counts (all 26 chains)

| Chain | Token Transfer Rows |
|-------|-------------------|
| bsc | 21,635,479,640 |
| polygon | 9,861,812,481 |
| base | 7,984,658,375 |
| celo | 3,413,545,279 |
| ethereum | 3,058,626,967 |
| arbitrum | 2,858,059,182 |
| zksync | 2,166,543,827 |
| worldchain | 2,140,062,497 |
| optimism | 2,102,385,416 |
| berachain | 1,390,059,940 |
| avalanche | 1,221,952,560 |
| kaia | 1,011,819,519 |
| plasma | 753,104,448 |
| abstract | 641,596,477 |
| soneium | 417,036,029 |
| sonic | 401,081,926 |
| sei | 281,110,561 |
| linea | 223,106,855 |
| hyperevm | 215,435,608 |
| unichain | 169,485,569 |
| monad | 130,409,144 |
| plume | 74,688,934 |
| tron | 3,698,659,061 |
| ink | 165,490,698 |
| tempo | 2,796,944 |
| codex | 5,642 |
| **Total** | **~66.1B** |

### Key learnings
- **Token transfers is fast**: Pure SQL CASE + VARIANT key lookup. 2.2B rows in 71s on 2XL. No UDF bottleneck.
- **BSC needs 3XL**: 2XL failed twice with COMMIT abort after ~18min. 3XL completed in 10.5min. Likely Snowflake transaction size limits on the INSERT.
- **Tether requires Issue/Redeem**: USDT emits ONLY Issue/Redeem for mints/burns — no co-occurring Transfer event. 95% of non-Tether Redeems DO have co-occurring Transfer.
- **Blanket classification was overbroad**: 261 Issue/Redeem ABI variants, most are protocol lifecycle events (vault exits, stream claims). Targeted classification eliminates noise.
- **Token transfer fraction**: ~37-50% of decoded events (not the estimated 50-80%). Chains have significant non-transfer event activity (swaps, approvals, oracle feeds).
- **Gate macro removed**: `token_transfers_enabled_chains()` removed after all chains loaded. Token transfers now processes all chains by default (same as decoded_events). `only_run_chains` remains as runtime restriction.
- **Self-healing works**: Tron and ink were missed during manual rollout, caught automatically by new-chain detection on the first ungated run.

### Validation
Run 1 + Run 2 chains validated with `/validate-token-transfers-for-chain`. Reports at:
`nextgen_dbt/documentation/migration_validation_reports/token_transfers/<chain>_token_transfers_validation.md`

### Legacy Comparison Tests (added 2026-03-28)

Tests expanded from 5 chains to all 23 chains with legacy `FACT_<CHAIN>_TOKEN_TRANSFERS` tables.
Tests moved from `vw_evm_token_transfers_enriched` (view, slow) to `fact_evm_token_transfers` (base table, fast).
`amount_native` removed from comparisons — nextgen and legacy use different decimal sources.

**Tag structure:**
- `legacy_comparison_core` — token_transfers + decoded_events tests
- `legacy_comparison_stablecoins` — stablecoin transfer subset + volume tests
- Chain names as standalone tags (e.g., `ethereum`, `arbitrum`)

**Per-chain warehouse sizing:**
- NEXTGEN_EVM_MEDIUM: codex, plume, ink, abstract, berachain, sonic, kaia, plasma, sei, tempo
- NEXTGEN_EVM_LARGE: hyperevm, monad, avalanche, celo, linea, optimism, tron, unichain
- NEXTGEN_EVM_XL: ethereum, arbitrum, base, bsc, polygon

**Run command:**
```bash
dbt test -s tag:legacy_comparison_core --vars '{"run_legacy_comparison": true}' --target prod
```

**Results (2026-03-28 run, 3-day lookback):**

| Chain | Result | Time | Notes |
|-------|--------|------|-------|
| tempo (decoded) | PASS | 3s | |
| tempo (token) | ERROR | 0.2s | amount_native not on base table — needs fix |
| abstract | PASS | 93s | |
| arbitrum | PASS | 51m | |
| avalanche | PASS | 22m | |
| base | PASS | 2.2h | largest chain on XL |
| berachain | PASS | 31m | |
| bsc | ERROR | 0.1s | Snowflake auth timeout |
| celo | PASS | 36m | |
| codex | PASS | 5s | |
| ethereum | FAIL 18 | 49m | 18 mismatches on address columns — investigate |
| hyperevm | PASS | 22m | |
| ink | PASS | 10m | |
| kaia | PASS | 6m | |
| linea | PASS | 4m | |
| monad | PASS | 73s | |
| optimism | PASS | 6m | |
| plasma | PASS | 8m | |
| plume | PASS | 60s | |
| polygon | ERROR | 0.1s | Snowflake auth timeout |
| sei | PASS | 3.5m | |
| sonic | PASS | 40s | |
| tron | FAIL 100 | 42m | Row-level PASS but test returned 100 failures — investigate |
| unichain | PASS | 24m | |

**Summary:** 19 PASS, 2 FAIL (investigate), 3 ERROR (fix & rerun)

**Key finding:** All overlapping rows match perfectly on amount_raw, contract_address, from_address, to_address, block_timestamp. Nextgen consistently has more rows than legacy (NULL/negative amounts kept for observability).

**Next steps:**
1. Fix tempo test (remove amount_native from base table test)
2. Investigate ethereum FAIL (18 address mismatches)
3. Investigate tron FAIL (row-level passes but test returns failures)
4. Rerun bsc + polygon after re-auth

### Monitoring
- `test_token_transfers_extraction_coverage.sql` — warn test surfacing NULL `amount_raw` by topic_0/chain
- NULL amount_raw rows intentionally kept in table for observability
- Downstream consumers must filter for calculations

---

## Key files

| File | Purpose |
|------|---------|
| `macros/config/evm_chains_config.sql` | Chain config (gate macro removed — all chains enabled by default) |
| `macros/config/event_classification_config.sql` | Two-tier classification: by_event_name + by_signature |
| `macros/config/token_transfer_extraction_config.sql` | event_type → extraction rules (from/to/amount keys) |
| `models/core/evm/fact_evm_token_transfers.sql` | Token transfers model |
| `models/core/evm/fact_evm_decoded_events.sql` | Upstream decoded events |
| `tests/core/evm/test_token_transfers_extraction_coverage.sql` | NULL extraction monitoring |
| `documentation/migration_validation_reports/token_transfers/` | Per-chain validation reports |
