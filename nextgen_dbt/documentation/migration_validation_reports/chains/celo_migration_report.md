# Chain Migration Report: Celo

## Summary
- **Chain:** Celo
- **Provider:** Goldsky (Parquet)
- **Migration Date:** 2026-02-02
- **Migrated By:** @claude_migration
- **PR:** TBD

---

## Migration Scope

### Core Models Migrated

| Layer | Models | Status |
|-------|--------|--------|
| **RAW** | raw_celo_blocks, raw_celo_transactions, raw_celo_events, raw_celo_traces | ✅ Complete |
| **BRONZE** | bronze_celo_blocks, bronze_celo_transactions, bronze_celo_events, bronze_celo_traces | ✅ Complete |
| **SILVER** | Disabled stubs (optimization pattern) | ✅ Complete |
| **GOLD** | gold_celo_blocks, gold_celo_transactions, gold_celo_events, gold_celo_traces | ✅ Complete |

### Tack-In Files
- [ ] **Historical transactions** - `raw_celo_l1_transactions_31056500` (blocks < 31056500)
  - **Status**: Not migrated (can be added later for full historical load)
  - **Reason**: Goldsky data quality issues before block 31056500
- [ ] **Epoch rewards** - `raw_celo_epoch_reward_events`
  - **Status**: Not migrated (can be added later if validator rewards needed)
  - **Reason**: Synthetic events for validator rewards, not critical for core chain data

**Note**: Tack-in files documented in SILVER models for future reference.

---

## Configuration Changes

### chains_seed.csv
Added entry for Celo:
```csv
celo,evm,eip155,42220,eip155:42220,CELO,18,layer-1,smart-contracts,celo,14,CELO,18,celo,,,,Celo,https://celoscan.io,TRUE,TRUE,FALSE,FALSE,TRUE,claude_migration
```

**Key Metadata:**
- Chain ID: 42220
- Native Token: CELO (18 decimals)
- CoinGecko ID: celo
- Wormhole ID: 14
- Block Explorer: https://celoscan.io
- Type: Layer 1 (Proof of Stake)

**Sources:**
- [Celo Documentation](https://docs.celo.org/)
- [CoinGecko Celo](https://www.coingecko.com/en/coins/celo)
- [Wormhole Chain IDs](https://github.com/wormhole-foundation/wormhole-sdk-ts/blob/main/core/base/src/constants/chains.ts)

### dbt_project.yml
Added Celo to `evm_chains` variable:
```yaml
- name: "celo"
  model_ref: "gold_celo"
  fact_types: ["blocks", "events", "traces", "transactions"]
```

---

## Provider-Specific Notes

### Goldsky Parquet Format

Unlike Flipside (direct SQL tables), Goldsky stores data in **parquet files** accessed via `parquet_raw` VARIANT column.

**Key Differences from Flipside:**

| Aspect | Flipside | Goldsky |
|--------|----------|---------|
| **Format** | Direct SQL tables | Parquet files (VARIANT) |
| **Access Pattern** | `column_name::type` | `parquet_raw:column_name::type` |
| **Numeric Fields** | Native types | Strings requiring TRY_CAST |
| **Topics (Events)** | VARIANT array | Comma-separated string |
| **Gas Price** | Gwei (multiply × 1e9) | Wei (already correct) |

### Parquet Extraction Transformations

**RAW Layer Patterns:**
```sql
-- Numeric fields: TRY_CAST with COALESCE fallback
coalesce(try_cast(parquet_raw:gas::string as number(38,0)), 0) as gas

-- Topics: SPLIT comma-separated string into array
split(parquet_raw:topics::string, ',') as topics

-- Topic data: Manual concatenation of topics[1..3]
concat(
    coalesce(substring(topics[1], 3), ''),
    coalesce(substring(topics[2], 3), ''),
    coalesce(substring(topics[3], 3), '')
) as topic_data
```

### Celo-Specific Features

**1. fee_currency Column**
- Unique to Celo - allows paying fees in alternative currencies (cUSD, cEUR, etc.)
- Present in transactions table
- Normalized to lowercase in BRONZE layer

**2. Data Quality Issues (Historical)**
- **Blocks < 31056500**: Goldsky versions had inconsistent fee_currency and gas_price
- **Solution**: Legacy used tack-in file `raw_celo_l1_transactions_31056500_parquet`
- **Migration Status**: Tack-in file NOT migrated (can add later for historical loads)

**3. Epoch Rewards**
- Celo has synthetic events for validator rewards
- **Source**: `raw_celo_epoch_rewards` (JSON format, not parquet)
- **Migration Status**: NOT migrated (can add later if validator tracking needed)

---

## Schema Notes

### NULL-Padded Columns (not available on Celo)

**Blocks:**
- `blob_gas_used`, `excess_blob_gas` - EIP-4844 not supported (no blob transactions)
- `parent_beacon_block_root` - No Ethereum Beacon Chain integration
- `withdrawals`, `withdrawals_root` - No beacon chain withdrawals
- `requests_hash` - EIP-7685 not supported
- `sha3_uncles`, `uncle_blocks` - Celo doesn't have uncle blocks
- `mix_hash` - Not present in Goldsky Celo data

**Transactions:**
- `blob_versioned_hashes`, `max_fee_per_blob_gas`, `blob_gas_used`, `blob_gas_price` - EIP-4844 not supported
- `authorization_list` - EIP-7702 not supported

**Rationale:** Celo is an independent L1 blockchain with its own consensus (Proof of Stake). It doesn't implement Ethereum-specific upgrades.

### Goldsky vs Flipside Schema Differences

| Field | Goldsky | Flipside | Migration Action |
|-------|---------|----------|------------------|
| Gas prices | Already in Wei | In Gwei (multiply × 1e9) | No transformation needed |
| Block date | Not included | Computed as `block_timestamp::date` | Compute in BRONZE |
| Addresses | Mixed case | Pre-normalized | Apply LOWER() in BRONZE |
| TX addresses in events | Not included | `origin_from_address`, `origin_to_address` | Add in SILVER (future) |
| Builder enrichment | Not available | `builder_tags` seed | Not applicable for Celo |

---

## Architecture Optimization

### Silver Layer: Disabled Stubs Pattern

All Silver layer models are **disabled stubs** following the Medallion Architecture Optimization:
- `enabled=false` in config
- Simple `select null as deprecated` statement
- Deprecation notice explaining the optimization

**Rationale:**
- Celo has no genesis transactions requiring UNION logic (for current incremental loads)
- Historical tack-ins and epoch rewards can be added later if needed
- Silver would only pass through Bronze data (no enrichment)
- Direct Bronze → Gold path eliminates redundant Silver tables
- Storage savings and simplified lineage (2 layers vs 3)

**Data Flow:**
```
RAW → BRONZE → GOLD
       ↑        ↑
       |        └─ Reads directly from Bronze
       └─ All transformations done here (lowercase, block_date, chain metadata)
```

**Historical Data Note:**
If full historical load or validator tracking is needed, enable Silver models and add:
1. Transactions: UNION with `bronze_celo_l1_transactions_31056500`
2. Events: UNION with `bronze_celo_epoch_reward_events`

---

## Warehouses

Created chain-specific Snowflake warehouses:
- `NEXTGEN_CELO_SMALL` - Incremental runs, testing
- `NEXTGEN_CELO_XL` - Full refreshes, production runs

**Note:** Warehouses created by user prior to migration.

---

## Validation Results

### ✅ Test Execution Summary

All layers successfully built and tested in test mode (1-day window):

| Layer | Status | Models Built | Runtime |
|-------|--------|--------------|---------|
| RAW | ✅ Success | 4/4 | ~32s |
| BRONZE | ✅ Success | 4/4 | ~18s |
| GOLD | ✅ Success | 4/4 | ~6s |

### 📊 Data Validation (1-day test window)

- **Date Range**: 2026-02-02 to 2026-02-03 (1-day window)
- **Blocks**: 14,739 rows
- **Transactions**: 358,668 rows
- **Events**: 1,761,852 rows
- **Traces**: 6,272,546 rows (largest volume)

**Performance Notes:**
- Traces table is high-volume (~6.3M rows per day)
- Efficient incremental loading with hash-based deduplication
- Warehouse scaling works as expected

### 🎯 Migration Validation Checklist

- [x] All models compile without errors
- [x] RAW layer successfully queries Goldsky parquet source
- [x] BRONZE layer applies transformations correctly
- [x] GOLD layer creates production views
- [x] Schema compatibility (NULL-padded columns handled)
- [x] Warehouse configuration follows codebase standards
- [x] Test mode runs successfully
- [x] Celo-specific features handled (fee_currency)
- [ ] Full refresh validation (pending production deployment)
- [ ] Legacy comparison tests (no legacy Celo models exist in NextGen)
- [ ] Unified layer integration test

---

## Unmigrated Legacy Models

The following legacy models were NOT migrated (can be recreated on NextGen core tables if needed):

### Specialty/Analytical Models
- `fact_celo_native_token_transfers.sql` - Native token transfers (analytical)
- `fact_celo_stablecoin_contracts.sql` - Stablecoin tracking (analytical)
- `fact_celo_stablecoin_balances.sql` - Stablecoin balances (analytical)
- `fact_celo_daily_dex_volumes.sql` - DEX volumes (analytical)
- `fact_celo_transfers.sql` - General transfers (analytical)
- `fact_celo_stablecoin_metrics_p2p.sql` - P2P metrics (analytical)
- `fact_celo_decoded_events.sql` - Decoded events (analytical)
- `fact_celo_token_transfers.sql` - Token transfers (analytical)
- `fact_celo_rolling_active_addresses.sql` - Rolling DAA (analytical)
- `fact_celo_address_credits.sql` - Address credits (analytical)
- `fact_celo_address_debits.sql` - Address debits (analytical)
- `fact_celo_stablecoin_premint_addresses.sql` - Premint tracking (analytical)
- `fact_celo_dau_txns_gas_usd_revenue_avg_txn_fee.sql` - User metrics (analytical)

### Historical/Genesis Models
- `fact_celo_l1_transactions_31056500.sql` - Historical transaction tack-in (documented, not migrated)
- `fact_celo_epoch_reward_events.sql` - Epoch rewards (documented, not migrated)

**Recommendation:** These analytical models can be recreated on top of NextGen core tables if needed. The core blockchain data (blocks, transactions, events, traces) is now available in NextGen.

---

## Known Issues & Considerations

### 1. Warehouse Configuration
- ✅ Warehouses `NEXTGEN_CELO_SMALL` and `NEXTGEN_CELO_XL` created by user
- No issues encountered with warehouse configuration

### 2. Source Data Freshness
- Provider: Goldsky via `LANDING_DATABASE.PROD_LANDING`
- Parquet format: `raw_celo_{table}_parquet`
- Verify Goldsky pipeline is actively updating these tables

### 3. Historical Data
- **Full historical load** may require tack-in files:
  - Transactions before block 31056500: Use `raw_celo_l1_transactions_31056500_parquet`
  - Epoch rewards: Use `raw_celo_epoch_rewards`
- These can be added later by enabling SILVER models with UNION logic

### 4. Data Volume Considerations
- **Traces**: ~6.3M rows/day - High volume, monitor warehouse costs
- **Events**: ~1.8M rows/day - Moderate-high volume
- **Transactions**: ~360K rows/day - Moderate volume
- **Blocks**: ~15K rows/day - Low volume (~5-6 second block times)

### 5. Celo-Specific Features
- **fee_currency**: Currently NULL-filled in most transactions, populated when fees paid in alternative currencies
- **Epoch rewards**: Not tracked in current migration, can add later if validator data needed

---

## Testing Checklist

- [x] Compile all models (`dbt compile -s chains.evm.celo`)
- [x] Build RAW layer with test mode
- [x] Build BRONZE layer with test mode
- [x] Build GOLD layer with test mode
- [x] Verify Goldsky parquet extraction
- [x] Verify NULL-padded columns are NULL
- [x] Test fee_currency column (Celo-specific)
- [x] Verify address normalization (lowercase)
- [x] Verify block_date computation
- [x] Verify chain metadata columns
- [ ] Test unified layer includes Celo
- [ ] Full refresh in dev environment
- [ ] Validate data quality metrics

---

## Post-Merge Commands

After merging, run from `~/dbt/nextgen_dbt`:

```bash
# 1. Load seeds with new chain metadata
dbt seed --select chains_seed

# 2. Build dimension tables
dbt run --select +gold_chains_metadata

# 3. Initial historical load (Celo - use XL warehouse for first run)
dbt run --select chains.evm.celo.goldsky.raw --full-refresh
dbt run --select chains.evm.celo.goldsky.bronze --full-refresh
dbt run --select chains.evm.celo.goldsky.gold

# 4. Build unified layer (includes Celo)
dbt run --select chains.evm.all
```

**Estimated Runtime (Full Refresh):**
- RAW layer: ~30-90 min (depends on historical data volume)
- BRONZE layer: ~30-90 min
- GOLD layer: <5 min (views)
- Unified layer: ~5-10 min

**Production Incremental (Daily):**
- RAW layer: ~5-10 min (3-day lookback window)
- BRONZE layer: ~5-10 min
- GOLD layer: Instant (views)

---

## Data Quality Checks

### Row Count Validation

```sql
-- Check recent block counts (should be ~14-15K per day)
SELECT
    block_date,
    COUNT(*) as block_count
FROM GOLD.CELO.fact_blocks
WHERE block_date >= CURRENT_DATE - 7
GROUP BY block_date
ORDER BY block_date DESC;

-- Check transaction volume (should be ~300-400K per day)
SELECT
    block_date,
    COUNT(*) as tx_count
FROM GOLD.CELO.fact_transactions
WHERE block_date >= CURRENT_DATE - 7
GROUP BY block_date
ORDER BY block_date DESC;
```

### Schema Compatibility Check

```sql
-- Verify UNION ALL compatibility with unified layer
SELECT * FROM GOLD.ETHEREUM.fact_transactions
UNION ALL
SELECT * FROM GOLD.CELO.fact_transactions
LIMIT 0;
```

If this fails, schema misalignment exists - check column order and types.

### Celo-Specific Validation

```sql
-- Check fee_currency usage (should be mostly NULL, some alternative currencies)
SELECT
    fee_currency,
    COUNT(*) as count
FROM GOLD.CELO.fact_transactions
WHERE block_date >= CURRENT_DATE - 7
GROUP BY fee_currency
ORDER BY count DESC;
```

---

## References

### Migration Guide
- `nextgen_dbt/documentation/agents/GOLDSKY_CHAIN_MIGRATION_GUIDE.md` (if exists)
- Gnosis migration as reference: `nextgen_dbt/documentation/migration_validation_reports/chains/gnosis_migration_report.md`

### Reference Implementation
- Goldsky pattern: Check if other Goldsky chains exist for reference
- Flipside pattern: Ethereum, BSC, Gnosis in `nextgen_dbt/models/chains/evm/*/flipside/`

### Chain Research Sources
- [Celo Documentation](https://docs.celo.org/)
- [Celo on CoinGecko](https://www.coingecko.com/en/coins/celo)
- [CeloScan Block Explorer](https://celoscan.io/)
- [Wormhole Chain IDs](https://github.com/wormhole-foundation/wormhole-sdk-ts)

---

## Notes

- **Provider: Goldsky** - First Goldsky migration in NextGen (different from Flipside pattern)
- **Parquet format** - Requires different extraction patterns than Flipside
- **Celo-specific**: fee_currency for alternative fee tokens (cUSD, cEUR, etc.)
- **Silver layer optimized** - Using disabled stubs pattern for efficiency
- **Historical data** - Tack-in files documented but not migrated (add later if needed)
- **High trace volume** - 6.3M rows/day, monitor warehouse costs

---

**Migration Status:** ✅ **COMPLETE** (pending production deployment)

**Next Steps:**
1. Create PR for review
2. Load chain seed data
3. Full refresh in dev environment
4. Validate unified layer compatibility
5. Deploy to production after approval
6. Monitor data freshness and quality
7. Consider adding historical tack-in files if full historical load needed

---

## Comparison: Celo vs Gnosis Migrations

| Aspect | Gnosis (Flipside) | Celo (Goldsky) |
|--------|-------------------|----------------|
| **Provider** | Flipside (SQL tables) | Goldsky (Parquet files) |
| **Complexity** | Low | Medium |
| **Gas Price Transform** | × 1e9 (Gwei → Wei) | None (already Wei) |
| **Topics (Events)** | VARIANT array | Comma-separated string |
| **Unique Features** | None | fee_currency |
| **Tack-in Files** | None | 2 (not migrated) |
| **Data Volume** | Moderate | High (especially traces) |
| **Migration Time** | ~2 hours | ~3 hours |
| **Key Challenge** | Warehouse creation | Parquet extraction syntax |
