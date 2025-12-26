# External Dependencies Migration Roadmap

## Overview

This document tracks external table dependencies in core/evm models that need to be migrated into the dbt project for proper lineage tracking and dependency management.

## Current External Dependencies

### 1. dim_events_silver

**Current Usage:**
```sql
-- File: models/core/evm/fact_evm_decoded_events.sql:109
inner join PC_DBT_DB.PROD.dim_events_silver ed
    on e.topic_0 = ed.topic_zero
    and e.indexed_topic_count = ed.indexed_topic_count
```

**Purpose:**
- Maps event signatures (topic_0) to human-readable event names
- Provides event metadata for UDF decoding
- Critical for decoded_events transformation

**Migration Options:**

#### Option A: Migrate to NextGen dbt (Recommended)
**Steps:**
1. Create `models/dimensions/events/dim_events_silver.sql` in nextgen_dbt
2. Copy logic from legacy `PC_DBT_DB.PROD.dim_events_silver`
3. Update `fact_evm_decoded_events.sql` to use `{{ ref("dim_events_silver") }}`
4. Run `dbt run --select +dim_events_silver` to materialize

**Benefits:**
- ✅ Proper dbt lineage tracking
- ✅ Dependency management via dbt graph
- ✅ Version control for dimension changes
- ✅ Can use dbt tests on dimension
- ✅ No external table dependency

**Time Estimate:** 2-3 hours

#### Option B: Document as External Source (Temporary)
**Steps:**
1. Add to `models/core/evm/sources.yml`:
   ```yaml
   sources:
     - name: PROD_DIMENSIONS
       database: PC_DBT_DB
       schema: PROD
       tables:
         - name: dim_events_silver
           description: Event signature dimension (externally managed)
   ```
2. Update reference to `{{ source("PROD_DIMENSIONS", "dim_events_silver") }}`

**Benefits:**
- ✅ Quick fix (30 minutes)
- ✅ Documents dependency
- ✅ dbt recognizes external source

**Drawbacks:**
- ❌ No true lineage (external to dbt)
- ❌ No tests on dimension
- ❌ Changes to external table can break models without warning

**Time Estimate:** 30 minutes

**Status:** 🔴 Blocking production readiness

**Priority:** HIGH

---

### 2. dim_daily_token_prices_by_id

**Current Usage:**
```sql
-- File: models/core/evm/fact_evm_native_transfers.sql:226
from GOLD.DIMENSIONS.dim_daily_token_prices_by_id p
-- TODO: Replace with ref("dim_daily_token_prices_by_id") once on main branch
inner join chain_metadata c
    on p.coingecko_id = c.coingecko_id
```

**Purpose:**
- Provides daily token pricing data keyed by coingecko_id
- Used for native token USD calculations (ETH, AVAX, BNB, etc.)
- Critical for transfer valuation

**Migration Options:**

#### Option A: Migrate to NextGen dbt (Recommended)
**Steps:**
1. Create `models/dimensions/prices/dim_daily_token_prices_by_id.sql` in nextgen_dbt
2. Copy logic from legacy `GOLD.DIMENSIONS.dim_daily_token_prices_by_id`
3. Update `fact_evm_native_transfers.sql` to use `{{ ref("dim_daily_token_prices_by_id") }}`
4. Run `dbt run --select +dim_daily_token_prices_by_id` to materialize

**Benefits:**
- ✅ Proper dbt lineage tracking
- ✅ Dependency management
- ✅ Version control
- ✅ Can use dbt tests on pricing data
- ✅ No external table dependency

**Time Estimate:** 2-3 hours

#### Option B: Document as External Source (Temporary)
**Steps:**
1. Add to `models/core/evm/sources.yml`:
   ```yaml
   sources:
     - name: GOLD_DIMENSIONS
       database: GOLD
       schema: DIMENSIONS
       tables:
         - name: dim_daily_token_prices_by_id
           description: Daily token prices by coingecko_id (externally managed)
   ```
2. Update reference to `{{ source("GOLD_DIMENSIONS", "dim_daily_token_prices_by_id") }}`

**Benefits:**
- ✅ Quick fix (30 minutes)
- ✅ Documents dependency

**Drawbacks:**
- ❌ No true lineage
- ❌ Price updates outside dbt not tracked
- ❌ Can break without warning

**Time Estimate:** 30 minutes

**Status:** 🔴 Blocking production readiness

**Priority:** HIGH

---

### 3. daily_token_prices_by_chain

**Current Usage:**
```sql
-- File: models/core/evm/fact_evm_token_transfers.sql:138
from {{ ref("daily_token_prices_by_chain") }} p
inner join chain_metadata c
    on p.coingecko_id = c.coingecko_id
```

**Purpose:**
- Provides daily token pricing keyed by (coingecko_id, contract_address, chain)
- Used for ERC-20 token USD calculations
- Includes decimals and symbol metadata

**Note:** This uses `ref()` so it **may already be in the dbt project**. Need to verify.

**Validation Steps:**
1. Run `dbt ls --select daily_token_prices_by_chain` to check if model exists
2. If exists: ✅ No action needed
3. If doesn't exist: Follow same migration path as above

**Status:** 🟡 Needs verification

**Priority:** MEDIUM

---

## Migration Strategy

### Phase 1: Immediate (Document External Sources)
**Timeline:** 1 day

1. Create `models/core/evm/sources.yml`
2. Document all external dependencies
3. Update references to use `source()` instead of direct table names
4. Test dbt compilation
5. Document known limitations

**Deliverable:** dbt project compiles and recognizes external dependencies

### Phase 2: Short-term (Migrate Critical Dimensions)
**Timeline:** 1-2 weeks

1. Migrate `dim_events_silver` to nextgen_dbt
   - Create dimension model
   - Add tests (uniqueness, not_null)
   - Update references
   - Validate output

2. Migrate `dim_daily_token_prices_by_id` to nextgen_dbt
   - Create dimension model
   - Add tests (freshness, completeness)
   - Update references
   - Validate pricing calculations

3. Full regression testing
   - Compare outputs before/after migration
   - Validate row counts
   - Spot check calculations

**Deliverable:** core/evm models fully self-contained

### Phase 3: Long-term (Optimize Pricing Architecture)
**Timeline:** 1-2 months

1. Consolidate pricing logic
2. Consider single pricing dimension with coingecko_id as primary key
3. Standardize token_transfers and native_transfers pricing joins
4. Add price data quality tests

**Deliverable:** Unified, optimized pricing architecture

---

## Impact Analysis

### Current Risks

1. **Silent Failures**: External table changes can break models without warning
2. **No Lineage**: Can't track which models depend on which dimensions
3. **Testing Gaps**: Can't write dbt tests on external tables
4. **Deployment Risk**: External tables may not exist in all environments

### Benefits After Migration

1. **Complete Lineage**: Full dbt DAG with all dependencies
2. **Version Control**: Dimension logic tracked in git
3. **Testing**: Can add uniqueness, not_null, freshness tests
4. **Portability**: Works in any environment (dev/staging/prod)
5. **CI/CD**: Dimension changes trigger downstream model builds

---

## Acceptance Criteria

### Phase 1 Complete When:
- [ ] All external dependencies documented in sources.yml
- [ ] All models use source() or ref() (no direct table references)
- [ ] dbt compile succeeds
- [ ] Documentation updated

### Phase 2 Complete When:
- [ ] dim_events_silver migrated to nextgen_dbt
- [ ] dim_daily_token_prices_by_id migrated to nextgen_dbt
- [ ] All models use ref() for dimensions
- [ ] Tests added to dimension models
- [ ] Output validated against legacy
- [ ] No external dependencies remain

### Phase 3 Complete When:
- [ ] Pricing architecture optimized
- [ ] Unified pricing approach across all transfer models
- [ ] Data quality tests in place
- [ ] Documentation complete

---

## Notes

- External dependencies are acceptable for short-term development but block production readiness
- Migration should prioritize dimensions with highest change frequency
- Consider creating a `dimensions/` folder structure to organize dimension models
- Each dimension should have at least basic tests (uniqueness, not_null)
- Price data should have freshness tests (data not older than X days)

## Related Documents

- `SCHEMA_REFERENCE.md` - Core layer schema definitions
- `DESIGN_DECISIONS.md` - Architectural decisions
- `models/dimensions/chains/README.md` - Example of proper dimension structure
