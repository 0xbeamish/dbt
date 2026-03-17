# Stablecoin Pipeline Migration - Current Status

**Date:** 2026-01-10
**Status:** Protocol Contracts Dimension Ready, Special Addresses Extraction In Progress

---

## Executive Summary

The protocol_contracts dimension pipeline **is fully implemented** (RAW→BRONZE→SILVER→GOLD). The stablecoin token contracts (222) and some treasury addresses (2) are already loaded. The remaining work is **extracting and loading special addresses** (bridge and premint addresses) from legacy files.

### What's Complete ✅

1. **Protocol Contracts Pipeline**: RAW→BRONZE→SILVER→GOLD fully implemented
2. **Stablecoin Token Contracts**: 222 contracts loaded with proper classification:
   - `contract_type='token'`
   - `contract_subtype='erc20'`
   - `asset_class='stablecoin'`
3. **Some Treasury Addresses**: 2 addresses loaded (Circle USDC Reserve, Tether Treasury)
4. **Stale Documentation Archived**: Docs proposing separate `dim_stablecoin_*` tables moved to `/archive`

### What's Remaining ⚠️

1. **Bridge Addresses**: 11 addresses identified, need to be added to seed
2. **Premint/Treasury Addresses**: 13+ chain files to extract from

---

## Current Seed Contents

### By Contract Type

| contract_type | Count | Description |
|---------------|-------|-------------|
| token | 222 | Stablecoin ERC-20 contracts |
| treasury | 2 | Reserve/treasury addresses |
| **bridge** | **0** | **Need to add** |

**Total Rows:** 225 (including header)

---

## Identified Special Addresses

### Bridge Addresses (11 Total)

#### Ethereum → Various L2s (9 bridges)
| Bridge Type | Contract Address | Parent Token | Destination | Description |
|-------------|------------------|--------------|-------------|-------------|
| canonical | 0x40ec5b33... | USDT | Polygon | Matic Bridge |
| wormhole | 0x3ee18b22... | USDT | Polygon | Wormhole Bridge |
| canonical | 0x7d495845... | Unknown | Polygon | Unknown Token Bridge |
| axelar | 0x4f449524... | USDT | Polygon | Axelar Bridge |
| canonical | 0xcee284f7... | USDT | Arbitrum | Arbitrum Bridge |
| canonical | 0x99c9fc46... | USDT | Optimism | Optimism Bridge |
| canonical | 0x3154cf16... | USDT | Base | Base Bridge |
| canonical | 0x47ac0fb4... | USDT | BSC | BSC Bridge |
| canonical | 0x6c96de32... | USDT | Unknown | USDT0 Bridge |

#### Arbitrum Bridges (1 bridge)
| Bridge Type | Contract Address | Parent Token | Destination | Description |
|-------------|------------------|--------------|-------------|-------------|
| hypercore | 0x2df1c51e... | USDC | Unknown | Hypercore Bridge |

#### Tron Bridges (1 bridge)
| Bridge Type | Contract Address | Parent Token | Destination | Description |
|-------------|------------------|--------------|-------------|-------------|
| canonical | tt1dyeqxaa... | USDT | BSC | Tron-BSC Bridge |

### Premint/Treasury Addresses (Unknown Total)

Legacy files exist for **13 chains**:
- ethereum (multiple types: unreleased supply, crvUSD pegKeepers, controllers)
- arbitrum
- avalanche
- celo
- kaia
- katana
- near
- polygon
- sei
- solana
- sui
- ton
- tron

**Sample from Ethereum (partial list)**:
| Type | Contract Address | Special Address | Description |
|------|------------------|-----------------|-------------|
| treasury/reserve | 0xdac17f95... | 0x5754284f... | USDT Unreleased Supply |
| treasury/pegkeeper | 0xf939e0a0... | 0x9201da0d... | crvUSD PegKeeper #1 |
| treasury/pegkeeper | 0xf939e0a0... | 0xfb726f57... | crvUSD PegKeeper #2 |
| treasury/controller | 0xf939e0a0... | 0x8472a9a7... | crvUSD Controller #1 |

---

## Next Steps

### Priority 1: Add Bridge Addresses (30 minutes)

The 11 bridge addresses have been extracted and formatted. Need to:
1. Append to `models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`
2. Run `dbt seed --select protocol_contracts_seed --full-refresh`
3. Run `dbt build --select +gold_protocol_contracts --full-refresh`
4. Validate: `SELECT * FROM GOLD.PROTOCOLS_METADATA.protocol_contracts WHERE contract_type = 'bridge'`

### Priority 2: Extract All Premint/Treasury Addresses (2-3 hours)

Need to systematically extract from 13 chain files:
1. Create Python extraction script (similar to stablecoin contract extraction)
2. Parse all `fact_*_stablecoin_premint_addresses.sql` files
3. Map to proper classification:
   - Unreleased supply → `contract_type='treasury', contract_subtype='reserve'`
   - PegKeepers → `contract_type='treasury', contract_subtype='pegkeeper'`
   - Controllers → `contract_type='treasury', contract_subtype='controller'`
4. Generate CSV rows with proper schema

### Priority 3: Verify Completeness (30 minutes)

1. Query gold table to verify counts:
   ```sql
   SELECT
       contract_type,
       contract_subtype,
       asset_class,
       COUNT(*) as count
   FROM GOLD.PROTOCOLS_METADATA.protocol_contracts
   WHERE is_current = true
   GROUP BY 1, 2, 3
   ORDER BY 1, 2, 3;
   ```

2. Expected results:
   - tokens/erc20/stablecoin: 222
   - bridge/(various): ~11
   - treasury/(various): ~50-100 (estimate)

3. Validate parent-child relationships:
   ```sql
   -- All bridges should have parent contracts
   SELECT *
   FROM GOLD.PROTOCOLS_METADATA.protocol_contracts
   WHERE contract_type = 'bridge'
       AND parent_contract_address IS NULL;
   -- Should return 0 rows
   ```

---

## Recommended Approach

### Option A: Manual CSV Append (Quick for Bridges)

For the 11 bridge addresses, could manually append to CSV since they're already formatted.

**Pros**: Fast (30 min)
**Cons**: Doesn't scale to 13 chain premint extraction

### Option B: Python Extraction Script (Recommended)

Create comprehensive extraction script to handle both bridges AND premints:
1. Parse all `fact_*_stablecoin_bridge_addresses.sql` files
2. Parse all `fact_*_stablecoin_premint_addresses.sql` files
3. Generate complete seed CSV rows
4. Append to existing seed

**Pros**: Scalable, auditable, repeatable
**Cons**: Takes 2-3 hours to build and test

### Option C: Hybrid Approach (Recommended for Now)

1. **Now**: Manually add 11 bridge addresses to CSV (30 min)
2. **Next**: Build Python script for premint extraction (2-3 hours)
3. **Then**: Run full seed refresh

---

## Files Ready for Immediate Use

### Bridge Addresses CSV (Ready to Append)

Located at: `/tmp/bridge_addresses.csv` (from extraction script output)

Can be appended directly to:
`/Users/chris/Projects/dbt/nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`

---

## Questions to Resolve

### 1. Unknown Parent Contract
- **Issue**: One Ethereum bridge (0x7d495845...) has unknown parent token (0xdc035d45...)
- **Action**: Need to identify what stablecoin this is
- **Impact**: Low - can mark as `protocol_code='unknown'` for now

### 2. Unknown Destinations
- **Issue**: USDT0 bridge (0x6c96de32...) and Arbitrum Hypercore bridge have unknown destinations
- **Action**: Research or mark as `destination_chain='unknown'`
- **Impact**: Low - doesn't block implementation

### 3. Premint Classification
- **Issue**: Multiple types of premint addresses (reserve, pegkeeper, controller)
- **Action**: Map to proper `contract_subtype` values
- **Impact**: Medium - affects filtering and metrics

---

## Testing Strategy

### After Loading Bridge Addresses

```sql
-- Test 1: Verify all bridges loaded
SELECT
    chain,
    contract_subtype,
    destination_chain,
    COUNT(*) as count
FROM GOLD.PROTOCOLS_METADATA.protocol_contracts
WHERE contract_type = 'bridge'
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- Expected: 9 ethereum, 1 arbitrum, 1 tron

-- Test 2: Verify parent-child links
SELECT
    b.contract_address as bridge_address,
    b.parent_contract_address as token_address,
    t.token_symbol,
    b.destination_chain
FROM GOLD.PROTOCOLS_METADATA.protocol_contracts b
LEFT JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts t
    ON b.parent_contract_address = t.contract_address
    AND b.chain = t.chain
WHERE b.contract_type = 'bridge'
    AND b.is_current = true;

-- Expected: All rows should have token_symbol populated
```

### After Loading All Special Addresses

```sql
-- Test 3: Special address counts per chain
SELECT
    chain,
    contract_type,
    contract_subtype,
    COUNT(*) as count
FROM GOLD.PROTOCOLS_METADATA.protocol_contracts
WHERE contract_type IN ('bridge', 'treasury')
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- Test 4: Stablecoin transfers with bridge classification
SELECT
    tt.transaction_hash,
    tt.from_address,
    tt.to_address,
    tt.amount_native,
    CASE
        WHEN bridge_from.contract_address IS NOT NULL THEN 'bridge_mint'
        WHEN bridge_to.contract_address IS NOT NULL THEN 'bridge_burn'
        ELSE 'regular_transfer'
    END as transfer_classification
FROM CORE.EVM.fact_evm_token_transfers tt
LEFT JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts bridge_from
    ON tt.from_address = bridge_from.contract_address
    AND bridge_from.contract_type = 'bridge'
    AND bridge_from.is_current = true
LEFT JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts bridge_to
    ON tt.to_address = bridge_to.contract_address
    AND bridge_to.contract_type = 'bridge'
    AND bridge_to.is_current = true
WHERE tt.block_date = '2024-12-31'
LIMIT 100;
```

---

## Success Criteria

### Phase 1: Bridge Addresses Complete
- ✅ 11 bridge addresses in `GOLD.PROTOCOLS_METADATA.protocol_contracts`
- ✅ All bridges have `parent_contract_address` populated
- ✅ Test queries show proper bridge classification

### Phase 2: Premint Addresses Complete
- ✅ All premint/treasury addresses from 13 chains extracted
- ✅ Proper classification (reserve, pegkeeper, controller)
- ✅ Parent-child relationships established

### Phase 3: Ready for Stablecoin Pipeline Migration
- ✅ Complete protocol_contracts dimension (tokens + bridges + treasuries)
- ✅ Test queries validate mint/burn/bridge classification logic
- ✅ No missing parent contracts or broken relationships

---

## Related Documentation

- [DIMENSIONS.md](../overview/DIMENSIONS.md) - Protocol contracts schema and usage
- [LEGACY_STABLECOIN_PIPELINE_COMPREHENSIVE_EVALUATION.md](./LEGACY_STABLECOIN_PIPELINE_COMPREHENSIVE_EVALUATION.md) - Analysis of what needs to be migrated
- [STABLECOIN_CONTRACT_EXTRACTION_SUMMARY.md](./STABLECOIN_CONTRACT_EXTRACTION_SUMMARY.md) - How stablecoin tokens were extracted
- [archive/](./archive/) - Outdated proposals for separate dimension tables

---

**Last Updated:** 2026-01-10
**Next Review:** After bridge addresses loaded
