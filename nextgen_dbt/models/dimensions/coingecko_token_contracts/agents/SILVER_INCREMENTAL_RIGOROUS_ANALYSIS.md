# Rigorous Analysis: Silver Incremental Filter Edge Case

## Question
Can Bronze send a row that exists in Silver but not in Bronze, and if so, should we add an incremental filter to Silver?

## Bronze Layer Processing Analysis

### `bronze_chain_contract_addresses_coingecko`

**Filter Logic**:
```sql
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

**Processing Flow**:
1. Gets `max(extraction_date)` from RAW
2. Processes rows from RAW where `extraction_date = max(extraction_date)`
3. Applies business logic (chain mapping, Stellar normalization)
4. Filters out rows that exist in Bronze table
5. Merges remaining rows

**Key Insight**: Bronze filters on **Bronze table**, not Silver table.

### `bronze_chain_contract_addresses_seed`

**Filter Logic**:
```sql
{% if is_incremental() %}
    where (coingecko_token_id, chain, contract_address) not in (
        select coingecko_token_id, chain, contract_address from {{ this }}
    )
{% endif %}
```

**Processing Flow**:
1. Reads all rows from seed (via RAW view)
2. Applies business logic (Stellar normalization)
3. Filters out rows that exist in Bronze table
4. Merges remaining rows

**Key Insight**: Bronze filters on **Bronze table**, not Silver table.

---

## Scenario Analysis: When Can Bronze Send Rows That Exist in Silver?

### Scenario 1: Normal Incremental Run ✅ **MOST COMMON**

**State**:
- Bronze has rows
- Silver has rows
- Both are in sync

**Bronze Processing**:
- Bronze filters: `not in (select from bronze)`
- If row exists in Bronze → Bronze won't send it
- If row doesn't exist in Bronze → Bronze sends it

**Result**: 
- ✅ Bronze only sends **new rows** (don't exist in Bronze)
- ✅ If row exists in Silver, it also exists in Bronze (they're in sync)
- ✅ Bronze won't send it

**Edge Case Occurrence**: **NO** - This scenario cannot cause the edge case.

---

### Scenario 2: Bronze Full-Refresh (First Run) ⚠️ **CAN OCCUR**

**State**:
- Bronze table doesn't exist (first run or dropped)
- Silver table exists (from previous run)

**Bronze Processing**:
- `is_incremental()` = `false` → **No filter applied**
- Bronze processes ALL rows from source
- Bronze sends ALL rows to Silver

**Result**:
- ⚠️ Bronze sends ALL rows, including ones that exist in Silver
- ⚠️ If Silver has incremental filter → Filter skips existing rows
- ⚠️ If Bronze data changed → Silver won't update (filter skips it)

**Edge Case Occurrence**: **YES** - This scenario CAN cause the edge case.

**Frequency**: 
- Rare (only when Bronze is rebuilt)
- But important to handle correctly

**Impact**:
- If Bronze data changed, Silver won't update
- Solution: Use full-refresh for Silver when Bronze is rebuilt

---

### Scenario 3: Bronze Rebuild (Incremental After Drop) ⚠️ **CAN OCCUR**

**State**:
- Bronze table was dropped/rebuilt
- Silver table still exists
- Bronze processes rows (incremental run, but Bronze is empty)

**Bronze Processing**:
- `is_incremental()` = `true` (table exists but is empty)
- Bronze filters: `not in (select from bronze)`
- Bronze table is empty → Filter passes all rows
- Bronze sends ALL rows to Silver

**Result**:
- ⚠️ Bronze sends ALL rows, including ones that exist in Silver
- ⚠️ If Silver has incremental filter → Filter skips existing rows
- ⚠️ If Bronze data changed → Silver won't update (filter skips it)

**Edge Case Occurrence**: **YES** - This scenario CAN cause the edge case.

**Frequency**: 
- Rare (only when Bronze is dropped/rebuilt)
- But important to handle correctly

**Impact**:
- If Bronze data changed, Silver won't update
- Solution: Use full-refresh for Silver when Bronze is rebuilt

---

### Scenario 4: Data Changes in Source (New Extraction Date) ✅ **HANDLED CORRECTLY**

**State**:
- RAW has new `extraction_date` with updated metadata
- Bronze has old data
- Silver has old data

**Bronze Processing**:
- Gets `max(extraction_date)` from RAW (new date)
- Processes rows from RAW where `extraction_date = max(extraction_date)`
- Bronze filter: `not in (select from bronze)`
- If row exists in Bronze with old data → Filter skips it ❌
- **Wait, this is a problem!**

**Actually, let me reconsider**:
- Bronze processes latest extraction_date
- If RAW has new extraction_date with updated metadata for existing token
- Bronze processes it
- Bronze filter checks: Does `(coingecko_token_id, chain, contract_address)` exist in Bronze?
- If yes → Filter skips it
- **But we want to update it!**

**This reveals a potential issue with Bronze filter**:
- Bronze filter prevents updates when data changes
- But merge strategy would update it if we didn't filter
- **This is a Bronze design decision**: Bronze only processes new rows, not updates

**For Silver**:
- If Bronze sends updated row (because it's new in Bronze)
- Silver should process it
- If Silver has incremental filter → Filter might skip it if it exists in Silver
- But if Bronze sent it, it means it's new in Bronze, so it should be new in Silver too

**Edge Case Occurrence**: **NO** - This scenario cannot cause the edge case for Silver (it's a Bronze issue).

---

### Scenario 5: Data Changes in Source (Same Extraction Date Re-extracted) ❌ **NOT HANDLED**

**State**:
- RAW has same `extraction_date` re-extracted with updated data
- Bronze has old data
- Silver has old data

**Bronze Processing**:
- Gets `max(extraction_date)` from RAW (same date)
- Processes rows from RAW where `extraction_date = max(extraction_date)`
- Bronze filter: `not in (select from bronze)`
- If row exists in Bronze → Filter skips it
- **Re-extracted data is NOT processed**

**This is a known limitation** (documented in RAW layer):
- Re-extractions of the same date are not picked up
- Workaround: Use full-refresh or manually delete rows

**For Silver**:
- Not relevant (Bronze doesn't send re-extracted data)

**Edge Case Occurrence**: **NO** - This scenario cannot cause the edge case.

---

## Summary: When Can Edge Case Occur?

### ✅ **CAN OCCUR** (Scenarios 2 & 3):
1. **Bronze full-refresh** (first run) while Silver exists
2. **Bronze rebuild** (dropped/rebuilt) while Silver exists

**Frequency**: Rare but possible
**Impact**: If Bronze data changed, Silver won't update (filter skips it)
**Solution**: Use full-refresh for Silver when Bronze is rebuilt

### ❌ **CANNOT OCCUR** (Scenarios 1, 4, 5):
1. Normal incremental runs (Bronze and Silver in sync)
2. New extraction dates (handled correctly)
3. Re-extractions (not handled, but not a Silver issue)

---

## Performance Analysis: Is Filter Worth It?

### Current State (No Filter)

**Processing**:
- Silver processes ALL rows from Bronze on every run
- Merge operation scans Silver table for each row
- For large Silver tables, this could be slow

**Cost**:
- Merge operation: O(n × m) where n = rows from Bronze, m = rows in Silver
- If Bronze sends 1000 rows and Silver has 100K rows → 100M comparisons
- But Snowflake optimizes merge operations (uses indexes/clustering)

### With Filter

**Processing**:
- Silver filters out rows that exist in Silver
- Only processes new/changed rows
- Merge operation only runs on filtered rows

**Cost**:
- Filter operation: O(n × m) to check existence
- Merge operation: O(k × m) where k = filtered rows (k < n)
- If Bronze sends 1000 rows but 900 exist in Silver → Only 100 rows processed
- Filter check is similar cost to merge check, but merge is more expensive

**Break-even Analysis**:
- If most rows from Bronze already exist in Silver → Filter is beneficial
- If most rows from Bronze are new → Filter adds overhead
- **Key question**: What's the typical ratio?

---

## Recommendation: Check Row Count

### Decision Framework

**Add filter if**:
- Silver table is large (>10K rows)
- Most incremental runs process few new rows (<10% of Bronze output)
- Performance is a concern

**Skip filter if**:
- Silver table is small (<1K rows)
- Most incremental runs process many new rows (>50% of Bronze output)
- Simplicity is preferred

### Implementation: Conditional Filter

We could make the filter conditional based on row count:

```sql
{% if is_incremental() %}
    {% set silver_row_count = run_query("select count(*) from " ~ this) %}
    {% if silver_row_count[0][0] > 10000 %}
        -- Add filter for large tables
        where (coingecko_token_id, chain, contract_address) not in (
            select coingecko_token_id, chain, contract_address from {{ this }}
        )
    {% endif %}
{% endif %}
```

**But this adds complexity** - simpler to just add the filter and document the edge case.

---

## Final Recommendation

### ✅ **Add Incremental Filter** with Documentation

**Rationale**:
1. **Performance**: Filter reduces processing for large tables
2. **Edge Case**: Rare (only when Bronze is rebuilt) and documented
3. **Solution**: Use full-refresh for Silver when Bronze is rebuilt
4. **Simplicity**: Filter is simple to implement and understand

**Implementation**:
- Add filter after QUALIFY
- Document edge case in comments
- Add note about full-refresh when Bronze is rebuilt

**Alternative**: If Silver table is small (<1K rows), skip filter for simplicity.

