# Protocol Dimensions Refactor - Current Status

**Date:** 2026-01-05
**Status:** Phase 1 Complete, Ready for Phase 2

---

## Key Design Decisions

### 1. Remove `dim_` Prefix ✅
**Decision:** Modern naming convention without `dim_` prefix

**Before:**
- `dim_applications`
- `dim_protocol_contracts`
- `dim_protocol_special_addresses`
- `dim_chains`

**After:**
- `applications` → `protocols`
- `protocol_contracts` (no dim_)
- `protocol_special_addresses` (no dim_)
- `chains` (already correct)

### 2. Natural Keys in Seeds ✅
**Decision:** Seeds use human-readable natural keys, surrogate keys generated via JOIN

**Seeds contain:**
```csv
protocol,chain,vm_type,contract_address,...
circle,ethereum,evm,0xa0b86991c...,
```

**BRONZE generates:**
```sql
-- Join to chains for authoritative artemis_chain_id
SELECT
    pc.protocol,
    pc.chain,
    pc.vm_type,
    dc.artemis_chain_id,  -- From chains (single source of truth)
    concat(dc.artemis_chain_id, ':', lower(pc.contract_address)) as contract_id
FROM protocol_contracts_seed pc
JOIN chains dc
    ON pc.chain = dc.chain
    AND pc.vm_type = dc.vm_type
    AND dc.is_current = true
```

**Benefits:**
- ✅ Single source of truth for `artemis_chain_id`
- ✅ No drift if surrogate key formula changes
- ✅ JOIN validates chain exists
- ✅ Human-readable seeds

### 3. Dependency Order ✅
**Decision:** Build protocols FIRST, then child tables

**Order:**
1. **protocols** (parent) - Must exist first
2. **protocol_contracts** (child) - FK to protocols
3. **protocol_special_addresses** (child) - FK to protocols

---

## Phase 1: Complete ✅

**Accomplished:**
- ✅ Schema specification for all 3 tables
- ✅ Natural key design documented
- ✅ 222 stablecoin contracts extracted from 19 chains
- ✅ Zero unmapped symbols (added Mento for Celo currencies)
- ✅ Refactor plan updated (no `dim_` prefix)
- ✅ protocol_contracts_seed.csv generated

**Files Created:**
- `/documentation/plans/PROTOCOL_DIMENSIONS_SCHEMA_SPECIFICATION.md`
- `/documentation/analyses/STABLECOIN_CONTRACT_EXTRACTION_SUMMARY.md`
- `/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`
- `/dbt_scripts/extract_stablecoin_contracts.py`
- `/documentation/plans/APPLICATIONS_TO_PROTOCOLS_REFACTOR_PLAN.md` (updated)

**Extraction Results:**
- Total contracts: 222
- Chains: 19 (ethereum: 64, bsc: 23, arbitrum: 21, etc.)
- Top protocols: Circle (27), Tether (20), Mento (12), BlackRock (8)
- Mento protocol: 12 Celo currency stablecoins (cUSD, cEUR, cREAL, etc.)

---

## Next Steps (Phase 2-4)

### Option A: Refactor applications → protocols FIRST (Recommended)

**Why:** protocol_contracts has FK to protocols.protocol_id, so protocols must exist first

**Steps:**
1. **Rename directory and files** (Phase 3)
   - `mv applications/ → protocols/`
   - `mv dim_applications_seed.csv → protocols_seed.csv`
   - `mv dim_applications.sql → protocols.sql`
   - Update all `{{ ref() }}` calls

2. **Update schema** (Phase 2 & 4)
   - Add new columns to seeds: `protocol_type`, `aliases`, `protocol_name_clean`, etc.
   - Update RAW: Parse JSON aliases
   - Update BRONZE: Normalize protocol_name_clean
   - Update SILVER: Add new fields to attribute_hash
   - Update GOLD: Rename fields, add new columns

3. **Test and validate**
   - Verify SCD Type 2 still works
   - Check backward compatibility
   - Validate new fields populated

### Option B: Build protocol_contracts pipeline FIRST

**Why:** Demonstrates natural key + JOIN pattern, validates design

**Steps:**
1. **Create directory structure**
   - `models/dimensions/protocol_contracts/raw/`
   - `models/dimensions/protocol_contracts/bronze/`
   - `models/dimensions/protocol_contracts/silver/`
   - `models/dimensions/protocol_contracts/gold/`

2. **Build RAW layer**
   - Read seed CSV
   - Minimal transformations

3. **Build BRONZE layer with JOIN**
   - JOIN to chains for artemis_chain_id
   - Generate contract_id
   - Validate FK relationships

4. **Build SILVER/GOLD layers**
   - SCD Type 2 change detection
   - Attribute hash computation

---

## Recommendation

**Start with Option A: Refactor applications → protocols**

**Rationale:**
1. ✅ protocols is parent table (dependency requirement)
2. ✅ Existing pipeline works - just needs schema enhancement
3. ✅ Lower risk - evolutionary change vs revolutionary
4. ✅ Can test protocols independently before adding children
5. ✅ 222 contracts ready to load once protocols exists

**Timeline:**
- Phase 2-3 (Rename + Directory): 1-2 days
- Phase 4 (Schema Implementation): 3-5 days
- Phase 5 (Testing): 1-2 days
- **Total: ~1 week to working protocols dimension**

Then build protocol_contracts (2-3 days) and protocol_special_addresses (2-3 days).

---

## Questions for User

1. **Confirm order:** Start with applications → protocols refactor?
2. **Backward compatibility:** Keep `dim_applications` as view for 90 days?
3. **Legacy mapping:** Use `legacy_artemis_application_id` field to map back to old `dim_all_apps_gold`?
4. **Seed enhancement:** Should we enhance the existing applications seed with aliases/protocol_type before or after rename?

---

## References

- **Refactor Plan:** `/documentation/plans/APPLICATIONS_TO_PROTOCOLS_REFACTOR_PLAN.md`
- **Schema Spec:** `/documentation/plans/PROTOCOL_DIMENSIONS_SCHEMA_SPECIFICATION.md`
- **Extraction Summary:** `/documentation/analyses/STABLECOIN_CONTRACT_EXTRACTION_SUMMARY.md`
- **Existing Code:** `/models/dimensions/applications/`
- **Seed CSV:** `/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`

---

**Status:** Ready to begin Phase 2 (applications → protocols refactor)
**Next Action:** Confirm approach with user, then begin renaming + schema enhancement
