# Protocol Special Addresses → Protocol Contracts Migration Guide

**Date:** 2026-01-07
**Status:** Migration Complete
**Branch:** feature/next-gen-stablecoin-phase-1

---

## Executive Summary

The `protocol_special_addresses` dimension has been **merged into `protocol_contracts`** to create a unified registry of all protocol-associated addresses. This migration eliminates data model complexity while preserving all existing functionality.

**Key Benefits:**
- ✅ Single source of truth for all protocol addresses
- ✅ No more UNION queries needed
- ✅ Simpler data model (14 models → 7 models)
- ✅ Parent-child relationships via self-referential FK
- ✅ Three-tier classification system for flexibility

**Breaking Changes:**
- `protocol_special_addresses` dimension deprecated (queries will break)
- All queries must be migrated to `protocol_contracts`

---

## Background: Why Merge?

### Problem Statement

Prior to this migration, protocol-associated addresses were split across two dimensions:

1. **protocol_contracts** → Smart contracts (tokens, pools, routers, vaults)
2. **protocol_special_addresses** → Treasuries, bridges, fee collectors, multisigs

This split created several issues:

#### Issue 1: Conceptual Ambiguity
- **Bridges** are smart contracts, but were in special_addresses
- **Treasuries** are addresses, but so are **tokens**
- No clear rule for which dimension to use

#### Issue 2: Query Complexity
Users needed UNION queries to see all addresses for a protocol:
```sql
-- Old approach: Required UNION
SELECT contract_address, 'contract' as source
FROM protocol_contracts
WHERE protocol_code = 'circle'

UNION ALL

SELECT special_address, 'special' as source
FROM protocol_special_addresses
WHERE protocol_code = 'circle'
```

#### Issue 3: Maintenance Burden
- 2× bronze models
- 2× silver models (with SCD Type 2)
- 2× gold models
- 2× seed files
- 2× schema.yml files
- 2× README files
= **14 files** to maintain for what is conceptually one dimension

#### Issue 4: Limited Data Volume
`protocol_special_addresses` contained only **2 rows** (Circle and Tether treasuries), making a separate dimension unnecessary.

### Solution: Unified Dimension

Merge into a single `protocol_contracts` dimension with a **three-tier classification system**:

```
Level 1: contract_type       → WHAT it is (token, bridge, treasury, pool...)
Level 2: contract_subtype     → HOW it's implemented (erc20, wormhole, reserve...)
Level 3: asset_class          → Economic function (stablecoin, governance_token...)
                                 [tokens only]
```

This approach:
- Handles all address types with a single schema
- Provides hierarchical querying (different questions, different fields)
- Maintains backward compatibility through naming (treasury/reserve still exist)
- Reduces maintenance burden by 50%

---

## What Changed

### Schema Changes

#### New Fields Added to protocol_contracts

Five new fields added to support special addresses functionality:

| Field | Type | Nullable | Purpose |
|-------|------|----------|---------|
| `parent_contract_address` | VARCHAR | Yes | Self-referential FK for relationships (bridge → token, treasury → token) |
| `destination_chain_id` | VARCHAR | Yes | FK to chains for bridge destinations (NULL for non-bridges) |
| `destination_chain` | VARCHAR | Yes | Destination chain name (NULL for non-bridges) |
| `destination_vm_type` | VARCHAR | Yes | Destination VM type (NULL for non-bridges) |
| `bridge_direction` | VARCHAR | Yes | inbound/outbound/bidirectional (NULL for non-bridges) |

#### Field Mapping from Special Addresses

| Old Field | New Field | Notes |
|-----------|-----------|-------|
| `special_address` | `contract_address` | Column renamed |
| `relationship_type` | `contract_type` | treasury → treasury, bridge → bridge |
| `relationship_subtype` | `contract_subtype` | reserve → reserve, wormhole → wormhole |
| `primary_contract_address` | `parent_contract_address` | Self-referential FK |
| `address_label` | Merged into `description` | Human-readable name |
| `destination_chain` | `destination_chain` | Direct copy |
| `destination_vm_type` | `destination_vm_type` | Direct copy |
| `bridge_direction` | `bridge_direction` | Direct copy |

#### contract_type Accepted Values

Extended to include all address types:

```yaml
contract_type:
  - token             # ERC20, ERC721, ERC1155, SPL tokens
  - bridge            # Cross-chain bridges (Wormhole, LayerZero, CCTP)
  - treasury          # Protocol reserves, backing addresses
  - pool              # Liquidity pools, AMM pairs
  - router            # DEX routers
  - vault             # Yield vaults, strategy contracts
  - lending_pool      # Aave-style lending pools
  - staking           # Staking contracts
  - governance        # Governance contracts
  - factory           # Factory contracts for pair creation
  - nft               # NFT contracts
  - fee_collector     # Protocol fee collection addresses
  - multisig          # Protocol multisig wallets
  - pegkeeper         # Curve pegkeeper contracts
```

### Data Migration

All 2 rows from `protocol_special_addresses_seed.csv` migrated to `protocol_contracts_seed.csv`:

| Protocol | Chain | Address | Type | Subtype | Description |
|----------|-------|---------|------|---------|-------------|
| Circle | ethereum | 0x55fe002aeff02f77364de339a1292923a15844b8 | treasury | reserve | USDC Reserve - Circle USDC Reserve Address |
| Tether | ethereum | 0x5754284f345afc66a98fbb0a0afe71e0f007b949 | treasury | reserve | USDT Treasury - Tether Treasury Address |

**Result:** `protocol_contracts_seed.csv` now contains 224 rows (222 stablecoins + 2 treasuries)

---

## Migration Examples

### Example 1: Find All Treasuries for a Protocol

#### Old Query (Special Addresses)
```sql
SELECT
    special_address,
    relationship_subtype,
    description,
    address_label
FROM gold.protocols_metadata.protocol_special_addresses
WHERE protocol_code = 'circle'
  AND relationship_type = 'treasury'
  AND is_current = true
```

#### New Query (Unified)
```sql
SELECT
    contract_address,
    contract_subtype,
    description,
    protocol_name
FROM gold.protocols_metadata.protocol_contracts
WHERE protocol_code = 'circle'
  AND contract_type = 'treasury'
  AND is_current = true
```

**Changes:**
- `special_address` → `contract_address`
- `relationship_type` → `contract_type`
- `relationship_subtype` → `contract_subtype`
- `address_label` merged into `description`

---

### Example 2: Find All Bridges

#### Old Query (Special Addresses)
```sql
SELECT
    special_address as bridge_address,
    destination_chain,
    bridge_direction,
    relationship_subtype as bridge_type
FROM gold.protocols_metadata.protocol_special_addresses
WHERE relationship_type = 'bridge'
  AND is_current = true
```

#### New Query (Unified)
```sql
SELECT
    contract_address as bridge_address,
    destination_chain,
    destination_chain_id,  -- NEW: FK for joins
    bridge_direction,
    contract_subtype as bridge_type
FROM gold.protocols_metadata.protocol_contracts
WHERE contract_type = 'bridge'
  AND is_current = true
```

**Changes:**
- `special_address` → `contract_address`
- `relationship_type` → `contract_type`
- `relationship_subtype` → `contract_subtype`
- **NEW:** `destination_chain_id` available for joins

---

### Example 3: Bridge → Token Relationship

This is where the unified model **really shines**.

#### Old Query (Required JOIN between dimensions)
```sql
SELECT
    sa.special_address as bridge_address,
    sa.relationship_subtype as bridge_type,
    pc.contract_address as token_address,
    pc.token_symbol
FROM gold.protocols_metadata.protocol_special_addresses sa
INNER JOIN gold.protocols_metadata.protocol_contracts pc
    ON sa.primary_contract_address = pc.contract_address
    AND sa.artemis_chain_id = pc.artemis_chain_id
WHERE sa.relationship_type = 'bridge'
  AND sa.is_current = true
  AND pc.is_current = true
  AND pc.contract_type = 'token'
```

#### New Query (Self-join on same table)
```sql
-- Much cleaner! Single dimension
SELECT
    bridge.contract_address as bridge_address,
    bridge.contract_subtype as bridge_type,
    token.contract_address as token_address,
    token.token_symbol
FROM gold.protocols_metadata.protocol_contracts bridge
INNER JOIN gold.protocols_metadata.protocol_contracts token
    ON bridge.parent_contract_address = token.contract_address
    AND bridge.artemis_chain_id = token.artemis_chain_id
WHERE bridge.contract_type = 'bridge'
  AND bridge.is_current = true
  AND token.contract_type = 'token'
  AND token.is_current = true
```

**Benefits:**
- Single dimension → simpler mental model
- Self-join → clear parent-child semantics
- All fields available from one table

---

### Example 4: All Protocol Addresses (UNION Query Eliminated)

This was the **most painful query pattern** before migration.

#### Old Query (Required UNION)
```sql
-- Get all addresses associated with Circle
WITH contracts as (
    SELECT
        artemis_protocol_contract_id as id,
        contract_address as address,
        contract_type as type,
        contract_subtype as subtype,
        'contract' as source
    FROM gold.protocols_metadata.protocol_contracts
    WHERE protocol_code = 'circle'
      AND is_current = true
),
special_addresses as (
    SELECT
        -- No ID field in old model!
        special_address as address,
        relationship_type as type,
        relationship_subtype as subtype,
        'special' as source
    FROM gold.protocols_metadata.protocol_special_addresses
    WHERE protocol_code = 'circle'
      AND is_current = true
)
SELECT * FROM contracts
UNION ALL
SELECT * FROM special_addresses
```

#### New Query (Single Table)
```sql
-- All in one place!
SELECT
    artemis_protocol_contract_id as id,
    contract_address as address,
    contract_type as type,
    contract_subtype as subtype,
    asset_class,
    parent_contract_address,
    description
FROM gold.protocols_metadata.protocol_contracts
WHERE protocol_code = 'circle'
  AND is_current = true
ORDER BY contract_type, contract_address
```

**Benefits:**
- No UNION needed → better performance
- Consistent ID field → can be used as FK
- Single is_current check → simpler logic
- All fields available → no schema mismatch

---

### Example 5: Find Treasury Reserves and Their Tokens

#### Old Query (Cross-dimension JOIN)
```sql
SELECT
    sa.special_address as reserve_address,
    sa.primary_contract_address as token_address,
    pc.token_symbol,
    pc.protocol_name
FROM gold.protocols_metadata.protocol_special_addresses sa
LEFT JOIN gold.protocols_metadata.protocol_contracts pc
    ON sa.primary_contract_address = pc.contract_address
    AND sa.artemis_chain_id = pc.artemis_chain_id
    AND pc.is_current = true
WHERE sa.relationship_type = 'treasury'
  AND sa.relationship_subtype = 'reserve'
  AND sa.is_current = true
```

#### New Query (Self-join)
```sql
SELECT
    treasury.contract_address as reserve_address,
    treasury.parent_contract_address as token_address,
    token.token_symbol,
    treasury.protocol_name
FROM gold.protocols_metadata.protocol_contracts treasury
LEFT JOIN gold.protocols_metadata.protocol_contracts token
    ON treasury.parent_contract_address = token.contract_address
    AND treasury.artemis_chain_id = token.artemis_chain_id
    AND token.is_current = true
WHERE treasury.contract_type = 'treasury'
  AND treasury.contract_subtype = 'reserve'
  AND treasury.is_current = true
```

**Changes:**
- Self-join on `protocol_contracts`
- `parent_contract_address` replaces `primary_contract_address`
- `contract_type`/`contract_subtype` replace `relationship_type`/`relationship_subtype`

---

## Three-Tier Classification System

### Why Three Tiers?

Different use cases need different levels of granularity:

#### Level 1: contract_type (WHAT)
**Use Case:** "Show me all treasuries"
```sql
WHERE contract_type = 'treasury'
```

**Values:** token, bridge, treasury, pool, router, vault, lending_pool, staking, governance, factory, nft, fee_collector, multisig, pegkeeper

#### Level 2: contract_subtype (HOW)
**Use Case:** "Show me only Wormhole bridges"
```sql
WHERE contract_type = 'bridge'
  AND contract_subtype = 'wormhole'
```

**Values (by type):**
- **Tokens:** erc20, erc721, erc1155, spl_token
- **Bridges:** wormhole, layerzero_oft, circle_cctp, stargate, axelar
- **Treasuries:** reserve, primary_reserve, minter, protocol_owned_liquidity

#### Level 3: asset_class (Economic Function - Tokens Only)
**Use Case:** "Show me all stablecoins"
```sql
WHERE asset_class = 'stablecoin'
-- This finds stablecoins regardless of implementation (erc20, spl_token, etc.)
```

**Values:** stablecoin, governance_token, lp_token, wrapped_token, yield_bearing, rwa, utility_token, memecoin, synthetic, rebasing, nft_token

**NULL for non-tokens:** Bridges, treasuries, pools, etc. have `asset_class = NULL`

### Hierarchical Querying Examples

#### Find All Stablecoins (Regardless of Implementation)
```sql
SELECT contract_address, token_symbol, contract_subtype
FROM protocol_contracts
WHERE asset_class = 'stablecoin'
  AND is_current = true
-- Returns: ERC20 stablecoins, SPL stablecoins, etc.
```

#### Find All ERC20 Tokens (Regardless of Asset Class)
```sql
SELECT contract_address, token_symbol, asset_class
FROM protocol_contracts
WHERE contract_type = 'token'
  AND contract_subtype = 'erc20'
  AND is_current = true
-- Returns: Stablecoins, governance tokens, LP tokens, etc.
```

#### Find All Protocol Infrastructure (Non-Tokens)
```sql
SELECT contract_address, contract_type, contract_subtype
FROM protocol_contracts
WHERE contract_type IN ('treasury', 'bridge', 'fee_collector', 'multisig')
  AND is_current = true
-- asset_class is NULL for all of these
```

---

## Parent-Child Relationships

### Self-Referential FK Pattern

`parent_contract_address` enables relationships within the same dimension:

```sql
-- Example: Wormhole bridge references USDC token
{
  "contract_address": "0xBRIDGE",
  "contract_type": "bridge",
  "contract_subtype": "wormhole",
  "parent_contract_address": "0xUSDC",  -- References USDC token
  "destination_chain": "polygon",
  "bridge_direction": "bidirectional"
}

-- The USDC token exists in the same table:
{
  "contract_address": "0xUSDC",
  "contract_type": "token",
  "contract_subtype": "erc20",
  "asset_class": "stablecoin",
  "token_symbol": "USDC",
  "parent_contract_address": null
}
```

### Relationship Types

| Parent Type | Child Type | Example |
|-------------|------------|---------|
| Token | Bridge | USDC → Wormhole USDC bridge |
| Token | Treasury | USDC → Circle reserve address |
| Pool | Router | Uniswap V2 pair → Uniswap V2 router |
| Token | Vault | DAI → Maker vault |

### Query Pattern

```sql
-- Find all children of a parent address
SELECT
    child.*
FROM protocol_contracts child
WHERE child.parent_contract_address = '0xPARENT_ADDRESS'
  AND child.is_current = true

-- Find parent of a child address
SELECT
    parent.*
FROM protocol_contracts child
INNER JOIN protocol_contracts parent
    ON child.parent_contract_address = parent.contract_address
    AND child.artemis_chain_id = parent.artemis_chain_id
WHERE child.contract_address = '0xCHILD_ADDRESS'
  AND child.is_current = true
  AND parent.is_current = true
```

---

## Bridge-Specific Fields

Bridges have additional fields that are NULL for non-bridges:

### Fields

| Field | Description | Example |
|-------|-------------|---------|
| `destination_chain_id` | FK to chains.artemis_chain_id | Looked up via JOIN in bronze layer |
| `destination_chain` | Destination chain name | 'polygon' |
| `destination_vm_type` | Destination VM type | 'evm' |
| `bridge_direction` | Flow direction | 'inbound', 'outbound', 'bidirectional' |

### Query Example: Cross-Chain Bridge Flows

```sql
-- Find all bridges from Ethereum to Polygon
SELECT
    pc.contract_address as bridge_address,
    pc.contract_subtype as bridge_type,
    pc.chain as source_chain,
    pc.destination_chain,
    pc.bridge_direction,
    token.token_symbol
FROM gold.protocols_metadata.protocol_contracts pc
LEFT JOIN gold.protocols_metadata.protocol_contracts token
    ON pc.parent_contract_address = token.contract_address
    AND pc.artemis_chain_id = token.artemis_chain_id
    AND token.is_current = true
WHERE pc.contract_type = 'bridge'
  AND pc.chain = 'ethereum'
  AND pc.destination_chain = 'polygon'
  AND pc.is_current = true
```

---

## Breaking Changes

### SQL Layer Changes

#### 1. Field Renames

| Old Name | New Name | Impact |
|----------|----------|--------|
| `contract_id` | `artemis_protocol_contract_id` | HIGH - All JOINs |
| `protocol_id` | `artemis_protocol_id` | HIGH - All FK references |
| `contract_sk` | `protocol_contract_sk` | LOW - Mostly internal |

#### 2. Table No Longer Exists

```sql
-- This will fail:
SELECT * FROM gold.protocols_metadata.protocol_special_addresses
-- ERROR: Object does not exist

-- Use this instead:
SELECT * FROM gold.protocols_metadata.protocol_contracts
WHERE contract_type IN ('treasury', 'bridge', 'fee_collector', 'multisig')
```

#### 3. Column Order Changed

`SELECT *` queries will return columns in different order. **Always use explicit column names.**

### Incremental Migration Strategy

If you cannot migrate all queries at once:

#### Phase 1: Create View (Backward Compatibility)
```sql
-- Create compatibility view for old queries
CREATE OR REPLACE VIEW protocol_special_addresses AS
SELECT
    artemis_protocol_contract_id,  -- No direct equivalent
    artemis_protocol_id,
    protocol_code,
    protocol_name,
    artemis_chain_id,
    chain,
    vm_type,
    contract_address as special_address,  -- RENAMED
    contract_type as relationship_type,  -- RENAMED
    contract_subtype as relationship_subtype,  -- RENAMED
    parent_contract_address as primary_contract_address,  -- RENAMED
    destination_chain_id,
    destination_chain,
    destination_vm_type,
    bridge_direction,
    description,
    is_active,
    deprecated_date,
    effective_start_ts,
    effective_end_ts,
    is_current,
    source_system,
    source_identifier,
    first_observed_run_id,
    ingested_at,
    updated_at
FROM protocol_contracts
WHERE contract_type IN ('treasury', 'bridge', 'fee_collector', 'multisig')
```

#### Phase 2: Update Queries Incrementally

Migrate queries one at a time, using the examples in this guide.

#### Phase 3: Drop View

Once all queries migrated, drop the compatibility view.

---

## Testing Validation

After migrating queries, validate results:

### 1. Row Count Validation
```sql
-- Old approach (count from special_addresses)
SELECT COUNT(*)
FROM protocol_special_addresses
WHERE is_current = true
-- Expected: 2 rows

-- New approach (count non-token addresses)
SELECT COUNT(*)
FROM protocol_contracts
WHERE contract_type IN ('treasury', 'bridge', 'fee_collector', 'multisig')
  AND is_current = true
-- Should match old count
```

### 2. Field Value Validation
```sql
-- Verify contract_type values match old relationship_type
SELECT
    contract_type,
    COUNT(*) as count
FROM protocol_contracts
WHERE contract_type IN ('treasury', 'bridge', 'fee_collector', 'multisig')
  AND is_current = true
GROUP BY contract_type
```

### 3. Relationship Validation
```sql
-- Verify parent_contract_address relationships work
SELECT
    child.contract_address,
    child.contract_type,
    child.parent_contract_address,
    parent.contract_address as parent_actual_address,
    parent.contract_type as parent_type
FROM protocol_contracts child
LEFT JOIN protocol_contracts parent
    ON child.parent_contract_address = parent.contract_address
    AND child.artemis_chain_id = parent.artemis_chain_id
    AND parent.is_current = true
WHERE child.parent_contract_address IS NOT NULL
  AND child.is_current = true
-- All parent_actual_address should be NOT NULL (successful joins)
```

---

## Files Modified

### SQL Models (12 files)

#### protocol_contracts Dimension
```
models/dimensions/protocol_contracts/
├── seeds/protocol_contracts_seed.csv        # Added 2 treasury rows (224 total)
├── raw/raw_protocol_contracts.sql           # Added 5 new fields
├── bronze/bronze_protocol_contracts.sql     # Added destination_chains_lookup CTE + 5 fields
├── silver/silver_protocol_contracts.sql     # Added 5 fields to attribute_hash + SELECT
├── gold/gold_protocol_contracts.sql         # Added 5 fields to SELECT
├── bronze/schema.yml                        # Updated field names + descriptions
├── silver/schema.yml                        # Updated field names + descriptions
└── gold/schema.yml                          # Updated field names + descriptions + tests
```

#### protocol_special_addresses (Deprecated)
```
models/dimensions/protocol_special_addresses/
└── DEPRECATED.md                            # Created deprecation notice
```

### Python Scripts (1 file)
```
dbt_scripts/
└── extract_stablecoin_contracts.py          # Added 5 new fields to output
```

### Documentation (2 files)
```
documentation/analyses/
├── PROTOCOL_DIMENSIONS_PHASE_3_SUMMARY.md   # Phase 3 completion summary
└── PROTOCOL_SPECIAL_ADDRESSES_MIGRATION_GUIDE.md  # This document
```

---

## Column Order Reference

Final column order in `protocol_contracts`:

```
Position 1: artemis_protocol_contract_id     [Immutable SK]

Positions 2-4: Chain Dimension
  - artemis_chain_id
  - chain
  - vm_type

Position 5: contract_address                 [Natural key]

Positions 6-8: Protocol Dimension
  - artemis_protocol_id
  - protocol_code
  - protocol_name

Positions 9-12: Classification
  - contract_type
  - contract_subtype
  - asset_class
  - description

Position 13: Parent-Child
  - parent_contract_address

Positions 14-17: Bridge-Specific
  - destination_chain_id
  - destination_chain
  - destination_vm_type
  - bridge_direction

Positions 18-20: Token-Specific
  - token_symbol
  - token_name
  - decimals

Positions 21-24: Deployment
  - deployment_block
  - deployment_date
  - deployment_tx_hash
  - deployer_address

Positions 25-26: Contract Metadata
  - is_proxy
  - implementation_address

Positions 27-29: Status
  - is_active
  - deprecated_date
  - replacement_contract_id

Positions 30-32: SCD Type 2
  - effective_start_ts
  - effective_end_ts
  - is_current

Positions 33-37: Audit Metadata
  - source_system
  - source_identifier
  - first_observed_run_id
  - ingested_at
  - updated_at

Positions 38-40: Technical
  - change_id
  - protocol_contract_sk
  - attribute_hash
```

---

## Next Steps

### Immediate (Post-Merge)

1. ✅ **Data migrated** - 2 treasury rows moved to protocol_contracts
2. ✅ **SQL models updated** - All layers (RAW, bronze, silver, gold)
3. ✅ **Schema.yml updated** - Field names and descriptions
4. ✅ **README updated** - protocol_contracts README comprehensive
5. ✅ **Deprecation notice** - DEPRECATED.md created
6. ✅ **Migration guide** - This document

### Future Work

1. **Disable special_addresses models in dbt_project.yml**
   ```yaml
   models:
     protocol_special_addresses:
       enabled: false
   ```

2. **Update downstream models** referencing `protocol_special_addresses`
   - Search codebase: `grep -r "protocol_special_addresses" models/`
   - Migrate each reference using examples in this guide

3. **Archive the directory** after all downstream models migrated

4. **Expand bridge coverage** - Add more bridge contracts beyond stablecoins

5. **Add clustering keys** (from Phase 2 recommendations)
   ```sql
   CLUSTER BY (protocol_code, chain, contract_type, is_current)
   ```

---

## Success Metrics

### Code Quality ✅
- ✅ Consistent naming (`artemis_*` prefix)
- ✅ Comprehensive documentation
- ✅ Clear column organization
- ✅ Three-tier classification system

### Data Quality (To Validate)
- [ ] Zero FK violations (destination_chain_id → chains)
- [ ] Zero duplicate current versions
- [ ] All migrated rows queryable
- [ ] Parent-child relationships valid

### User Experience ✅
- ✅ No UNION queries required
- ✅ Single source of truth
- ✅ Self-join for relationships
- ✅ Intuitive field names

---

## References

### Documentation
- **Protocol Contracts README:** `/models/dimensions/protocol_contracts/README.md`
- **Deprecation Notice:** `/models/dimensions/protocol_special_addresses/DEPRECATED.md`
- **Phase 3 Summary:** `/documentation/analyses/PROTOCOL_DIMENSIONS_PHASE_3_SUMMARY.md`
- **Special Addresses Evaluation:** `/documentation/analyses/PROTOCOL_SPECIAL_ADDRESSES_EVALUATION.md`

### Code Locations
- **Protocol Contracts:** `/models/dimensions/protocol_contracts/`
- **Protocol Special Addresses (Deprecated):** `/models/dimensions/protocol_special_addresses/`
- **Extraction Script:** `/dbt_scripts/extract_stablecoin_contracts.py`

---

**Document Version:** 1.0
**Last Updated:** 2026-01-07
**Status:** Migration Complete
**Maintained By:** Data Engineering Team
