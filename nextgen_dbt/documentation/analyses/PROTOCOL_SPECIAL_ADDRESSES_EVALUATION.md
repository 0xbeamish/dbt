# Protocol Special Addresses - Architecture Evaluation

**Date:** 2026-01-07
**Status:** Architecture Review
**Question:** Should `protocol_special_addresses` exist as a separate dimension, or should it be merged into `protocol_contracts`?

---

## Executive Summary

**Current State:** Two separate dimensions tracking protocol-associated addresses:
- `protocol_contracts` (222 stablecoin token contracts)
- `protocol_special_addresses` (2 sample treasury addresses)

**Question:** Does the separation provide sufficient incremental value to justify maintaining two dimensions?

**Recommendation:** ⚠️ **Consider merging into a unified `protocol_addresses` dimension** - The conceptual overlap is high, the data volume is low, and the maintenance burden outweighs the benefits of separation.

---

## Current Architecture

### protocol_contracts
**Purpose:** Tracks smart contract addresses deployed by protocols

**Current Data:** 222 stablecoin token contracts

**Key Fields:**
```sql
artemis_protocol_contract_id
contract_address                -- The smart contract address
contract_type                   -- token, pool, router, vault
contract_subtype                -- erc20, erc721, uniswap_v2_pair
asset_class                     -- stablecoin, governance_token, lp_token
deployment_block                -- When deployed
deployment_date
deployment_tx_hash
deployer_address
is_proxy                        -- Proxy pattern detection
implementation_address          -- For proxies
decimals                        -- Token-specific
token_symbol, token_name
```

**Use Cases:**
- Track contract deployments
- Analyze token transfers
- Monitor contract upgrades (proxy implementations)
- Token metadata lookups

### protocol_special_addresses
**Purpose:** Tracks non-contract protocol addresses (treasuries, bridges, fee collectors, etc.)

**Current Data:** 2 sample addresses (proof of concept)

**Key Fields:**
```sql
special_address_id
special_address                 -- Any address (EOA or contract)
relationship_type               -- treasury, bridge, fee_collector, multisig
relationship_subtype            -- canonical_bridge, wormhole, reserve
primary_contract_address        -- Optional reference to main contract
destination_chain_id            -- For bridges only (NULL for others)
destination_chain               -- For bridges only
destination_vm_type             -- For bridges only
bridge_direction                -- inbound, outbound, bidirectional (bridges only)
address_label                   -- Human-readable name
```

**Use Cases:**
- Track treasury fund flows
- Monitor bridge transfers
- Analyze protocol revenue (fee collectors)
- Track DAO multisig activity

---

## The Core Question: What Value Does Separation Provide?

### Arguments FOR Keeping Separate ✅

#### 1. **Different Entity Types**
- **Contracts:** Always have code, always deployed via transaction
- **Special Addresses:** May be EOAs (no code) OR contracts serving special roles

**Example:**
```
Circle Treasury (EOA):          0x55fe...b8 - No code, just holds funds
Circle USDC Contract:           0xa0b8...48 - Has code, is a smart contract
Wormhole Bridge Contract:       0x3ee1...b2 - Has code, also a "special address"
```

**Counterargument:** We could use `address_type` field to distinguish. Modern wallets create contracts for everything anyway (multisigs, safes).

#### 2. **Different Metadata Requirements**

**Contracts need:**
- `deployment_block`, `deployment_date`, `deployment_tx_hash` (when/how deployed)
- `is_proxy`, `implementation_address` (proxy pattern)
- `decimals`, `token_symbol`, `token_name` (token-specific)

**Special Addresses need:**
- `relationship_type`, `relationship_subtype` (role in protocol)
- `destination_chain_id`, `bridge_direction` (bridge-specific)
- `primary_contract_address` (relationship to main contract)

**Impact if merged:** Many NULL values for non-applicable fields

| Field | Contracts | Special Addresses | NULL % |
|-------|-----------|-------------------|--------|
| deployment_block | Always populated | Usually NULL | ~50% |
| destination_chain_id | Always NULL | NULL for non-bridges | ~95% |
| decimals | Populated for tokens | Always NULL | ~50% |

**Counterargument:** Columnar databases (Snowflake) handle sparse columns efficiently. NULLs compress to near-zero storage cost.

#### 3. **Bridge-Specific Complexity**

Bridges need **dual chain tracking**:
```sql
special_address         -- Bridge address on source chain
artemis_chain_id        -- Source chain
destination_chain_id    -- Destination chain
bridge_direction        -- inbound, outbound, bidirectional
```

**Example:**
```
Wormhole USDC Bridge on Ethereum → Polygon
source_chain: ethereum
destination_chain: polygon
direction: bidirectional
```

**If merged:** Adds 3 fields (destination_chain_id, destination_chain, destination_vm_type, bridge_direction) that are NULL for 99% of contracts.

**Counterargument:** We already have many optional fields. 3-4 more fields with NULLs is not a significant burden.

#### 4. **Different FK Relationships**

Special addresses can **reference contracts**:
```sql
primary_contract_address → protocol_contracts.contract_address
```

**Example:**
```
Wormhole Bridge Address (special_address)
  ↓ references
USDC Token Contract (contract_address)
```

**This creates parent-child relationships:**
- Parent: Token contract (USDC)
- Children: Bridge addresses, treasury addresses for that token

**Counterargument:** Self-referential FKs are common. A single table can have `address_id` and `parent_address_id`.

#### 5. **Different Query Patterns & Performance**

**Common queries:**

**Contracts:**
```sql
-- Find all token contracts for protocol X
SELECT * FROM protocol_contracts
WHERE artemis_protocol_id = 'X'
  AND contract_type = 'token';
```

**Special Addresses:**
```sql
-- Find all treasury addresses for protocol X
SELECT * FROM protocol_special_addresses
WHERE artemis_protocol_id = 'X'
  AND relationship_type = 'treasury';
```

**If merged:**
```sql
-- Need WHERE clause to distinguish type
SELECT * FROM protocol_addresses
WHERE artemis_protocol_id = 'X'
  AND (
    (address_category = 'contract' AND contract_type = 'token')
    OR
    (address_category = 'special' AND relationship_type = 'treasury')
  );
```

**Impact:** Slightly more complex queries, but clearer intent.

**Performance:** Separate tables allow specialized indexes, but volume is low (hundreds, not millions).

#### 6. **Conceptual Clarity**

**Developer mental model:**
- "I want to track a smart contract" → protocol_contracts
- "I want to track a treasury address" → protocol_special_addresses

**Counterargument:** Mental model could be "I want to track any protocol-associated address" → protocol_addresses.

---

### Arguments FOR Merging ❌

#### 1. **Conceptual Overlap is High**

**Both dimensions:**
- Track addresses associated with protocols
- Need SCD Type 2 historical tracking
- Have same core metadata (description, is_active, deprecated_date)
- Have same FK relationships (protocol_id, chain_id)
- Serve similar use cases (protocol analysis)

**Overlap percentage:** ~70% of fields are identical or analogous

#### 2. **Ambiguity in Classification**

**Where does a bridge contract belong?**

Bridges ARE smart contracts (have code, are deployed), but they're tracked in `protocol_special_addresses` because of their role.

**Current classification:**
```
Circle USDC Token Contract → protocol_contracts ✅
Wormhole Bridge Contract → protocol_special_addresses ✅
```

**But:**
- Wormhole bridge IS a contract (has code)
- Wormhole bridge could legitimately be in protocol_contracts with `contract_type='bridge'`

**This creates confusion:** "Where do I add a new bridge? Is it a contract or a special address?"

#### 3. **Low Data Volume**

**Current state:**
- `protocol_contracts`: 222 rows
- `protocol_special_addresses`: 2 rows

**Projected scale:**
- Contracts: 5,000-10,000 (as we add DEX pools, lending markets, etc.)
- Special addresses: 500-1,000 (treasuries, bridges, fee collectors)

**Total:** ~10,000 rows combined

**Analysis:** At this scale, a single table is trivial. Separation makes sense for millions of rows, not thousands.

#### 4. **Maintenance Burden**

**Separate dimensions require:**
- 2× model files (raw, bronze, silver, gold) = 8 files per dimension = 16 total
- 2× schema.yml files
- 2× README.md files
- 2× test suites
- 2× documentation updates

**If merged:** Maintain half the files, single source of truth.

#### 5. **User Confusion**

**User question:** "I want all addresses associated with Circle. How do I query?"

**Current (separated):**
```sql
-- Need UNION
SELECT protocol_code, contract_address as address, 'contract' as type
FROM protocol_contracts
WHERE protocol_code = 'circle'

UNION ALL

SELECT protocol_code, special_address as address, 'special' as type
FROM protocol_special_addresses
WHERE protocol_code = 'circle';
```

**If merged:**
```sql
-- Single query
SELECT protocol_code, address, address_type
FROM protocol_addresses
WHERE protocol_code = 'circle';
```

**User experience:** Simpler, fewer JOINs, single table to understand.

#### 6. **Columnar Database Efficiency**

**Snowflake's columnar storage:**
- NULLs compress to near-zero storage
- Unused columns don't impact query performance if not selected
- Partition pruning works on ANY column

**Example:**
```sql
-- Only reads populated columns
SELECT address, relationship_type
FROM protocol_addresses
WHERE relationship_type = 'treasury';
-- Does NOT read: deployment_block, decimals, token_symbol (all NULL for treasuries)
```

**Conclusion:** Sparse columns are not a performance concern in Snowflake.

---

## Alternative Architecture: Unified `protocol_addresses`

### Proposed Schema

```sql
CREATE TABLE protocol_addresses (
    -- ============================================================================
    -- IMMUTABLE SURROGATE KEY
    -- ============================================================================
    artemis_protocol_address_id VARCHAR,  -- Unified ID

    -- ============================================================================
    -- CHAIN & PROTOCOL DIMENSIONS
    -- ============================================================================
    artemis_chain_id VARCHAR,
    chain VARCHAR,
    vm_type VARCHAR,
    artemis_protocol_id VARCHAR,
    protocol_code VARCHAR,
    protocol_name VARCHAR,

    -- ============================================================================
    -- ADDRESS IDENTIFICATION
    -- ============================================================================
    address VARCHAR,                      -- Unified: contract_address OR special_address
    address_type VARCHAR,                 -- NEW: 'contract' OR 'special'
    address_category VARCHAR,             -- NEW: Primary categorization

    -- ============================================================================
    -- CONTRACT-SPECIFIC FIELDS (NULL for special addresses)
    -- ============================================================================
    contract_type VARCHAR,                -- token, pool, router, vault
    contract_subtype VARCHAR,             -- erc20, uniswap_v2_pair
    asset_class VARCHAR,                  -- stablecoin, governance_token
    deployment_block NUMBER,
    deployment_date DATE,
    deployment_tx_hash VARCHAR,
    deployer_address VARCHAR,
    is_proxy BOOLEAN,
    implementation_address VARCHAR,
    decimals NUMBER,
    token_symbol VARCHAR,
    token_name VARCHAR,

    -- ============================================================================
    -- SPECIAL ADDRESS-SPECIFIC FIELDS (NULL for regular contracts)
    -- ============================================================================
    relationship_type VARCHAR,            -- treasury, bridge, fee_collector
    relationship_subtype VARCHAR,         -- canonical_bridge, wormhole
    parent_address VARCHAR,               -- FK to another address in this table
    destination_chain_id VARCHAR,         -- For bridges only
    destination_chain VARCHAR,
    destination_vm_type VARCHAR,
    bridge_direction VARCHAR,             -- inbound, outbound, bidirectional
    address_label VARCHAR,

    -- ============================================================================
    -- SHARED FIELDS
    -- ============================================================================
    description VARCHAR,
    is_active BOOLEAN,
    deprecated_date DATE,
    replacement_address_id VARCHAR,

    -- ============================================================================
    -- SCD TYPE 2 & METADATA
    -- ============================================================================
    effective_start_ts TIMESTAMP,
    effective_end_ts TIMESTAMP,
    is_current BOOLEAN,
    source_system VARCHAR,
    ingested_at TIMESTAMP,
    updated_at TIMESTAMP,
    change_id VARCHAR,
    protocol_address_sk VARCHAR,
    attribute_hash VARCHAR
);
```

### Unified Taxonomy

**address_type:**
- `contract` - Smart contract with deployed code
- `special` - Special-purpose address (may or may not be a contract)

**address_category (replaces contract_type + relationship_type):**

For contracts:
- `token`
- `pool`
- `router`
- `vault`
- `lending_market`
- `bridge_contract`

For special addresses:
- `treasury`
- `bridge_endpoint`
- `fee_collector`
- `multisig`
- `pegkeeper`
- `deployer`

### Query Examples

**Find all addresses for a protocol:**
```sql
SELECT
    address,
    address_type,
    address_category,
    COALESCE(contract_type, relationship_type) as category
FROM protocol_addresses
WHERE protocol_code = 'circle'
  AND is_current = true;
```

**Find all token contracts:**
```sql
SELECT *
FROM protocol_addresses
WHERE address_type = 'contract'
  AND contract_type = 'token'
  AND is_current = true;
```

**Find all treasury addresses:**
```sql
SELECT *
FROM protocol_addresses
WHERE address_type = 'special'
  AND relationship_type = 'treasury'
  AND is_current = true;
```

**Find all bridges (contracts OR special addresses):**
```sql
SELECT *
FROM protocol_addresses
WHERE (
    (address_type = 'contract' AND contract_type = 'bridge')
    OR
    (address_type = 'special' AND relationship_type = 'bridge')
)
AND is_current = true;
```

---

## Data Model: Special Address Incremental Value

### What Special Addresses Enable

#### 1. **Treasury Flow Analysis** 💰

**Use Case:** Track reserve backing for stablecoins

**Query:**
```sql
-- Find all reserve addresses for Circle USDC
SELECT
    special_address,
    address_label,
    description
FROM protocol_special_addresses
WHERE protocol_code = 'circle'
  AND relationship_type = 'treasury'
  AND relationship_subtype = 'reserve'
  AND is_current = true;
```

**Downstream Analysis:**
```sql
-- Calculate total USDC backing (hypothetical fact table join)
SELECT
    SUM(balance) as total_reserves
FROM fact_address_balances fab
INNER JOIN protocol_special_addresses psa
    ON fab.address = psa.special_address
    AND psa.is_current = true
WHERE psa.protocol_code = 'circle'
  AND psa.relationship_type = 'treasury';
```

**Value:** Enables reserve analysis, transparency, "is this stablecoin backed?" queries

**Could contracts table do this?** YES, with `contract_type='treasury'` or `asset_class='treasury'`

#### 2. **Bridge Flow Tracking** 🌉

**Use Case:** Track cross-chain transfers via bridge addresses

**Query:**
```sql
-- Find all bridges from Ethereum to Polygon
SELECT
    special_address,
    address_label,
    destination_chain,
    bridge_direction
FROM protocol_special_addresses
WHERE relationship_type = 'bridge'
  AND chain = 'ethereum'
  AND destination_chain = 'polygon'
  AND is_current = true;
```

**Downstream Analysis:**
```sql
-- Calculate bridge volume (hypothetical fact table join)
SELECT
    psa.address_label,
    psa.destination_chain,
    SUM(transfers.amount) as bridge_volume
FROM fact_bridge_transfers transfers
INNER JOIN protocol_special_addresses psa
    ON transfers.bridge_address = psa.special_address
    AND psa.is_current = true
WHERE psa.relationship_type = 'bridge'
GROUP BY 1, 2;
```

**Value:** Enables bridge analytics, cross-chain flow analysis

**Could contracts table do this?** YES, with bridge-specific fields (destination_chain_id, bridge_direction)

#### 3. **Protocol Revenue Tracking** 💵

**Use Case:** Track fee collector addresses

**Query:**
```sql
-- Find all fee collection addresses for Uniswap
SELECT
    special_address,
    address_label,
    description
FROM protocol_special_addresses
WHERE protocol_code = 'uniswap'
  AND relationship_type = 'fee_collector'
  AND is_current = true;
```

**Value:** Enables protocol revenue analysis

**Could contracts table do this?** YES, with `contract_type='fee_collector'`

#### 4. **DAO Governance Tracking** 🏛️

**Use Case:** Track multisig addresses for governance

**Query:**
```sql
-- Find all multisig addresses
SELECT
    protocol_code,
    protocol_name,
    special_address,
    address_label
FROM protocol_special_addresses
WHERE relationship_type = 'multisig'
  AND is_current = true;
```

**Value:** Enables governance analysis, multisig activity monitoring

**Could contracts table do this?** YES, with `contract_type='multisig'`

### Summary: Incremental Value Assessment

| Use Case | Special Addresses | Unified Addresses | Incremental Value |
|----------|-------------------|-------------------|-------------------|
| Treasury analysis | ✅ Dedicated table | ✅ Category filter | **LOW** - Same capability |
| Bridge tracking | ✅ Bridge-specific fields | ✅ Same fields, sparse | **LOW** - Slight complexity |
| Fee collector tracking | ✅ Dedicated table | ✅ Category filter | **LOW** - Same capability |
| Governance tracking | ✅ Dedicated table | ✅ Category filter | **LOW** - Same capability |
| Parent-child relationships | ✅ primary_contract_address | ✅ parent_address | **ZERO** - Same capability |
| Query simplicity | ❌ Requires UNION | ✅ Single table | **HIGH** - Unified wins |
| Maintenance | ❌ 2× models | ✅ 1× models | **HIGH** - Unified wins |

**Conclusion:** Special addresses table provides **minimal incremental value** over a unified approach. Most benefits can be achieved with categorical variables in a single table.

---

## Recommendation

### Option 1: Keep Separate (Status Quo)

**When to choose:**
- Clear distinction between contracts and non-contracts is critical
- Bridge-specific fields justify separate table
- Expect special addresses to grow to millions of rows (unlikely)
- Team strongly prefers conceptual separation

**Pros:**
- ✅ Clear mental model
- ✅ Specialized schemas per entity type
- ✅ No NULL values for non-applicable fields

**Cons:**
- ❌ UNION queries required
- ❌ 2× maintenance burden
- ❌ User confusion on classification

### Option 2: Merge into Unified `protocol_addresses` ⭐ **RECOMMENDED**

**When to choose:**
- Conceptual overlap is high (current state)
- Data volume is low (current state: 224 total rows)
- User simplicity is prioritized
- Maintenance burden is a concern

**Pros:**
- ✅ Single source of truth
- ✅ Simpler queries (no UNIONs)
- ✅ Easier to maintain
- ✅ Clear unified taxonomy
- ✅ Columnar database handles sparse columns efficiently

**Cons:**
- ❌ Many NULL values (mitigated by columnar storage)
- ❌ Slightly more complex WHERE clauses
- ❌ Loss of specialized schemas

### Option 3: Hybrid Approach (Defer Decision)

**Keep separate NOW, merge LATER if:**
- Special addresses grow beyond 1,000 rows
- User feedback indicates confusion
- Maintenance burden becomes significant

**Benefits:**
- 👍 De-risk decision
- 👍 Gather real-world usage data
- 👍 Can always merge later (harder to split)

---

## Migration Path (If Merging)

### Phase 1: Create Unified Dimension
1. Create new `protocol_addresses` table with unified schema
2. Migrate data from both dimensions:
   - protocol_contracts → address_type='contract'
   - protocol_special_addresses → address_type='special'
3. Run both dimensions in parallel

### Phase 2: Update Downstream Models
1. Update all models referencing old dimensions
2. Test thoroughly
3. Deprecate old dimensions

### Phase 3: Clean Up
1. Drop old protocol_contracts table
2. Drop old protocol_special_addresses table
3. Update documentation

**Estimated Effort:** 2-3 days

---

## Decision Framework

**Choose SEPARATE if:**
- [ ] Special addresses will exceed 10,000 rows
- [ ] Bridge-specific fields are used heavily (>50% of special addresses)
- [ ] Clear type distinction is business-critical
- [ ] Team prefers conceptual purity over simplicity

**Choose UNIFIED if:**
- [x] Data volume is low (<10,000 total rows)
- [x] Conceptual overlap is high (>60%)
- [x] User simplicity is prioritized
- [x] Maintenance burden is a concern
- [x] Columnar database in use (Snowflake)

**Current State Evaluation:**
- ✅ Low volume (224 rows total)
- ✅ High overlap (~70% shared fields)
- ✅ Snowflake (columnar)
- ✅ User confusion evident (bridges classification)
- ✅ Maintenance burden (2× models)

**Verdict:** **5/5 criteria favor unified approach** ⭐

---

## Conclusion

**Current Assessment:** The separation of `protocol_special_addresses` provides **minimal incremental value** and adds significant maintenance complexity.

**Recommendation:** **Merge into unified `protocol_addresses` dimension**

**Reasoning:**
1. Conceptual overlap is too high to justify separation
2. Data volume is low (hundreds, not millions)
3. User experience suffers (UNION queries, classification confusion)
4. Maintenance burden doubles with minimal benefit
5. Columnar database makes sparse columns a non-issue

**Next Steps:**
1. Review this analysis with team
2. If agreed, create migration plan
3. Implement unified dimension in new PR
4. Migrate existing data
5. Deprecate old dimensions

**Alternative:** If team prefers to keep separate, document clear classification rules to reduce confusion (especially for bridges).

---

**Document Status:** Awaiting team decision
**Decision Deadline:** Before expanding special_addresses beyond current 2 rows
**Decision Maker:** Data Engineering Lead + Product

