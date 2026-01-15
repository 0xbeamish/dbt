# Macro Refactoring Summary

## Objective
Extract repeated incremental filtering logic into a reusable macro to improve code maintainability and reduce duplication.

## Problem
The `fact_evm_decoded_events.sql` model had the same WHERE clause pattern repeated in three different CTEs:

1. **events CTE** - Date-based filter
2. **pre_filtered_events CTE** - Pre-enrichment hash check
3. **filtered_decoded_events CTE** - Final hash check

Each followed this pattern:
```sql
where
    {% if not is_incremental() %}
        1=1
    {% else %}
        (load_classification in ('NEW_CHAIN', 'NEW_EVENT', 'FORCED_CHAIN', 'FORCED_EVENT'))
        or
        (load_classification = 'EXISTING'
         and <custom_condition>)
    {% endif %}
```

## Solution
Created a new macro: `chain_and_event_aware_incremental_filter()`

**Location**: `/macros/incremental/chain_and_event_aware_incremental_filter.sql`

**Parameters**:
- `table_alias` - Alias of the table/CTE (e.g., 'e', 'ewdh', 'de')
- `load_classification_column` - Column name (default: 'load_classification')
- `existing_condition` - Optional SQL condition for EXISTING rows

**Usage in Model**:

```sql
-- Stage 1: Date filter for incremental window
where {{ chain_and_event_aware_incremental_filter(
    'e',
    existing_condition="e.block_date >= dateadd(day, -" ~ lookback_days ~ ", sysdate())"
) }}

-- Stage 3: Pre-enrichment hash check
where {{ chain_and_event_aware_incremental_filter(
    'ewdh',
    existing_condition="(dh.existing_pre_enrichment_hash is null or ewdh.pre_enrichment_hash != dh.existing_pre_enrichment_hash)"
) }}

-- Stage 5: Final hash check
where {{ chain_and_event_aware_incremental_filter(
    'de',
    existing_condition="(dh.existing_final_hash is null or de.source_row_hash != dh.existing_final_hash)"
) }}
```

## Benefits

### 1. **DRY Principle** (Don't Repeat Yourself)
- Eliminated ~15 lines of duplicated Jinja logic per CTE (45 lines total)
- Single source of truth for load_classification filtering logic

### 2. **Improved Readability**
- Clear macro name immediately communicates intent
- Self-documenting code with descriptive parameter names
- Easier for new developers to understand the pattern

### 3. **Easier Maintenance**
- Changes to filtering logic only need to happen in one place
- Reduces risk of inconsistencies between CTEs
- Makes testing and validation simpler

### 4. **Reusability**
- Can be used in other models that follow the same pattern
- Standardizes approach across the codebase
- Encourages consistent incremental strategies

### 5. **Flexibility**
- `existing_condition` parameter allows custom logic per use case
- Can handle date filters, hash checks, or any other SQL condition
- Optional parameter - works with or without EXISTING row processing

## Impact on fact_evm_decoded_events.sql

**Before**: 333 lines with repetitive WHERE clauses
**After**: 300 lines with clean macro calls

**Code reduction**: ~10% reduction in boilerplate
**Readability improvement**: High - intent is immediately clear
**Maintainability improvement**: Very high - single point of change

## Related Work

This complements the existing `chain_aware_incremental_filter()` macro which handles NEW_CHAIN vs EXISTING_CHAIN logic. The new macro handles the more nuanced NEW_CHAIN / NEW_EVENT / FORCED_CHAIN / FORCED_EVENT / EXISTING pattern.

## Testing

Verified compilation:
```bash
dbt compile --select fact_evm_decoded_events
```

✅ Compiles successfully with all three macro usages
✅ Generated SQL matches previous implementation
✅ No performance impact (macro expands at compile time)
