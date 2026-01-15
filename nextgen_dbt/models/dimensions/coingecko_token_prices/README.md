# Dim CoinGecko Prices Flow

## Overview

This dimension provides unified CoinGecko pricing data across all chains. It works in conjunction with `dim_chain_contract_addresses` to map prices to specific chain/contract_address combinations.

**Key Separation of Concerns:**
- **`dim_daily_token_prices` (Bronze/Silver)**: Handles pricing data (by `coingecko_id` and `date`)
- **`dim_chain_contract_addresses`**: Handles token metadata (chain, contract_address, symbol, decimals)
- **`silver_coingecko_token_unified`**: Unified pricing by `coingecko_id` only (before chain expansion)
- **`silver_coingecko_token_unified_by_chain`**: Expands unified pricing by chain
- **`dim_daily_chain_token_prices` (Gold)**: Final deduplicated pricing table by `(date, chain, contract_address)`
- **`dim_daily_token_prices_by_id` (Gold)**: Final pricing table by `(coingecko_id, date)` for simple lookups

## Layer Responsibilities

**Raw**  
- **Performance optimization**: Materialized as incremental tables (not views) for large JSON sources (280GB-500GB).
  - Parses JSON once and materializes the result to avoid re-parsing on every query
  - Only processes new `extraction_date` values for efficiency
  - Bronze layer queries pre-parsed tables instead of parsing JSON repeatedly
- **⚠️ Protected from full refresh**: RAW models use `full_refresh=var("allow_full_refresh_dimensions", false)` in config to prevent accidental full refresh during testing. The CoinGecko upstream would be the rate-limiting step. To allow full refresh, use `--vars '{"allow_full_refresh_dimensions": true}'` or exclude with `--exclude "tag:protect_from_full_refresh"`.
- Lightweight wrappers over source data (`raw_coingecko_token_data`, `raw_coingecko_token_historical_circulating_supply`, `raw_coingecko_metrics_snapshots`).  
- No business logic; just JSON parsing and flattening. All data is exposed as an audit trail.

**Bronze**  
- **Historical (`bronze_coingecko_token_*`)**: Parse JSON from sources, extract prices/market_caps/volumes/circulating_supply. Handle row_number() deduplication (take oldest value per date). Incremental tables keyed on `(coingecko_id, date)` to preserve all historical data. Filter out problematic tokens (e.g., 'x0' with invalid supply). Only processes latest `extraction_date` from RAW, but preserves all historical dates in Bronze.
- **Combined (`bronze_coingecko_token_combined`)**: Joins all bronze time-series tables (prices, market_caps, volumes, circulating_supply) on `(coingecko_id, date)`. Applies business logic filters. Incremental table with 3-day lookback for reprocessing recent dates.
- **Date Adjusted (`bronze_coingecko_token_date_adjusted`)**: Applies date adjustment logic using LEFT JOIN (EXACT REPLICATION of legacy). Shifts prices forward by one day to match user expectations. Excludes yesterday and today during incremental runs (those dates handled by latest snapshot in Silver).
- **Latest Snapshot Filtered (`bronze_coingecko_latest_metric_snapshot`)**: Filter and pass through latest snapshot data from raw. Applies date filtering (strict `>` to match legacy exactly) and data quality filters. Incremental table keyed on `(coingecko_id, extraction_date)`. Note: This is a point-in-time snapshot table where each extraction represents the current state of all tokens at the time of extraction.
- **Latest Snapshot Deduplicated (`bronze_coingecko_metric_snapshot_deduplicated`)**: Deduplicate latest snapshot data from bronze. Handles grouping by `coingecko_id` and applying aggregation functions (AVG for numeric fields, MAX for categorical fields) to handle duplicate tokens in a single extraction. This is business logic (data quality fix) and belongs in Bronze per layer rules. Incremental table keyed on `(coingecko_id, date)`.
- **Metadata**: All bronze models include standardized metadata columns: `extraction_date`, `coingecko_timestamp_ms` (unified from both historical and latest snapshot data), `source_system`, `source_table`, `row_created_at`, `row_updated_at`.
- **Note:** Works only with `coingecko_id` - no chain/contract_address information at this layer.

**Silver**  
- **Unified (`silver_coingecko_token_unified`)**: 
  - Combines historical + latest snapshot pricing (by `coingecko_id` only)
  - Historical prices come from `bronze_coingecko_token_date_adjusted` (dates < yesterday)
  - Latest snapshot prices come from `bronze_coingecko_metric_snapshot_deduplicated` (yesterday + today)
  - Uses UNION (not UNION ALL) to match legacy deduplication behavior, then max(price) for safety
  - Keyed by `(coingecko_id, date)` - no chain information at this stage
  - Metadata: Propagates standardized metadata columns with fresh `row_created_at` timestamps
- **Unified by Chain (`silver_coingecko_token_unified_by_chain`)**: 
  - Joins unified pricing to `dim_chain_contract_addresses` to expand pricing by chain
  - Why? Same token can exist on multiple chains with different contract_addresses/decimals/symbols
  - Result: One row per `(coingecko_id, chain, date)` with same price but chain-specific metadata
  - Incremental table keyed on `(coingecko_id, chain, date)`
  - Metadata: Propagates metadata from unified pricing with fresh `row_created_at` timestamps
  - **Note**: This is where chain context is added - enables bulk operations across all chains

**Gold**  
- **`dim_daily_chain_token_prices`**: Final deduplicated pricing table keyed by `(date, chain, contract_address)`. 
  - Selects from `silver_coingecko_token_unified_by_chain` (which already has chain context)
  - Deduplicates to ensure one row per `(date, chain, contract_address)` using max() aggregations
  - Materialized as incremental with `unique_key=["date", "chain", "contract_address"]` and 3-day lookback
  - Used by processed layer for token and native transfer pricing
  - Metadata: Propagates metadata from upstream with fresh `row_updated_at_gold` timestamps
  - **Join Pattern for downstream**: `dim_daily_chain_token_prices.date = transfer_date AND dim_daily_chain_token_prices.chain = transfer_chain AND dim_daily_chain_token_prices.contract_address = transfer_contract_address`
- **`dim_daily_token_prices_by_id`**: Final pricing table keyed by `(coingecko_id, date)` for simple lookups.
  - Selects from `silver_coingecko_token_unified` (before chain expansion)
  - Simple pass-through for coingecko_id-level lookups when chain context isn't needed
  - Replaces `get_coingecko_price_with_latest(coingecko_id)` macro calls
  - Metadata: Propagates metadata from upstream with fresh `row_updated_at_gold` timestamps

## Workflow

1. CoinGecko data arrives in landing zone (`PROD_LANDING.raw_coingecko_token_data`, etc.).
2. Run `dbt run --select "dimensions.coingecko_token_prices.*"` (builds raw views → bronze → silver → gold).
3. Processed models (`fact_token_transfers`, `fact_native_transfers`) automatically use latest pricing.

**Initial setup / full rebuild:**
```bash
cd nextgen_dbt
source ../venv/bin/activate
# Note: RAW layer is protected from full refresh - use allow_full_refresh_dimensions variable
DBT_PROFILES_DIR=.. dbt run --full-refresh --select "dimensions.coingecko_token_prices.*" --vars '{"allow_full_refresh_dimensions": true}'
DBT_PROFILES_DIR=.. dbt test --select "dimensions.coingecko_token_prices.*"
```

**⚠️ RAW Layer Protection:**
The RAW layer models are protected from accidental full refresh to prevent expensive JSON parsing operations (280GB-500GB of JSON). The CoinGecko upstream would be the rate-limiting step.

**How Protection Works:**
Protected RAW models use `full_refresh=var("allow_full_refresh_dimensions", false)` in their config. This prevents dbt from dropping the table when `--full-refresh` is used, unless you explicitly set the variable to `true`. The `incremental_strategy="merge"` and `unique_key` handle data deduplication correctly.

**To allow full refresh of RAW models (explicit override):**
```bash
# Explicitly allow full refresh with variable
dbt run --select "dimensions.coingecko_token_prices.raw.*" --full-refresh --vars '{"allow_full_refresh_dimensions": true}'
```

**To exclude RAW models from full refresh (recommended for testing):**
```bash
# Full refresh core.* but exclude protected RAW models
dbt run --select "core.*+" --exclude "tag:protect_from_full_refresh" --full-refresh
```

**Normal incremental runs (no protection needed):**
```bash
# Incremental runs work normally - no variable needed
dbt run --select "dimensions.coingecko_token_prices.*"
```

**Note:** When `--full-refresh` is used without `allow_full_refresh_dimensions=true`, the protected models will run incrementally (table is not dropped). This prevents expensive JSON parsing while still allowing the pipeline to run successfully.

**Selecting specific layers:**

dbt uses **dot notation** (not slashes) for selectors. Use the following patterns:

```bash
# Run all layers (raw → bronze → silver → gold)
dbt run --select "dimensions.coingecko_token_prices.*"

# Run only RAW layer
dbt run --select "dimensions.coingecko_token_prices.raw.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_prices/raw"

# Run only BRONZE layer
dbt run --select "dimensions.coingecko_token_prices.bronze.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_prices/bronze"

# Run only SILVER layer
dbt run --select "dimensions.coingecko_token_prices.silver.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_prices/silver"

# Run only GOLD layer
dbt run --select "dimensions.coingecko_token_prices.gold.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_prices/gold"

# Run specific model by name pattern
dbt run --select "raw_coingecko_token_prices"
dbt run --select "dim_daily_chain_token_prices"

# Run with dependencies (upstream models)
dbt run --select "dimensions.coingecko_token_prices.gold.*+"  # + includes dependencies

# Run with dependents (downstream models)
dbt run --select "dimensions.coingecko_token_prices.raw.*+"  # + includes dependents
```

**Common patterns:**
- `"dimensions.coingecko_token_prices.*"` - All layers (dot notation)
- `"path:dimensions/coingecko_token_prices/raw"` - RAW layer only (path selector)
- `"raw_coingecko_token_*"` - All raw models matching pattern (wildcard)

**Key points:**  
- Bronze captures all historical pricing data and handles all business logic (deduplication, date adjustment); incremental merges on `(coingecko_id, date)`. Only processes latest `extraction_date` from RAW, but preserves all historical dates in Bronze.
- Silver combines historical + latest snapshot sources using UNION (matches legacy), then joins to `dim_chain_contract_addresses` to expand by chain. All metadata columns are standardized and flow through with fresh timestamps.
- Gold deduplicates to ensure clean output for downstream consumption. Uses 3-day lookback for reprocessing recent dates.
- **Critical**: Same `coingecko_id` can exist on multiple chains - price is identical, but contract_address/decimals/symbol differ per chain.  
- **Metadata**: All layers include standardized metadata columns (`extraction_date`, `coingecko_timestamp_ms`, `source_system`, `source_table`, `row_created_at`, `row_updated_at`) for debugging and lineage tracking. `coingecko_timestamp_ms` is unified from both historical time-series data and latest snapshot data (converted from `last_updated`).
- Avoid `--full-refresh` on bronze/silver unless restoring (bronze holds all historical data).

## Relationship with `dim_chain_contract_addresses`

The pricing flow is intentionally separated from the token mapping:

1. **`dim_daily_token_prices` (Bronze)**:
   - Handles pricing data by `coingecko_id` and `date`
   - No knowledge of chains or contract addresses
   - Focus: Price extraction, date adjustment, deduplication

2. **`dim_chain_contract_addresses`**:
   - Maps `coingecko_token_id` → `(chain, contract_address, symbol, decimals)`
   - Handles chain name normalization, address normalization, seed data
   - Focus: Token metadata and chain mappings

3. **`silver_coingecko_token_unified`**:
   - Combines historical + latest snapshot pricing (by `coingecko_id` only)
   - No chain context yet - just unified pricing per token

4. **`silver_coingecko_token_unified_by_chain`**:
   - Joins unified pricing to `dim_chain_contract_addresses` to expand by chain
   - Creates one row per `(coingecko_id, chain, date)` with chain-specific metadata
   - Same price for all chains (CoinGecko doesn't price by chain), but correct contract_address/decimals/symbol per chain

5. **`dim_daily_chain_token_prices` (Gold)**:
   - Final deduplicated pricing table keyed by `(date, chain, contract_address)`
   - Used by processed layer for token and native transfer pricing

6. **`dim_daily_token_prices_by_id` (Gold)**:
   - Final pricing table keyed by `(coingecko_id, date)`
   - Used for simple coingecko_id-level lookups when chain context isn't needed

**Why this separation?**
- ✅ Single source of truth for token metadata (one token can exist on multiple chains)
- ✅ Pricing data is independent of chain mappings (prices are per token, not per chain)
- ✅ Easier to maintain and update each dimension independently
- ✅ Follows the same pattern as legacy, but with better layering
- ✅ **Critical**: Enables bulk operations across all chains - processed layer can join on `(chain, contract_address)` directly

---

## Naming Convention: `dim_` vs `fact_`

**Decision: Use `dim_` prefix**

**Rationale:**
- ✅ **Reference data**: Prices are used as lookup/reference data, not transactional facts
- ✅ **Join pattern**: Other tables join TO pricing for enrichment (dimension pattern)
- ✅ **Consistency**: Aligns with `dim_daily_token_prices` naming convention
- ✅ **Semantic clarity**: "Dimension" better describes reference/lookup tables

**Legacy used `fact_` because:**
- Historical convention (prices change daily, so treated as "facts")
- But semantically, it's reference data used for enrichment

**NextGen uses `dim_` because:**
- Clearer semantic meaning (dimension = reference/lookup)
- Better aligns with data modeling best practices
- Consistent with other dimensions (`dim_applications`, `dim_chain_contract_addresses`)

---

## Migration from Legacy

**Legacy Flow:**
- `fact_coingecko_token` → `fact_coingecko_token_date_adjusted` → `fact_coingecko_token_date_adjusted_gold`
- `fact_coingecko_token_date_adjusted_gold` joined to `dim_coingecko_token_map` to get chain/contract_address

**NextGen Flow:**
- `bronze_coingecko_token` → `silver_coingecko_token_unified` → `silver_coingecko_token_unified_by_chain` → `dim_daily_chain_token_prices`
- `silver_coingecko_token_unified_by_chain` joins to `dim_chain_contract_addresses` (replaces `dim_coingecko_token_map`)

**Migration Status:**
- ✅ Historical pricing flow migrated (bronze → silver → gold)
- ✅ Latest snapshot pricing flow migrated (raw → bronze → silver → gold)
- ✅ Silver layer joins to `dim_chain_contract_addresses` to expand pricing by chain
- ✅ Gold layer uses `dim_chain_contract_addresses` instead of legacy `dim_coingecko_token_map`
- ✅ Chain context added in Silver (enables bulk operations across all chains)
- ⏳ Legacy tables still exist for backward compatibility
- ⏳ Macros need to be updated to use `dim_daily_chain_token_prices` with `(chain, contract_address)` joins

**Key Changes:**
- **Separation of concerns**: Token mapping (`dim_chain_contract_addresses`) is now separate from pricing (`dim_daily_token_prices`)
- **Better layering**: RAW → BRONZE → SILVER → GOLD with clear responsibilities
- **Chain expansion in Silver**: Pricing is expanded by chain in Silver layer (not Gold), enabling bulk operations
- **Incremental processing**: All layers use incremental materialization for efficiency with date-based lookback windows
- **Database routing**: NextGen models route to `RAW.DIMENSIONS`, `BRONZE.DIMENSIONS`, `SILVER.DIMENSIONS`, `GOLD.DIMENSIONS` instead of `pc_dbt_db.prod`
- **Table-based pricing**: `dim_daily_chain_token_prices` replaces `get_coingecko_price_with_latest()` macro - enables simple joins on `(chain, contract_address)` instead of macro calls
- **Multi-chain support**: Handles tokens that exist on multiple chains (same price, different contract_address/decimals/symbol per chain)
- **Exact legacy replication**: Date adjustment uses LEFT JOIN (not LEAD()), extraction_date filtering uses strict `>` (not `>=`), and UNION (not UNION ALL) for deduplication - all match legacy behavior exactly
- **Standardized metadata**: All layers include standardized metadata columns (`extraction_date`, `coingecko_timestamp_ms`, `source_system`, `source_table`, `row_created_at`, `row_updated_at`) for debugging and lineage tracking
- **Unified timestamps**: `coingecko_timestamp_ms` is unified from both historical time-series data (timestamp_ms) and latest snapshot data (converted from last_updated using `date_part('epoch_millisecond', last_updated)`)

## Replacing `get_coingecko_price_with_latest()` Macro

The `dim_daily_chain_token_prices` table replaces the `get_coingecko_price_with_latest(chain)` and `get_coingecko_prices_on_chains(chains)` macros.

**Before (using macro with chain filter):**
```sql
with prices as ({{ get_multiple_coingecko_price_with_latest("ethereum") }})
select
    ...
    coalesce(amount * price, 0) as amount_usd
from transfers t1
left join prices 
    on prices.contract_address = lower(t1.token_address)
    and prices.date = t1.block_timestamp::date
```

**After (using table with chain + contract_address):**
```sql
select
    ...
    coalesce(amount * p.price, 0) as amount_usd
from transfers t1
left join {{ ref("dim_daily_chain_token_prices") }} p
    on p.chain = 'ethereum'
    and lower(p.contract_address) = lower(t1.token_address)
    and p.date = t1.block_timestamp::date
```

**Benefits:**
- ✅ No macro dependency - simpler SQL
- ✅ Better performance (table materialized vs. CTE)
- ✅ Easier to debug and query directly
- ✅ Consistent with nextgen architecture
- ✅ **Enables bulk operations**: Can join across all chains in one query (no chain filter needed)
- ✅ **Explicit chain context**: Always clear which chain the price applies to

**Table Schema:**
- `date` (date): Price date
- `chain` (string): Chain name (e.g., 'ethereum', 'solana', 'near-protocol')
- `contract_address` (string): Contract address on that chain (lowercased)
- `decimals` (int): Token decimals for that chain
- `symbol` (string): Token symbol for that chain
- `price` (float): USD price (shifted for historical, current for latest snapshot)

**Note**: `dim_daily_token_prices_by_id` (keyed by `coingecko_id` only) is available for simple coingecko_id-level lookups when chain context isn't needed. For processed layer joins, use `dim_daily_chain_token_prices` which includes chain context.

