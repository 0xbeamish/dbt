# Subsequent Runs Performance Analysis

## Question 1: After Initial Heavy RAW Run, Are Subsequent Steps Quick?

**Answer: YES, subsequent steps (Bronze, Silver, Gold) should be very quick after the initial RAW run.**

### Performance Breakdown

#### Initial Run (First Time Ever)

**RAW Layer** (Heavy - One Time Cost):
- Parses ALL extraction_dates from source (280GB JSON)
- Stores pre-parsed JSON in incremental table
- **Time**: ~30-40 minutes (one-time cost)
- **Output**: Pre-parsed table with all historical extraction_dates

**BRONZE Layer** (Quick):
- Queries pre-parsed RAW table (no JSON parsing!)
- Processes only latest extraction_date from RAW
- Converts timestamps to dates, deduplicates
- **Time**: ~2-3 minutes
- **Output**: Processed data for all dates from latest extraction_date

**SILVER Layer** (Quick):
- Combines Bronze sources (historical + latest snapshot)
- Joins to `dim_chain_contract_addresses` to expand by chain
- **Time**: ~1-2 minutes
- **Output**: Unified pricing by (coingecko_id, chain, date)

**GOLD Layer** (Quick):
- Deduplicates Silver output
- Final presentation
- **Time**: ~1-2 minutes
- **Output**: Final pricing tables

**Total Initial Run**: ~35-47 minutes

---

#### Subsequent Runs (Daily/Incremental)

**RAW Layer** (Quick):
- Only processes NEW extraction_dates (incremental)
- If source has new extraction_date = '2025-01-11', only that date is parsed
- **Time**: ~2-3 minutes (only new extraction_date)
- **Output**: Adds new extraction_date to pre-parsed table

**BRONZE Layer** (Very Quick):
- Queries pre-parsed RAW table (no JSON parsing!)
- Processes only latest extraction_date from RAW (which is now '2025-01-11')
- Only processes NEW dates from that extraction_date (incremental filter)
- **Time**: ~1-2 minutes (only new dates)
- **Output**: Adds new dates to Bronze table

**SILVER Layer** (Very Quick):
- Combines Bronze sources (only new/changed data from upstream)
- Joins to `dim_chain_contract_addresses`
- **Time**: ~30 seconds - 1 minute (only new data)
- **Output**: Adds new rows to Silver table

**GOLD Layer** (Very Quick):
- Deduplicates Silver output (only new/changed data)
- **Time**: ~30 seconds - 1 minute (only new data)
- **Output**: Adds new rows to Gold table

**Total Subsequent Run**: ~4-7 minutes (much faster!)

---

### Why Subsequent Runs Are Quick

1. **RAW Layer**:
   - ✅ Pre-parsed JSON stored in table (no JSON parsing on subsequent runs)
   - ✅ Only processes new extraction_dates (incremental)
   - ✅ Clustered by `extraction_date` (efficient queries)

2. **BRONZE Layer**:
   - ✅ Queries pre-parsed RAW table (no JSON parsing!)
   - ✅ Only processes latest extraction_date (small subset)
   - ✅ Incremental processing (only new dates)
   - ✅ Clustered by `date, coingecko_id` (efficient queries)

3. **SILVER Layer**:
   - ✅ Works with already-processed Bronze data
   - ✅ Incremental processing (only new/changed data)
   - ✅ Clustered for efficient queries

4. **GOLD Layer**:
   - ✅ Works with already-processed Silver data
   - ✅ Incremental processing (only new/changed data)
   - ✅ Clustered for efficient queries

---

## Question 2: Does `--full-refresh` on Bronze Also Full-Refresh RAW?

**Answer: NO, `--full-refresh` only applies to the selected models, not their dependencies.**

### dbt `--full-refresh` Behavior

When you run:
```bash
dbt run --select "dimensions.coingecko_token_prices.bronze.*" --full-refresh
```

**What Happens**:
1. ✅ **Bronze models**: Full-refreshed (tables are dropped and recreated)
2. ✅ **RAW dependencies**: Remain incremental (NOT full-refreshed)
3. ✅ **Upstream models**: Only built if needed (but remain incremental)

**Key Point**: dbt's `--full-refresh` flag only applies to the **selected models**, not their dependencies.

### Example Scenario

**Scenario**: You want to full-refresh Bronze but keep RAW as-is.

**Command**:
```bash
dbt run --select "dimensions.coingecko_token_prices.bronze.*" --full-refresh
```

**What dbt Does**:
1. Checks if RAW models exist (they do, so no rebuild needed)
2. Full-refreshes Bronze models (drops and recreates tables)
3. RAW tables remain untouched (still incremental, all historical data preserved)

**Result**:
- ✅ RAW tables: Unchanged (all historical extraction_dates preserved)
- ✅ Bronze tables: Full-refreshed (rebuilt from RAW)
- ✅ Bronze will process all dates from latest extraction_date in RAW

---

### When You DO Want to Full-Refresh RAW

If you need to full-refresh RAW (e.g., to pick up re-extractions), you must explicitly select it:

```bash
# Full-refresh RAW only
dbt run --select "dimensions.coingecko_token_prices.raw.*" --full-refresh

# Full-refresh RAW and downstream (Bronze, Silver, Gold)
dbt run --select "dimensions.coingecko_token_prices.raw.*+" --full-refresh
```

**Note**: The `+` after `raw.*` means "include downstream models", but they will also be full-refreshed.

---

### Safe Pattern: Full-Refresh Bronze Without Touching RAW

**Use Case**: You want to rebuild Bronze (e.g., fix a bug, change logic) but keep RAW as-is.

**Command**:
```bash
dbt run --select "dimensions.coingecko_token_prices.bronze.*" --full-refresh
```

**What Happens**:
- ✅ RAW: Unchanged (incremental, all historical data preserved)
- ✅ Bronze: Full-refreshed (rebuilt from RAW)
- ✅ Bronze processes all dates from latest extraction_date in RAW
- ✅ Silver/Gold: Not affected (unless you use `+`)

**Time**: ~2-3 minutes (Bronze rebuilds from pre-parsed RAW)

---

### Unsafe Pattern: Full-Refresh Everything

**Use Case**: Complete rebuild (e.g., after schema changes, data corruption).

**Command**:
```bash
dbt run --select "dimensions.coingecko_token_prices.*" --full-refresh
```

**What Happens**:
- ⚠️ RAW: Full-refreshed (parses ALL extraction_dates again - ~30-40 minutes)
- ⚠️ Bronze: Full-refreshed (rebuilt from RAW)
- ⚠️ Silver: Full-refreshed (rebuilt from Bronze)
- ⚠️ Gold: Full-refreshed (rebuilt from Silver)

**Time**: ~35-47 minutes (complete rebuild)

**Warning**: This will re-parse all JSON in RAW, which is expensive!

---

## Recommended Workflow

### Daily Incremental Runs (Normal Operation)

```bash
# Run all layers incrementally (default behavior)
dbt run --select "dimensions.coingecko_token_prices.*"
```

**Time**: ~4-7 minutes
**What It Does**: Processes only new/changed data at each layer

---

### Rebuild Bronze Only (Fix Bug, Change Logic)

```bash
# Full-refresh Bronze, keep RAW as-is
dbt run --select "dimensions.coingecko_token_prices.bronze.*" --full-refresh
```

**Time**: ~2-3 minutes
**What It Does**: Rebuilds Bronze from pre-parsed RAW (no JSON parsing)

---

### Rebuild Silver/Gold Only (Fix Bug, Change Logic)

```bash
# Full-refresh Silver, keep RAW/Bronze as-is
dbt run --select "dimensions.coingecko_token_prices.silver.*" --full-refresh

# Full-refresh Gold, keep RAW/Bronze/Silver as-is
dbt run --select "dimensions.coingecko_token_prices.gold.*" --full-refresh
```

**Time**: ~1-2 minutes each
**What It Does**: Rebuilds from upstream (no JSON parsing, no RAW processing)

---

### Complete Rebuild (Schema Changes, Data Corruption)

```bash
# Full-refresh everything (expensive!)
dbt run --select "dimensions.coingecko_token_prices.*" --full-refresh
```

**Time**: ~35-47 minutes
**What It Does**: Rebuilds everything from scratch (parses all JSON in RAW)

**Warning**: Only use this when absolutely necessary!

---

## Summary

### Question 1: Are Subsequent Steps Quick?

**YES**:
- RAW: ~2-3 minutes (only new extraction_dates)
- Bronze: ~1-2 minutes (queries pre-parsed RAW, only new dates)
- Silver: ~30 seconds - 1 minute (only new data)
- Gold: ~30 seconds - 1 minute (only new data)
- **Total**: ~4-7 minutes (vs ~35-47 minutes for initial run)

### Question 2: Does `--full-refresh` on Bronze Also Full-Refresh RAW?

**NO**:
- `--full-refresh` only applies to selected models
- RAW dependencies remain incremental (not full-refreshed)
- Safe to full-refresh Bronze without touching RAW
- Bronze will rebuild from pre-parsed RAW (no JSON parsing)

**Safe Pattern**:
```bash
# Full-refresh Bronze, keep RAW as-is
dbt run --select "dimensions.coingecko_token_prices.bronze.*" --full-refresh
```

This is safe and efficient - Bronze rebuilds from pre-parsed RAW in ~2-3 minutes.

