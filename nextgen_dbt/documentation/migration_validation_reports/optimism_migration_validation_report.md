# Chain Migration Validation Report: Optimism

## Summary
- **Migration Date:** 2026-02-04
- **Last Validated:** 2026-02-09
- **Validator:** Claude Code
- **Status:** PASS
- **Branch:** nextgen/add-optimism

## Migration Highlights

This migration includes a significant architectural improvement to how genesis stablecoin transfers are handled:

### Key Changes: override_decoded_log Pattern

**Problem Solved:** The previous implementation used a JavaScript UDF to encode stablecoin balances to hex uint256 format, only to decode them later in `fact_evm_decoded_events`. This was unnecessarily complex and wasteful.

**Solution Implemented:**
1. Split the combined genesis file into 4 separate files (one per stablecoin)
2. Added `override_decoded_log` VARIANT column containing pre-computed decoded Transfer event structure
3. Modified `fact_evm_decoded_events` to use IFF (not COALESCE) to bypass UDF calls when `override_decoded_log` is present
4. Updated all chain gold_events files to include `override_decoded_log` for schema compatibility

**Why IFF instead of COALESCE:** COALESCE evaluates ALL arguments; IFF short-circuits and truly bypasses the UDF call when the override is present.

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ✅ | All core models migrated |
| 2. Source Schema | ✅ | Flipside sources verified |
| 3. Bronze Layer | ✅ | Includes override_decoded_log for genesis |
| 4. Silver Layer | ✅ | Unions all 5 event sources (regular + 4 genesis) |
| 5. Gold Layer | ✅ | Passes through override_decoded_log |
| 6. Schema.yml | ✅ | Updated for 4 new genesis models |
| 7. Project Config | ✅ | Chain in dbt_project.yml |
| 8. Chain Seed | ✅ | Optimism in chains_seed.csv |
| 9. Protocol Contracts | ✅ | 14 contracts added; all protocol_codes resolved |
| 10. Compile Check | ✅ | No warnings |
| 11. Schema.yml Updates | ✅ | 3-column override pattern documented |

## Models Changed

### Created - RAW Genesis Files (4 files)
- `raw_optimism_genesis_dai_transfers.sql` - DAI (18 decimals)
- `raw_optimism_genesis_usdce_transfers.sql` - USDC.e (6 decimals)
- `raw_optimism_genesis_usdt_transfers.sql` - USDT (6 decimals)
- `raw_optimism_genesis_susd_transfers.sql` - sUSD (18 decimals)

**Key feature:** Balance stored as clean number (no hex encoding)

### Created - BRONZE Genesis Files (4 files)
- `bronze_optimism_genesis_dai_transfers.sql`
- `bronze_optimism_genesis_usdce_transfers.sql`
- `bronze_optimism_genesis_usdt_transfers.sql`
- `bronze_optimism_genesis_susd_transfers.sql`

**Key feature:** `override_decoded_log` VARIANT containing **flat** pre-computed Transfer structure matching UDF output:
```sql
object_construct(
    'from', '0x0000000000000000000000000000000000000000',
    'to', to_address,
    'value', balance_raw
)
```

**Note:** This flat structure matches the output of `decode_evm_event_log_v5` for Transfer events, enabling seamless downstream processing.


### Modified - Silver Layer
- `silver_optimism_events.sql` - UNION ALL of 5 sources:
  - `bronze_optimism_events`
  - `bronze_optimism_genesis_dai_transfers`
  - `bronze_optimism_genesis_usdce_transfers`
  - `bronze_optimism_genesis_usdt_transfers`
  - `bronze_optimism_genesis_susd_transfers`

### Modified - Gold Layer (10 files)
Added `override_decoded_log` column for schema compatibility:
- `gold_optimism_events.sql` - Passes through actual values
- `gold_ethereum_events.sql` - NULL placeholder
- `gold_avalanche_events.sql` - NULL placeholder
- `gold_bsc_events.sql` - NULL placeholder
- `gold_kaia_events.sql` - NULL placeholder
- `gold_abstract_events.sql` - NULL placeholder
- `gold_plasma_events.sql` - NULL placeholder
- `gold_hyperevm_events.sql` - NULL placeholder
- `gold_worldchain_events.sql` - NULL placeholder

### Modified - Core EVM Layer
- `fact_evm_events.sql` - Added `override_decoded_log` to unified schema
- `fact_evm_decoded_events.sql` - Uses IFF for conditional UDF bypass:
```sql
-- Call UDF only when override is NULL
iff(
    e.override_decoded_log is not null,
    null,
    pc_dbt_db.prod.decode_evm_event_log_v5(e.event_info, e.data, e.topics)
) as _udf_result,

-- Extract decoded_log: prefer override, fallback to UDF
iff(
    e.override_decoded_log is not null,
    e.override_decoded_log,
    _udf_result[0]
) as decoded_log
```

### Deleted
- `raw_optimism_genesis_token_transfers.sql` (old combined file with JS UDF hex encoding)
- `bronze_optimism_genesis_token_transfers.sql` (old combined file)

## Schema.yml Updates
- `raw/schema.yml` - Replaced single combined entry with 4 split entries
- `bronze/schema.yml` - Replaced single combined entry with 4 split entries (includes `override_decoded_log` documentation)

## Genesis Stablecoin Contracts

| Token | Contract Address | Decimals |
|-------|------------------|----------|
| DAI | 0xda10009cbd5d07dd0cecc66161fc93d7c9000da1 | 18 |
| USDC.e | 0x7f5c764cbc14f9669b88837ca1490cca17c31607 | 6 |
| USDT | 0x94b008aa00579c1307b0ef2c499ad98a8ce58e58 | 6 |
| sUSD | 0x8c6f28f2f1a3c87f0f938b96d27520d9751ec8d9 | 18 |

## Architecture Pattern: override_decoded_log

This pattern can be reused for other chains where:
1. We receive pre-decoded event data from upstream
2. We have synthetic events (genesis, backfills) where we know the decoded structure
3. We want to bypass expensive UDF calls for known event types

**Implementation checklist for other chains:**
1. Add `override_decoded_log` VARIANT column to bronze layer
2. Populate with `object_construct()` containing decoded event structure
3. Pass through in silver/gold layers
4. Ensure `fact_evm_decoded_events` IFF logic handles the bypass

## Post-Merge Commands

```bash
# After merging, run from ~/dbt/nextgen_dbt:

# Build Optimism genesis + events pipeline
dbt run -s chains.evm.optimism.flipside.raw.raw_optimism_genesis_* --full-refresh
dbt run -s chains.evm.optimism.flipside.bronze.bronze_optimism_genesis_* --full-refresh
dbt run -s chains.evm.optimism.flipside.silver.silver_optimism_events --full-refresh
dbt run -s chains.evm.optimism.flipside.gold.gold_optimism_events --full-refresh

# Build unified layer
dbt run -s chains.evm.all.fact_evm_events --full-refresh

# Build decoded events (will use override_decoded_log for genesis)
dbt run -s core.evm.fact_evm_decoded_events --full-refresh
```

## Protocol Contracts Validation (2026-02-04)

**Contracts Added (14 total):**
- 10 stablecoins (USDC, DAI, USDC.e, USDT, FRAX, DOLA, crvUSD, S_USD, BUIDL, WTGXX, SBC, USDGLO)
- 1 wrapped token (WETH)
- 1 governance token (OP)
- 1 bridge (Canonical bridge on Ethereum side)

**Protocol Codes Fixed (2026-02-04):**
| Contract | Original | Fixed To |
|----------|----------|----------|
| USDGLO | `glo_dollar` | `usdglo` (existing) |
| WETH | `weth` | `wrapped_eth` (existing) |
| DOLA | `inverse` | Added to protocols_seed.csv |
| SBC | `stable_coin_2` | `brale` (existing - stable_coin_2 was a CoinGecko artifact) |

## 3-Column Override Pattern (Updated 2026-02-09)

The schema files have been updated to use the standardized 3-column override pattern:
- `has_override` (boolean) - **FALSE** for non-override events, **TRUE** for overrides
- `override_event_type` (varchar) - Type of override (e.g., 'genesis_transfer')
- `override_decoded_log` (variant) - Pre-computed decoded event structure

**Key standardizations (2026-02-09):**
1. **Flat JSON structure:** `override_decoded_log` now uses flat keys (`from`, `to`, `value`) matching UDF output, not nested `decoded_flat`
2. **FALSE not NULL:** Non-override events use `FALSE as has_override` (not `NULL`) for consistency across all chains
3. **Documentation:** New `OVERRIDE_DECODED_LOG_STANDARD.md` created in `documentation/overview/`


This pattern is now documented in all 4 schema.yml files (raw, bronze, silver, gold).

## Unmigrated Specialty Models

### Stablecoin Workflow:
- fact_optimism_stablecoin_transfers.sql
- fact_optimism_stablecoin_contracts.sql
- fact_optimism_stablecoin_balances.sql
- fact_optimism_stablecoin_metrics_*.sql

### Bridge Workflow:
- fact_optimism_bridge_transfers.sql
- fact_optimism_bridge_flows.sql
- fact_optimism_l1_bridge_transfers.sql
- fact_optimism_l2_bridge_transfers.sql

### P2P/Token Models:
- fact_optimism_p2p_stablecoin_transfers.sql
- fact_optimism_p2p_token_transfers.sql
- fact_optimism_token_transfers.sql
- fact_optimism_labeled_transfers.sql

## Notes

1. **Genesis timestamp:** 2021-11-11 00:00:00 (before first real block at 21:16:39)
2. **Genesis events are only loaded on `--full-refresh`** - they use `{% if not is_incremental() %}` guards in silver layer
3. **IFF vs COALESCE is critical** - COALESCE evaluates all arguments, IFF short-circuits
4. **Schema compatibility** - All chains now have `has_override` (FALSE for most, TRUE for Optimism genesis)
5. **RAW layer simplified** - Genesis RAW files now only extract 2 columns (`balance_raw`, `to_address`) - all transformations in Bronze
6. **Flat JSON standard** - `override_decoded_log` uses flat keys matching UDF output (see `OVERRIDE_DECODED_LOG_STANDARD.md`)

---

## ⚠️ FLAG: Missing Protocol Codes (Pre-Existing Issue)

**Discovered during validation:** 40 protocol_codes in `protocol_contracts_seed.csv` do not exist in `protocols_seed.csv`. This is a **pre-existing data quality issue** across multiple chains, not specific to the Optimism migration.

**Impact:** These contracts will fail FK lookups to the protocols dimension table.

**Missing protocol_codes (40 total):**
```
anchored_coins    angle             bilira            blast
brla              falcon_finance    felix             fidelity
first_digital     flexusd           fx_protocol       gemini
global_dollar     gyen              hashnote          hyperevm
level             liquity           lista_dao         mento
monad             mony              noon              ondo
paxos             puso              resolv            rupiah_token
societe_generale  stakestone        syrup_finance     tron_dao
usda              usdai             usdtb             usdx_money
wbnb              web3_dollar       wlfi              xsgd
```

**Recommendation:** Create a dedicated cleanup PR to:
1. Research each missing protocol
2. Add entries to `protocols_seed.csv` with proper metadata
3. Run `dbt seed --select protocols_seed` and rebuild dimension

**Note:** All **Optimism-specific** protocol codes have been verified and resolved as part of this migration.
