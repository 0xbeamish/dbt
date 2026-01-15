# Protocol Dimensions - Phase 3 Architecture Enhancements Complete ✅

**Date:** 2026-01-07
**Status:** Code Changes Complete - Testing Required
**Branch:** feature/next-gen-stablecoin-phase-1
**Previous Work:** Phase 2 completed earlier today

---

## Executive Summary

Phase 3 implements critical architecture improvements based on PR review feedback and user requirements:

1. **Renamed all IDs to `artemis_*` prefix** for consistency with chains dimension
2. **Added `protocol_name` denormalization** to child dimensions for query convenience
3. **Added `asset_class` field** to categorize contracts (stablecoin, governance_token, etc.)
4. **Reorganized column ordering** to eliminate "dimension jumping" and improve readability
5. **Fixed PR review issues** in extraction script (hardcoded paths, documented duplicate mappings)

---

## What Changed in Phase 3

### 1. Consistent Naming with `artemis_` Prefix ⚡

**Problem:** Inconsistent naming across dimensions - chains used `artemis_chain_id` but protocols used `protocol_id`

**Solution:** Renamed all surrogate keys to use `artemis_` prefix:

| Dimension | Old Name | New Name |
|-----------|----------|----------|
| **Protocols** | `protocol_id` | `artemis_protocol_id` |
| **Protocol Contracts** | `contract_id` | `artemis_protocol_contract_id` |
| **Protocol Contracts** | `contract_sk` | `protocol_contract_sk` |

**Impact:**
- ✅ Full consistency with chains dimension (`artemis_chain_id`)
- ✅ Clearly distinguishes Artemis internal IDs from external IDs (coingecko_id, defillama_protocol_id)
- ✅ Makes FK relationships more obvious

### 2. Protocol Name Denormalization 📝

**Problem:** Users need human-readable protocol names but had to JOIN to protocols dimension

**Added to child dimensions:**
- `protocol_contracts` → Added `protocol_name` field
- `protocol_special_addresses` → Added `protocol_name` field

**Implementation:**
```sql
-- In bronze layer
protocols_lookup as (
    select
        protocol_code,
        artemis_protocol_id,
        protocol_name  -- NEW!
    from {{ ref("gold_protocols") }}
    where is_current = true
)

select
    ...
    p.artemis_protocol_id,
    p.protocol_code,
    p.protocol_name,  -- Denormalized for convenience
    ...
```

**Benefits:**
- ✅ No JOIN required for basic protocol display
- ✅ Matches user mental model (they want to see "Circle", not "circle")
- ✅ Minimal cost (protocol names rarely change)

### 3. Asset Class Classification 🏷️

**Problem:** No way to distinguish stablecoins from other contract types

**Added field:** `asset_class` in protocol_contracts

**Current values:** `stablecoin` (all 222 existing contracts)

**Future values:**
- `governance_token`
- `lp_token` (liquidity pool tokens)
- `wrapped_token`
- `yield_bearing`
- `rwa` (real-world assets)

**Implementation:**
- Added to seed CSV: column inserted after `contract_subtype`
- Added to extraction script: Automatically sets `asset_class='stablecoin'`
- Added to bronze/silver/gold layers: Full passthrough
- Added to attribute_hash: Change detection includes asset_class

### 4. Column Reorganization - Architecture First 📋

**Problem:** Column order was "jumping" between dimensions (protocol → chain → protocol → chain)

**New Pattern:**
```
artemis_protocol_contract_id  →  Immutable SK
artemis_chain_id, chain, vm_type  →  Chain dimension (grouped)
contract_address  →  Natural key
artemis_protocol_id, protocol_code, protocol_name  →  Protocol dimension (grouped)
contract_type, contract_subtype, asset_class, description  →  Classification
...remaining fields in logical order
```

**Benefits:**
- ✅ No jumping between dimensions
- ✅ Related fields grouped together
- ✅ Logical reading flow: where → what → who → classification
- ✅ Natural keys follow their FK dimensions

### 5. Extraction Script Fixes 🐛

**Fixed Issues from PR Review:**

a) **Hardcoded file paths** (CRITICAL - would fail in CI/CD):
```python
# OLD (hardcoded):
base_path = Path('/Users/chris/Projects/dbt')

# NEW (relative from script):
script_dir = Path(__file__).parent
base_path = script_dir.parent  # nextgen_dbt/
repo_root = base_path.parent   # repository root
```

b) **Documented duplicate protocol mappings**:
```python
# Added comprehensive header documentation:
# NOTE: Multiple tokens can map to the same protocol (intentional):
# - Protocols may issue multiple stablecoins (USDC/EURC → circle)
# - Different capitalizations (USDe/USDE → ethena)
# - Protocol variations (FRAX/FRXUSD → frax)
```

c) **Added inline comments** for all duplicate mappings (11 protocols with multiple tokens)

---

## Files Modified

### Protocols Dimension (3 files)
```
models/dimensions/protocols/
├── bronze/bronze_protocols.sql           # protocol_id → artemis_protocol_id
├── silver/silver_protocols.sql           # All references updated
└── gold/gold_protocols.sql               # All references updated
```

### Protocol Contracts Dimension (4 files)
```
models/dimensions/protocol_contracts/
├── bronze/bronze_protocol_contracts.sql  # Major reorganization:
│                                          # - contract_id → artemis_protocol_contract_id
│                                          # - protocol_id → artemis_protocol_id
│                                          # - Added protocol_name from JOIN
│                                          # - Added asset_class field
│                                          # - Reorganized all columns
├── silver/silver_protocol_contracts.sql  # Updated:
│                                          # - All ID references
│                                          # - Added asset_class to attribute_hash
│                                          # - contract_sk → protocol_contract_sk
│                                          # - Reorganized columns
├── gold/gold_protocol_contracts.sql      # Updated with new column order
└── seeds/protocol_contracts_seed.csv     # Added asset_class column (222 rows)
```

### Protocol Special Addresses Dimension (3 files)
```
models/dimensions/protocol_special_addresses/
├── bronze/bronze_protocol_special_addresses.sql  # protocol_id → artemis_protocol_id
│                                                  # Added protocol_name
├── silver/silver_protocol_special_addresses.sql  # Updated references
└── gold/gold_protocol_special_addresses.sql      # Updated references
```

### Scripts (1 file)
```
dbt_scripts/
└── extract_stablecoin_contracts.py       # Fixed:
                                           # - Hardcoded paths → relative
                                           # - Documented duplicate mappings
                                           # - Added asset_class='stablecoin'
```

### Documentation (1 file)
```
documentation/analyses/
└── PROTOCOL_DIMENSIONS_PHASE_3_SUMMARY.md  # This file
```

---

## Column Order Reference

### protocol_contracts Final Column Order

```sql
-- Position 1: IMMUTABLE SURROGATE KEY
artemis_protocol_contract_id

-- Positions 2-4: CHAIN DIMENSION
artemis_chain_id,
chain,
vm_type,

-- Position 5: CONTRACT NATURAL KEY
contract_address,

-- Positions 6-8: PROTOCOL DIMENSION
artemis_protocol_id,
protocol_code,
protocol_name,

-- Positions 9-12: CONTRACT CLASSIFICATION
contract_type,
contract_subtype,
asset_class,
description,

-- Positions 13-15: TOKEN-SPECIFIC FIELDS
token_symbol,
token_name,
decimals,

-- Positions 16-19: DEPLOYMENT INFORMATION
deployment_block,
deployment_date,
deployment_tx_hash,
deployer_address,

-- Positions 20-21: CONTRACT METADATA
is_proxy,
implementation_address,

-- Positions 22-24: STATUS FIELDS
is_active,
deprecated_date,
replacement_contract_id,

-- Positions 25-27: SCD TYPE 2 FIELDS
effective_start_ts,
effective_end_ts,
is_current,

-- Positions 28-32: AUDIT METADATA
source_system,
source_identifier,
first_observed_run_id,
ingested_at,
updated_at,

-- Positions 33-35: TECHNICAL FIELDS (Always Last)
change_id,
protocol_contract_sk,
attribute_hash
```

---

## Breaking Changes ⚠️

### 1. ID Field Renames (HIGH IMPACT)

| Table | Old Field | New Field |
|-------|-----------|-----------|
| protocols | `protocol_id` | `artemis_protocol_id` |
| protocol_contracts | `contract_id` | `artemis_protocol_contract_id` |
| protocol_contracts | `protocol_id` | `artemis_protocol_id` |
| protocol_contracts | `contract_sk` | `protocol_contract_sk` |
| protocol_special_addresses | `protocol_id` | `artemis_protocol_id` |

**Queries that will break:**
- Any query referencing `protocol_id` directly
- Any query referencing `contract_id` directly
- Any FK joins using old field names

**Migration:**
```sql
-- OLD
SELECT * FROM protocols WHERE protocol_id = 'abc123'
SELECT * FROM protocol_contracts WHERE contract_id = 'def456'

-- NEW
SELECT * FROM protocols WHERE artemis_protocol_id = 'abc123'
SELECT * FROM protocol_contracts WHERE artemis_protocol_contract_id = 'def456'
```

### 2. New Fields Added

| Table | New Field | Type | Nullable |
|-------|-----------|------|----------|
| protocol_contracts | `asset_class` | VARCHAR | Yes |
| protocol_contracts | `protocol_name` | VARCHAR | Yes |
| protocol_special_addresses | `protocol_name` | VARCHAR | Yes |

### 3. Column Order Changed

**Impact:** SELECT * queries will return columns in different order

**Not a breaking change if:** Queries use explicit column names

---

## Testing Required

### Unit Tests
```bash
# Test protocols dimension
dbt run --select protocols+ --full-refresh --vars '{"allow_full_refresh_protected": true}'
dbt test --select protocols+

# Test protocol_contracts dimension
dbt seed --select protocol_contracts_seed --full-refresh
dbt run --select protocol_contracts+ --full-refresh --vars '{"allow_full_refresh_protected": true}'
dbt test --select protocol_contracts+

# Test protocol_special_addresses dimension
dbt run --select protocol_special_addresses+ --full-refresh --vars '{"allow_full_refresh_protected": true}'
dbt test --select protocol_special_addresses+
```

### Validation Queries

**1. Verify artemis_protocol_id is immutable:**
```sql
SELECT
    protocol_code,
    artemis_protocol_id,
    COUNT(*) as version_count
FROM gold.protocols_metadata.protocols
GROUP BY protocol_code, artemis_protocol_id
HAVING COUNT(DISTINCT artemis_protocol_id) > 1;
-- Expected: 0 rows
```

**2. Verify FK relationships:**
```sql
-- Check contracts → protocols FK
SELECT pc.artemis_protocol_contract_id, pc.artemis_protocol_id
FROM gold.protocols_metadata.protocol_contracts pc
LEFT JOIN gold.protocols_metadata.protocols p
    ON pc.artemis_protocol_id = p.artemis_protocol_id
    AND p.is_current = true
WHERE pc.is_current = true AND p.artemis_protocol_id IS NULL;
-- Expected: 0 rows
```

**3. Verify protocol_name denormalization:**
```sql
-- Check that protocol_name matches protocols table
SELECT
    pc.protocol_code,
    pc.protocol_name as contracts_name,
    p.protocol_name as protocols_name
FROM gold.protocols_metadata.protocol_contracts pc
INNER JOIN gold.protocols_metadata.protocols p
    ON pc.artemis_protocol_id = p.artemis_protocol_id
    AND p.is_current = true
WHERE pc.is_current = true
  AND pc.protocol_name <> p.protocol_name;
-- Expected: 0 rows
```

**4. Verify asset_class populated:**
```sql
SELECT asset_class, COUNT(*) as count
FROM gold.protocols_metadata.protocol_contracts
WHERE is_current = true
GROUP BY asset_class;
-- Expected: stablecoin | 222
```

**5. Verify column order:**
```sql
SELECT column_name, ordinal_position
FROM information_schema.columns
WHERE table_schema = 'PROTOCOLS_METADATA'
  AND table_name = 'PROTOCOL_CONTRACTS'
ORDER BY ordinal_position
LIMIT 10;
-- Verify: artemis_protocol_contract_id at position 1
-- Verify: artemis_chain_id at position 2
-- Verify: contract_address at position 5
-- Verify: artemis_protocol_id at position 6
```

---

## Next Steps

### Immediate (This PR)
1. ✅ **Code changes complete** - All SQL files updated
2. ⏳ **Update schema.yml files** - Add new field descriptions
3. ⏳ **Update README.md files** - Document new fields and examples
4. ⏳ **Update PR_SUMMARY.md** - Add Phase 3 changes
5. ⏳ **Run full test suite** - Validate all changes
6. ⏳ **Manual QA** - Run validation queries above

### Post-Merge
1. Update downstream models referencing old field names
2. Create migration guide for external consumers
3. Add clustering keys (recommended in Phase 2 doc)
4. Expand contract coverage beyond stablecoins

---

## Success Metrics

### Code Quality ✅
- Consistent naming across all dimensions
- No hardcoded paths in extraction script
- Comprehensive inline documentation
- Clear column organization pattern

### Data Quality (To Validate)
- [ ] Zero FK violations
- [ ] Zero duplicate current versions
- [ ] All asset_class values populated
- [ ] protocol_name matches parent dimension

### Architecture Quality ✅
- Full alignment with chains dimension naming
- Denormalization for user convenience
- Extensible asset_class taxonomy
- Logical column grouping

---

## References

### Previous Phase Documentation
- **Phase 1:** PROTOCOL_DIMENSIONS_IMPLEMENTATION_COMPLETE.md (2026-01-05)
- **Phase 2:** PROTOCOL_DIMENSIONS_PHASE_2_COMPLETION.md (2026-01-07 earlier)
- **Phase 3:** This document

### Code Locations
- **Protocols:** `/models/dimensions/protocols/`
- **Protocol Contracts:** `/models/dimensions/protocol_contracts/`
- **Protocol Special Addresses:** `/models/dimensions/protocol_special_addresses/`
- **Extraction Script:** `/dbt_scripts/extract_stablecoin_contracts.py`

---

**Document Version:** 1.0
**Last Updated:** 2026-01-07
**Status:** Code Complete - Awaiting Testing
**Maintained By:** Data Engineering Team
