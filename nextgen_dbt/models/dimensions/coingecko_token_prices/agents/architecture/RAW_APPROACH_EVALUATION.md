# RAW Layer Approach Evaluation: Combined vs. Separate Models

## Context

We have a CoinGecko source (`raw_coingecko_token_data`) that contains a JSON object with three arrays:
- `prices`: `[[timestamp_ms, price_usd], ...]`
- `market_caps`: `[[timestamp_ms, market_cap], ...]`
- `total_volumes`: `[[timestamp_ms, volume_usd], ...]`

Both approaches parse the same source and flatten these arrays. The question is: **one combined model or three separate models?**

---

## Approach 1: Combined Model (Prior)

**Structure:**
- Single `raw_coingecko_token_data.sql` that flattens all three arrays
- Uses UNION ALL to combine all flattened arrays
- Adds `data_type` column (`'prices'`, `'market_caps'`, `'total_volumes'`)
- Generic `value` column (bronze models filter by `data_type` and rename)

**Example:**
```sql
-- Flatten all arrays, union with data_type indicator
select coingecko_id, timestamp_ms, value, 'prices' as data_type, extraction_date
from parsed_json, lateral flatten(input => json:prices) f
union all
select coingecko_id, timestamp_ms, value, 'market_caps' as data_type, extraction_date
from parsed_json, lateral flatten(input => json:market_caps) f
union all
...
```

---

## Approach 2: Separate Models (Current)

**Structure:**
- Three models: `raw_coingecko_token_prices.sql`, `raw_coingecko_token_market_caps.sql`, `raw_coingecko_token_volumes.sql`
- Each model flattens one specific array
- Explicit column names (`price_usd`, `market_cap`, `volume_usd`)
- Bronze models reference their specific raw model directly

**Example:**
```sql
-- raw_coingecko_token_prices.sql
select coingecko_id, timestamp_ms, value[1]::float as price_usd, extraction_date
from parsed_json, lateral flatten(input => json:prices) f
```

---

## Evaluation Matrix

| Dimension | Combined Model | Separate Models | Winner |
|-----------|---------------|-----------------|--------|
| **DRY Principle** | ✅ Single coingecko_id extraction logic | ❌ Duplicated 3x | **Combined** |
| **Separation of Concerns** | ❌ One model handles 3 concerns | ✅ Each model has single responsibility | **Separate** |
| **Data Modeling** | ❌ Generic `value` + `data_type` filtering | ✅ Explicit column names | **Separate** |
| **Maintainability** | ⚠️ Changes affect all consumers | ✅ Changes isolated to one model | **Separate** |
| **Readability** | ⚠️ More complex (UNION ALL + data_type) | ✅ Simple, focused models | **Separate** |
| **Performance** | ⚠️ Bronze must filter by data_type | ✅ Direct reference, no filtering | **Separate** |
| **RAW Layer Alignment** | ⚠️ Combines multiple concerns | ✅ Lightweight wrapper per concern | **Separate** |
| **Schema Clarity** | ❌ Generic schema requires interpretation | ✅ Self-documenting column names | **Separate** |
| **Error Isolation** | ❌ One error affects all downstream | ✅ Errors isolated to one path | **Separate** |
| **Testability** | ⚠️ Must test all data_types | ✅ Test each model independently | **Separate** |

---

## Detailed Analysis

### 1. DRY Principle

**Combined:**
- ✅ Coingecko_id extraction logic written once
- ✅ JSON parsing logic written once
- ❌ But violates single responsibility

**Separate:**
- ❌ Coingecko_id extraction duplicated 3x (12 lines each)
- ❌ JSON parsing duplicated 3x (2 lines each)
- ✅ But each model is self-contained and clear

**Verdict:** The duplication is **minimal and acceptable** (14 lines × 3 = 42 lines total). The benefit of separation outweighs the small duplication cost.

---

### 2. Separation of Concerns

**Combined:**
- ❌ One model handles prices, market_caps, AND volumes
- ❌ Requires UNION ALL logic
- ❌ Requires data_type management

**Separate:**
- ✅ Each model handles exactly one concern
- ✅ No UNION ALL complexity
- ✅ No data_type management

**Verdict:** **Separate wins decisively** - aligns with single responsibility principle.

---

### 3. Data Modeling

**Combined:**
- ❌ Generic `value` column requires downstream interpretation
- ❌ Bronze models must filter by `data_type` and rename
- ❌ Schema is not self-documenting

**Separate:**
- ✅ Explicit column names (`price_usd`, `market_cap`, `volume_usd`)
- ✅ Schema is self-documenting
- ✅ No filtering or renaming needed in bronze

**Verdict:** **Separate wins decisively** - better data modeling with explicit semantics.

---

### 4. RAW Layer Principles Alignment

From `UNIFICATION_LAYER_NEXTGEN_GUIDE.md`:
> **Raw Layer Rules:**
> - No transformation beyond lightweight wrappers (flatten JSON, expose columns, enforce data types)
> - Serves as the audit trail for what arrived from providers

**Combined:**
- ⚠️ Combines multiple "wrappers" into one
- ⚠️ Less clear audit trail (requires data_type filtering to see one type)

**Separate:**
- ✅ Each model is a lightweight wrapper for one JSON array
- ✅ Clear audit trail per data type
- ✅ Better aligns with "expose columns" principle

**Verdict:** **Separate wins** - better alignment with RAW layer principles.

---

### 5. Maintainability

**Combined:**
- ❌ If `prices` array structure changes, must update combined model
- ❌ Risk of breaking other data types when fixing one
- ❌ Harder to understand what affects what

**Separate:**
- ✅ If `prices` array structure changes, only update `raw_coingecko_token_prices.sql`
- ✅ Changes are isolated
- ✅ Clear ownership per model

**Verdict:** **Separate wins** - better isolation and maintainability.

---

### 6. Performance

**Combined:**
- ⚠️ Bronze models must filter: `where data_type = 'prices'`
- ⚠️ Query optimizer must filter before processing
- ⚠️ All three arrays materialized even if only one needed

**Separate:**
- ✅ Bronze models reference specific raw model directly
- ✅ No filtering overhead
- ✅ Only needed arrays are materialized

**Verdict:** **Separate wins** - better query performance and materialization efficiency.

---

## Recommendation: **Separate Models** ✅

### Rationale

1. **Better Alignment with RAW Layer Principles**
   - Each model is a "lightweight wrapper" for one JSON array
   - Clearer audit trail per data type
   - Better "expose columns" implementation

2. **Superior Data Modeling**
   - Explicit column names (`price_usd`, `market_cap`, `volume_usd`)
   - Self-documenting schemas
   - No interpretation needed downstream

3. **Better Separation of Concerns**
   - Single responsibility per model
   - Easier to understand and maintain
   - Changes are isolated

4. **Acceptable DRY Tradeoff**
   - Only 42 lines of duplication (14 lines × 3 models)
   - The duplication is simple and unlikely to change
   - Benefits of separation outweigh small duplication cost

5. **Performance Benefits**
   - No filtering overhead in bronze
   - Only needed arrays are materialized
   - Direct references are more efficient

### Mitigation for DRY Concern

If the duplication becomes a problem in the future, we could:
1. Create a base model that does JSON parsing + coingecko_id extraction
2. Have the three specific models reference that base model
3. But this adds complexity and may not be worth it for 14 lines

**Current approach (separate models) is recommended.**

---

## Alternative: Hybrid Approach (Future Consideration)

If we want to address DRY while keeping separation, we could create:

```sql
-- raw_coingecko_token_base.sql (base model)
select
    regexp_substr(...) as coingecko_id,
    parse_json(source_json) as json,
    extraction_date
from {{ source("PROD_LANDING", "raw_coingecko_token_data") }}
```

Then each specific model references the base:
```sql
-- raw_coingecko_token_prices.sql
select
    coingecko_id,
    value[0]::number as timestamp_ms,
    value[1]::float as price_usd,
    extraction_date
from {{ ref("raw_coingecko_token_base") }},
    lateral flatten(input => json:prices) f
```

**However, this adds complexity and may not be worth it** for the small amount of duplication. The current separate approach is cleaner and more maintainable.

