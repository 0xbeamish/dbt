# PR Review: Feature - Make Gold Incremental + stub Silver (where not needed)

## Summary
This PR optimizes the medallion architecture by eliminating redundant Silver layers and making Gold incremental. The approach is sound and well-documented, but there are several critical issues that need attention before merging.

---

## Critical Issues

### 1. **Hash-based filtering duplicated in Gold layer creates data quality risk**

**Location:** All Gold models (e.g., `gold_abstract_blocks.sql:80`, `gold_kaia_blocks.sql:81`)

**Issue:** Gold now applies hash-based filtering on Bronze data:
```sql
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

This is dangerous because:
- Bronze already filtered with hash-based logic (e.g., `bronze_abstract_blocks.sql:189`)
- Gold applies the **same hash filter again** on already-filtered data
- If a record's hash changes in Bronze, it passes Bronze's filter, but Gold will **reject it** if it already exists in Gold with the old hash
- This creates a desync: Bronze has new data, but Gold doesn't update

**Example scenario:**
1. Block 100 exists with hash `abc123` in both Bronze and Gold
2. Source data corrects block 100, Bronze updates to hash `def456`
3. Bronze filter: `source_row_hash != 'abc123'` → **passes** (new hash)
4. Gold filter on Bronze data: `source_row_hash != 'abc123'` → **passes** (new hash from Bronze)
5. Gold tries to MERGE but the unique key collision will update based on merge strategy

Actually, on second review, the merge strategy should handle this. The hash filter is an optimization to reduce rows scanned during merge, not a data filter. This is likely safe **IF** the Bronze filter already ran. But it's redundant - Gold is re-filtering already-filtered Bronze data.

**Recommendation:** Remove the hash filter from Gold models. The filtering should happen once in Bronze. Gold should trust Bronze data:
```sql
-- Instead of:
from bronze_blocks
where {{ build_hash_based_filter(...) }}

-- Use:
from bronze_blocks
-- Bronze already filtered, no need to re-filter
```

---

### 2. **Missing updated_at logic in Bronze creates stale timestamp issue**

**Location:** All Bronze models (e.g., `bronze_abstract_blocks.sql:148`, `bronze_ethereum_blocks.sql:97`)

**Issue:** Bronze sets `updated_at = current_timestamp` during initial load:
```sql
current_timestamp::timestamp_ntz as updated_at,
```

But incremental updates in Bronze will **also** set `current_timestamp`, which is correct. However, Gold now just passes through Bronze's `updated_at` and overwrites it:

```sql
-- gold_abstract_blocks.sql:77
current_timestamp::timestamp_ntz as updated_at,
```

This means:
- Bronze record updated at 10:00 AM
- Gold reads it at 10:05 AM and sets `updated_at = 10:05`
- Gold's `updated_at` doesn't reflect the actual data freshness from Bronze

**Impact:** Moderate. Downstream systems relying on `updated_at` for change detection will see Gold's processing time, not Bronze's data freshness time.

**Recommendation:** Gold should preserve Bronze's `updated_at`:
```sql
updated_at,  -- from Bronze, reflects actual data update time
```

Or explicitly document that Gold's `updated_at` reflects Gold refresh time, not source data update time.

---

### 3. **Abstract Silver events still active but doesn't match documented pattern**

**Location:** `silver_abstract_events.sql:70-72`

**Issue:** The PR keeps Abstract Silver events active because "Goldsky doesn't provide tx addresses in logs." This is correct, but the implementation has problems:

```sql
inner join {{ ref("bronze_abstract_transactions") }} t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Problems:**
1. **Missing date filter on transactions join** - This will scan all historical transaction data for each incremental run. Should add:
   ```sql
   and t.block_date >= dateadd(day, -{{ lookback_days }}, current_date)
   ```

2. **Cartesian explosion risk** - If `transaction_hash` is not unique (shouldn't happen, but data quality issues exist), this could explode rows. Should validate cardinality or use `LEFT JOIN` with deduplication.

3. **Failed tx will drop events** - Using `INNER JOIN` means if a transaction isn't in Bronze (missing data, failed ingestion), the events are silently dropped. Should use `LEFT JOIN`:
   ```sql
   left join {{ ref("bronze_abstract_transactions") }} t
   ```

**Recommendation:**
- Change to `LEFT JOIN` to prevent silent data loss
- Add date filter to transactions CTE to match events lookback window
- Add a test to validate no events are dropped due to missing transactions

---

### 4. **Ethereum Silver transactions doesn't filter genesis in incremental runs efficiently**

**Location:** `silver_ethereum_transactions.sql:34-44`

**Issue:** The genesis CTE applies date filter, but genesis transactions are from 2015-07-29:
```sql
bronze_genesis as (
    select * from {{ ref("bronze_ethereum_genesis_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)
```

**Problem:** On incremental runs (e.g., `lookback_days = 3`), the date filter will be `block_date >= current_date - 3`, which **excludes** all genesis transactions. But then we do `UNION ALL` with an empty result set.

While this works (union with empty set is a no-op), it's inefficient because:
- Snowflake still scans the genesis table
- Genesis table is small (8,893 rows) but the scan is unnecessary

**Recommendation:** Use conditional logic to skip genesis union on incremental runs:
```sql
{% if is_incremental() %}
    -- Skip genesis on incremental runs (they're from 2015, never updated)
    select * from bronze_transactions
{% else %}
    select * from bronze_transactions
    union all
    select * from bronze_genesis
{% endif %}
```

This saves compute and makes intent clearer.

---

## Major Issues

### 5. **Inconsistent null padding approach between chains**

**Location:** `bronze_abstract_blocks.sql:117-124`, `bronze_abstract_events.sql:X`

**Issue:** Abstract Bronze adds null columns for Ethereum-specific fields:
```sql
null::varchar(16777216) as network,
null::varchar(16777216) as mix_hash,
null::varchar(16777216) as builder_name,
-- etc.
```

But Kaia and Ethereum don't add null columns for Abstract-specific fields (if any exist). This creates schema asymmetry.

**Impact:** Moderate. Cross-chain queries in unified models expect all chains to have the same schema. Missing columns will cause compile errors.

**Recommendation:** Document which schema is the "superset" schema. All chains should pad nulls to match the superset. Consider creating a macro to standardize null padding across chains.

---

### 6. **block_burn calculation duplicated in Bronze instead of computed in Gold**

**Location:** `bronze_abstract_blocks.sql:126-140`

**Issue:** The `block_burn` calculation is complex (47 lines) and duplicated across all Bronze models:
```sql
coalesce(
    case
        when rb.gas_used is null or trim(rb.gas_used) = '' then null
        when upper(trim(rb.gas_used)) like '0X%' then try_to_number(trim(rb.gas_used), 16)
        else try_cast(trim(rb.gas_used) as number)
    end,
    0
) * coalesce(
    case
        when rb.base_fee_per_gas is null or trim(rb.base_fee_per_gas) = '' then null
        when upper(trim(rb.base_fee_per_gas)) like '0X%' then try_to_number(trim(rb.base_fee_per_gas), 16)
        else try_cast(trim(rb.base_fee_per_gas) as number)
    end,
    0
) as block_burn,
```

**Problems:**
1. **This duplicates the hex conversion logic already applied to `gas_used` and `base_fee_per_gas` earlier** (lines 60-86). Why convert twice?
2. The calculation could just be: `gas_used * base_fee_per_gas` since both are already converted to numbers
3. Duplicating this complex logic increases maintenance burden

**Recommendation:**
```sql
-- After gas_used and base_fee_per_gas are already computed above:
gas_used * base_fee_per_gas as block_burn,
```

This is cleaner and matches the Ethereum Bronze implementation (line 93).

---

### 7. **Missing tests for the new architecture**

**Issue:** No new tests added to validate:
- Gold incremental merges work correctly
- Hash-based filtering doesn't drop valid updates
- Silver stub models are truly disabled
- Downstream models (unified EVM facts) still work with new Gold references

**Recommendation:** Add tests:
```yaml
# tests/assert_gold_incremental_updates.sql
# Validates that Gold picks up Bronze changes within lookback window

# tests/assert_no_silver_dependencies.sql
# Validates stubbed Silver models aren't referenced anywhere

# tests/assert_unified_evm_facts_completeness.sql
# Validates record counts match pre-migration baseline
```

---

## Minor Issues

### 8. **Confusing comment about Silver being stubbed when it's actually active**

**Location:** `silver_abstract_events.sql:20`

**Issue:** Comment says "Silver layer: VM-agnostic event schema" but doesn't mention that this is an **exception** to the pattern. A developer might think all Silver models are stubbed.

**Recommendation:**
```sql
-- Silver layer: ACTIVE for Abstract events (exception to optimization pattern)
-- Goldsky doesn't provide tx_from/tx_to in logs, so we join to transactions here
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
```

---

### 9. **Missing schema.yml updates**

The PR changes model materialization and references, but I don't see schema.yml updates to reflect:
- Gold models are now incremental (not views)
- Silver models are disabled
- Updated descriptions and dependencies

**Recommendation:** Update schema.yml files to keep documentation in sync.

---

### 10. **Lookback_days parameter not validated for None**

**Location:** Multiple Gold models use `lookback_days` but don't handle `None` case explicitly.

**Issue:** On `--full-refresh`, `lookback_days` is `None`, and the filters return `1=1`. But the code doesn't make this obvious.

**Recommendation:** Add a comment:
```sql
where {{ build_date_cte_filter(
    date_column='block_date',
    lookback_days=lookback_days
) }}
-- Returns: "block_date >= current_date - N" on incremental
-- Returns: "1=1" on full-refresh (when lookback_days is None)
```

Already present in some places, but inconsistent.

---

## Performance Considerations

### Positive:
- ✅ Eliminating Silver merges saves 30-40% compute (as documented)
- ✅ Direct Bronze→Gold reduces DAG complexity
- ✅ Clustering on `block_date` in Gold enables partition pruning

### Concerns:
- ⚠️ Gold hash filtering on already-filtered Bronze data is redundant (see issue #1)
- ⚠️ Abstract Silver events missing join filter could cause full table scans (see issue #3)

---

## Security Concerns

No security issues identified. This is purely architectural refactoring.

---

## Documentation Quality

**Excellent.** The PR includes:
- Comprehensive analysis document (1,213 lines)
- Clear rationale for each exception (Ethereum genesis, Abstract events)
- Migration strategy documentation

**Suggestion:** Add a "Rollback Plan" section to the documentation in case issues are discovered post-merge.

---

## Recommendations Summary

### Must Fix (Blocking):
1. ✅ Remove redundant hash filtering from Gold models OR document why it's intentional
2. ✅ Fix Abstract Silver events to use LEFT JOIN and add date filter on transactions
3. ✅ Fix block_burn calculation in Bronze to not duplicate hex conversion logic

### Should Fix (High Priority):
4. Optimize Ethereum Silver transactions to skip genesis union on incremental runs
5. Add tests for new incremental architecture
6. Update schema.yml files

### Nice to Have:
7. Clarify updated_at semantics (Bronze vs Gold timing)
8. Add comments to exception cases (Abstract events, Ethereum transactions)
9. Document superset schema for cross-chain null padding

---

## Overall Assessment

**Verdict:** Approve with Changes Required

This is a well-thought-out optimization with excellent documentation. The architectural direction is correct—eliminating redundant layers and making Gold incremental is the right move. However, the implementation has several issues that could cause data quality problems or performance regressions:

- The hash filtering duplication needs clarification
- The block_burn calculation is overcomplicated and duplicates logic
- Abstract Silver events needs join optimization to prevent full scans
- Missing test coverage for the new patterns

**Recommendation:** Request changes, specifically:
1. Simplify block_burn calculation
2. Fix Abstract Silver events join
3. Add tests before merge

Once these are addressed, this will be a strong improvement to the codebase.
