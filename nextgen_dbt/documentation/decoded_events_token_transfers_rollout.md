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

## Part 2: Token Transfers Rollout Plan

**Current state:** Only tempo enabled (`token_transfers_enabled_chains()` returns `['tempo']`). 2.74M rows.

**Strategy:** Same pattern as decoded_events — small chains batched, giants solo. Token transfers reads from decoded_events (filtered to `event_category = 'token_transfer'`), so decoded_events row count is the sizing metric. Typical token_transfer fraction is 50-80% of decoded events (tempo is 88% due to simple chain).

### Prerequisites per chain
1. Chain already loaded in decoded_events (all 26 done)
2. Add chain to `token_transfers_enabled_chains()` in `macros/config/evm_chains_config.sql`
3. Run with `only_run_chains` to limit blast radius
4. Validate extraction (from/to/value keys populated, no NULLs)
5. After validation, leave chain in `token_transfers_enabled_chains()` for daily incremental

### Proposed batch sequence

| Run | Chains | Decoded Rows (source size) | Est. Token Transfer Rows | Notes |
|-----|--------|---------------------------|-------------------------|-------|
| -- | **tempo** | 1.5M | 2.74M | **Already done** |
| 1 | codex, plume, unichain, hyperevm, monad | 49K + 142M + 377M + 432M + 484M = **1.4B** | ~900M | Smallest chains, batch together |
| 2 | linea, plasma, abstract | 709M + 857M + 954M = **2.5B** | ~1.7B | Medium chains |
| 3 | sei, sonic, soneium | 926M + 1.0B + 1.1B = **3.0B** | ~1.8B | Medium chains |
| 4 | berachain, kaia | 2.1B + 2.2B = **4.3B** | ~2.5B | |
| 5 | avalanche, zksync | 2.7B + 2.9B = **5.6B** | ~3.5B | |
| 6 | tron | **3.7B** | ~3.7B | Solo — 100% override path, fast |
| 7 | celo | **4.7B** | ~3B | Solo |
| 8 | ethereum | **6.3B** | ~5B | Solo |
| 9 | worldchain | **6.2B** | ~4.5B | Solo |
| 10 | arbitrum | **6.6B** | ~5.5B | Solo |
| 11 | optimism | **6.9B** | ~6B | Solo |
| 12 | base | **21.5B** | ~17B | Solo — large |
| 13 | polygon | **40.1B** | ~32B | Solo — overnight |
| 14 | bsc | **43.3B** | ~35B | Solo — overnight |

**Total estimated:** ~120B token transfer rows across 26 chains.

### Run commands

```bash
cd ~/dbt/nextgen_dbt && source syncenv

# For each batch, update token_transfers_enabled_chains() first, then:

# Batched runs (small/medium chains):
dbt run -s fact_evm_token_transfers \
    --vars '{"only_run_chains": ["codex", "plume", "unichain", "hyperevm", "monad"], "override_warehouse": "NEXTGEN_EVM_2XL"}'

# Solo runs (large chains):
dbt run -s fact_evm_token_transfers \
    --vars '{"only_run_chains": ["ethereum"], "override_warehouse": "NEXTGEN_EVM_2XL"}'
```

### Validation per batch
After each run:
- Check row counts: `SELECT chain, COUNT(*) FROM GOLD.EVM.TOKEN_TRANSFERS GROUP BY chain`
- Check extraction: `SELECT chain, COUNT_IF(from_address IS NULL) as null_from, COUNT_IF(to_address IS NULL) as null_to, COUNT_IF(amount_raw IS NULL) as null_amount FROM GOLD.EVM.TOKEN_TRANSFERS GROUP BY chain`
- Check pricing join: `SELECT chain, COUNT_IF(price_usd IS NOT NULL) as priced, COUNT(*) as total FROM GOLD.EVM.TOKEN_TRANSFERS GROUP BY chain`

### Risk notes
- **ABI key name dependency**: Extraction config hardcodes `decoded_log:"from"`, `decoded_log:"to"`, `decoded_log:"value"`. If the dim picked a non-standard ABI (e.g., `_from` instead of `from`), extraction returns NULL. The deterministic tiebreaker fix (PR #3493) mitigates this. The full fix is per-contract ABI resolution (Issue #3494).
- **Standard Transfer is safe**: ERC-20 Transfer (indexed_topic_count=2) uses artemis source with correct `from, to, value` params.
- **Non-standard events (Issue, Redeem)**: May have inconsistent param names across chains. Monitor NULL rates in extraction after each batch.
- **Tron special case**: 100% override path — decoded_log comes pre-built from `additional_chain_metadata:decoded_event_data`, not from the UDF. Should be fast and reliable.

---

## Key files

| File | Purpose |
|------|---------|
| `macros/config/evm_chains_config.sql` | `token_transfers_enabled_chains()` — add chains here |
| `macros/config/token_transfer_extraction_config.sql` | Key-name-dependent extraction rules |
| `models/core/evm/fact_evm_token_transfers.sql` | Token transfers model |
| `models/core/evm/fact_evm_decoded_events.sql` | Upstream decoded events |
| `documentation/migration_validation_reports/decoded_events/` | Per-chain validation reports |
