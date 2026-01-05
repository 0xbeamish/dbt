# Special Cases & Edge Case Handling

This document captures how the NextGen DBT pipeline handles non-standard blockchain patterns and edge cases. These solutions preserve the integrity of the core pipeline while accommodating real-world exceptions.

---

## Guiding Principle: Standardization Through Data, Not Code

**Core Philosophy:**
> Handle exceptions by enriching data upstream and standardizing downstream, rather than creating fragile intermediate transformations or special-case code branches.

**Benefits:**
- Preserves the integrity of the bulk decoding pipeline
- Isolates exceptions from core logic
- Makes edge cases explicit and maintainable
- Scales to new chains and protocols

---

## Case 1: Non-Standard ERC-20 Tokens (USDT on Ethereum)

### The Problem

**Standard ERC-20 Assumption:**
All token transfers emit:
```solidity
event Transfer(address indexed from, address indexed to, uint256 value)
```

**USDT Ethereum Reality:**
USDT (0xdAC17F958D2ee523a2206206994597C13D831ec7) uses custom events for minting/burning:
```solidity
event Issue(uint256 amount)   // Mint: NO from/to addresses
event Redeem(uint256 amount)  // Burn: NO from/to addresses
```

**Impact:**
- Missing address data breaks balance calculations
- Can't determine who received minted tokens or who burned tokens
- Represents ~$100B+ in transfers that would be lost

### The Solution: Hybrid Standardization

**Strategy:**
1. **Enrich Upstream (Silver):** Join events to transactions to inject `tx_from_address`
2. **Flag Upstream (Unified):** Expand `is_token_transfer` to include USDT events
3. **Standardize Downstream (Core):** Map non-standard events to standard Transfer pattern

### Implementation

#### Step 1: Enrich at Silver Layer

**File:** `silver_ethereum_events.sql`

**What:** Join to transactions to get the transaction sender address

```sql
events_with_tx_info as (
    select
        e.*,
        t.from_address as tx_from_address  -- Transaction sender
    from bronze_events e
    inner join {{ ref("silver_ethereum_transactions") }} t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)
```

**Why Here:**
- Silver layer is closest to source data
- Transaction table already has the address we need
- Join happens once, carried forward to all downstream layers
- Keeps enrichment surgical and explicit

#### Step 2: Expand Transfer Flag at Unified Layer

**File:** `fact_evm_events.sql`

**What:** Include USDT Issue/Redeem events in `is_token_transfer` flag

```sql
(
    -- Standard ERC-20 Transfer
    topic_0 = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
    AND data != '0x'
)
OR (
    -- USDT Ethereum Issue/Redeem (Mint/Burn)
    LOWER(contract_address) = LOWER('0xdAC17F958D2ee523a2206206994597C13D831ec7')
    AND chain = 'ethereum'
    AND topic_0 IN (
        '0x5d99f0e159ab38b97d8c47b198150499691624c8712a4ec54199c00b0790101b', -- Issue
        '0x2b8006e8fb2634d0b00a7b458d926c043e06141a0e7193f444c186835a64319c'  -- Redeem
    )
) AS is_token_transfer
```

**Why Here:**
- Unified layer is where we aggregate cross-chain events
- Flag is used by all downstream consumers
- Makes USDT exception explicit and visible
- Contract address + chain check ensures specificity

#### Step 3: Standardize at Core Layer

**File:** `fact_token_transfers.sql`

**What:** Use CASE statements to map non-standard events to standard Transfer pattern

```sql
-- STANDARDIZED FROM ADDRESS
CASE
    WHEN event_name = 'Transfer' THEN decoded_log:"from"::string
    WHEN event_name = 'Issue' THEN '0x0000000000000000000000000000000000000000'  -- Zero Address (Mint from nothing)
    WHEN event_name = 'Redeem' THEN tx_from_address                               -- Transaction sender is burner
    ELSE decoded_log:"from"::string
END AS from_address_raw,

-- STANDARDIZED TO ADDRESS
CASE
    WHEN event_name = 'Transfer' THEN decoded_log:"to"::string
    WHEN event_name = 'Issue' THEN tx_from_address                                -- Transaction sender receives mint
    WHEN event_name = 'Redeem' THEN '0x0000000000000000000000000000000000000000' -- Burn to nothing
    ELSE decoded_log:"to"::string
END AS to_address_raw,

-- STANDARDIZED AMOUNT
CASE
    WHEN event_name = 'Transfer' THEN try_to_number(decoded_log:"value"::string)
    WHEN event_name = 'Issue' THEN try_to_number(decoded_log:"amount"::string)   -- Issue uses 'amount'
    WHEN event_name = 'Redeem' THEN try_to_number(decoded_log:"_amount"::string) -- Redeem uses '_amount'
    ELSE try_to_number(decoded_log:"value"::string)
END AS amount_raw
```

**Why Here:**
- Core layer is where we build final analytical tables
- All required context is available (`event_name`, `tx_from_address`, `decoded_log`)
- Centralized standardization keeps core decoding logic clean
- Easy to add more non-standard tokens in future

### The Architectural Win

**What We Avoided:**
- ❌ Creating special Bronze/Silver models for USDT
- ❌ Bypassing the decoding pipeline with custom SQL
- ❌ Fragile hex manipulation or JSON reconstruction
- ❌ Duplicating logic across multiple layers

**What We Achieved:**
- ✅ Single enrichment point (Silver events)
- ✅ Explicit flagging (Unified events)
- ✅ Centralized standardization (Core transfers)
- ✅ Core decoding pipeline remains generic for all tokens
- ✅ Easy to extend to other non-standard tokens

### Mint/Burn Address Resolution Rules

| Event | From Address | To Address | Logic |
|-------|--------------|------------|-------|
| **Standard Transfer** | `decoded_log:"from"` | `decoded_log:"to"` | Standard ERC-20 |
| **Issue (Mint)** | `0x00...00` (Zero Address) | `tx_from_address` | Tokens created from nothing, sent to minter |
| **Redeem (Burn)** | `tx_from_address` | `0x00...00` (Zero Address) | Tokens destroyed, taken from redeemer |

**Why These Rules:**
- **Mint:** Zero Address (`0x00...00`) represents "created from nothing"
- **Burn:** Zero Address represents "destroyed to nothing"
- **Transaction Sender:** The address that called the USDT contract (minter/burner)
- **Standard Convention:** Matches ERC-20 mint/burn patterns used by other tokens

---

## Case 2: Genesis Transactions (Ethereum Launch Day)

### The Problem

**Standard Transaction Assumption:**
All transactions have standard metadata (fees, gas price, nonce, etc.)

**Genesis Reality:**
Ethereum's launch day (July 29, 2015) included special genesis transactions:
- Initial ETH allocations
- No transaction fees (genesis transactions had no fees)
- Special handling required for pricing (pre-market period)

### The Solution

**File:** `bronze_ethereum_genesis_transactions.sql`

**Key Characteristics:**
```sql
'2015-07-29'::timestamp_ntz as block_timestamp,  -- Fixed genesis date
'2015-07-29'::date as block_date,
null as tx_fee,                                   -- No fees
null as tx_fee_precise,
true as tx_succeeded,                             -- All succeeded
null as tx_type,                                  -- Legacy transactions
```

**Pricing Fallback:**
```sql
-- Inject fallback price for pre-market period
-- When CoinGecko pricing applied: COALESCE(coingecko_price, 0.31)
0.31 as fallback_price_usd  -- Approximate initial ETH price
```

**Incremental Strategy:**
```sql
{% if is_incremental() %}
    where tx_hash not in (select transaction_hash from {{ this }})
{% endif %}
```
- Genesis transactions are static (single date)
- Only filter on first run or if source changes
- No timestamp-based filtering needed (all same date)

---

## Case 3: Silver Events Hash Recomputation

### The Problem

**Normal Silver Behavior:**
Most Silver tables pass through Bronze `source_row_hash` unchanged.

**Silver Events Exception:**
Silver events enriches data with `tx_from_address`, requiring hash recomputation.

### The Solution

**Preserve Both Hashes for Lineage:**
```sql
events_with_hash as (
    select
        *,
        source_row_hash as bronze_source_row_hash,  -- Preserve original
        md5(concat_ws('|',
            source_row_hash,                         -- Existing Bronze hash
            coalesce(lower(tx_from_address), '')     -- New enrichment
        )) as source_row_hash                        -- Recomputed Silver hash
    from events_with_tx_info
)
```

**Why Both:**
- **Data Lineage:** Can trace back to original Bronze hash
- **Debugging:** Identify if change was due to Bronze field vs `tx_from_address`
- **Auditing:** Better data quality visibility
- **Low Cost:** Minimal storage overhead (~32GB per billion events)

**Downstream Usage:**
- Silver incremental filtering uses `source_row_hash` (Silver hash)
- Gold/Unified/Core carry forward `source_row_hash` (Silver hash)
- Debugging queries can reference `bronze_source_row_hash` for lineage

---

## Case 4: Chain-Specific Native Token Handling

### The Problem

**Cross-Chain Challenge:**
- Different chains have different native tokens (ETH, AVAX, BNB, etc.)
- Native tokens don't have contract addresses (they're not ERC-20)
- Need synthetic contract address for unified processing

### The Solution

**Synthetic Contract Address Pattern:**
```sql
-- Example: Ethereum native token (ETH)
native_token_contract_address = 'eip155:1:native'

-- Pattern: {legacy_chain_agnostic_id}:native
-- - eip155:1:native (Ethereum ETH)
-- - eip155:43114:native (Avalanche AVAX)
-- - eip155:56:native (BSC BNB)
```

**Source of Truth:**
- Stored in `dim_chains` dimension table
- Controlled in seed file (`chains_seed.csv`)
- Consistent across all models

**Benefits:**
- Native transfers union cleanly with token transfers
- Joins to pricing tables work consistently
- Chain-specific without hardcoding in models

---

## Case 5: Multi-Chain Block Number Collisions

### The Problem

**Single-Chain Assumption:**
Block numbers are unique identifiers (Ethereum block 18,000,000 is unique)

**Multi-Chain Reality:**
Block 18,000,000 exists on Ethereum AND Base AND Arbitrum, etc.

### The Solution

**Unique Key Enhancement:**
```sql
-- Single-chain (Gold layer)
unique_key = "block_number"

-- Multi-chain (Unified layer)
unique_key = ["artemis_chain_id", "block_number"]
```

**Applied To All Entity Types:**
| Entity | Single-Chain | Multi-Chain |
|--------|--------------|-------------|
| Blocks | `block_number` | `[artemis_chain_id, block_number]` |
| Transactions | `transaction_hash` | `[artemis_chain_id, transaction_hash]` |
| Events | `[tx_hash, event_index]` | `[artemis_chain_id, tx_hash, event_index]` |
| Traces | `[tx_hash, trace_index]` | `[artemis_chain_id, tx_hash, trace_index]` |

**Why `artemis_chain_id`:**
- Immutable identifier (deterministic hash of chain + vm_type)
- Doesn't change even if chain metadata changes
- Consistent across all SCD2 versions of dim_chains

---

## Best Practices for Handling New Edge Cases

### 1. Enrich Upstream, Standardize Downstream

**Do:**
- Join to source tables at Bronze/Silver to get missing data
- Add flags/indicators at Unified layer
- Apply standardization logic at Core layer

**Don't:**
- Create special-case Bronze/Silver models
- Bypass core pipeline logic
- Duplicate standardization across layers

### 2. Make Exceptions Explicit

**Do:**
```sql
-- ✅ Clear, explicit exception
AND (
    LOWER(contract_address) = LOWER('0xdAC17F958D2ee523a2206206994597C13D831ec7')
    AND chain = 'ethereum'
    AND topic_0 IN (...)
)
```

**Don't:**
```sql
-- ❌ Hidden in complex logic
AND (topic_0 = '0x...' OR topic_0 = '0x...' OR ...)
```

### 3. Document Edge Cases

**Required:**
- Comment explaining WHY the edge case exists
- Reference to source documentation (contract address, EIP, etc.)
- Example of the non-standard pattern
- Link to evaluation document if complex

### 4. Test Edge Cases Explicitly

**Recommended:**
- Unit tests for USDT Issue/Redeem events
- Integration tests for genesis transactions
- Cross-chain uniqueness tests
- Edge case queries in schema tests

---

## Future Considerations

### Dimension-Driven Standardization

**Current:** CASE statements in `fact_token_transfers.sql`

**Future:** Dimension table `dim_token_transfer_standardization`

**Benefits:**
- Data-driven configuration (no code changes for new tokens)
- Easier to add new non-standard tokens
- Centralized rules management
- Auditable change history

**Schema:**
```sql
CREATE TABLE dim_token_transfer_standardization (
    chain VARCHAR,
    contract_address VARCHAR,
    event_name VARCHAR,
    from_address_source VARCHAR,  -- 'decoded_log', 'zero_address', 'tx_from_address'
    to_address_source VARCHAR,
    amount_field VARCHAR,
    is_active BOOLEAN
)
```

**Implementation Priority:** Low (current CASE approach works well)

---

## Case 4: L2 Chains (Abstract and Rollups)

### The Problem

**L1 Chain Assumption:**
Transaction fees consist only of gas fees (gas_used × gas_price).

**L2 Chain Reality:**
L2 chains (rollups like Abstract, Base, Arbitrum, Optimism) have TWO fee components:
1. **L2 execution fee**: Gas for executing on L2 (same as L1)
2. **L1 data availability (DA) fee**: Cost to post transaction data to L1 for security

### Solution: Unified Schema with NULL-Padding

**Approach:**
- Add `l1_fee` and `l1_transaction_metadata` columns to ALL chains
- **L1 chains** (Ethereum, Kaia): NULL-pad these fields
- **L2 chains** (Abstract, Base, Arbitrum, Optimism): Populate these fields

**Schema:**
```sql
-- All chains (L1 and L2) have these columns
l1_fee                    VARCHAR       -- NULL for L1, populated for L2
l1_transaction_metadata   VARIANT       -- NULL for L1, JSON for L2
```

**Implementation** (Bronze Layer):
```sql
-- Ethereum (L1 - Flipside provider)
select
    ...,
    null as l1_fee,
    null as l1_transaction_metadata
from raw_ethereum_transactions

-- Kaia (L1 - Dune provider)
select
    ...,
    null as l1_fee,
    null as l1_transaction_metadata
from raw_kaia_transactions

-- Abstract (L2 - Goldsky provider)
select
    ...,
    l1_fee::varchar as l1_fee,  -- Populated
    l1_transaction_metadata::variant as l1_transaction_metadata  -- JSON with L1 gas details
from raw_abstract_transactions
```

### Benefits

1. **Unified Schema**: Same columns for all EVM chains (L1 and L2)
2. **Provider-Agnostic**: Flipside, Dune, and Goldsky all normalize to this pattern
3. **Accurate L2 Costs**: Total transaction cost = execution_fee + l1_fee
4. **Minimal Storage Cost**: NULL compression is efficient in Snowflake
5. **Future-Proof**: New L2 chains follow the same pattern

### Production Examples

**Ethereum (L1)**:
```
tx_fee: "420000000000000"  (0.00042 ETH execution fee)
l1_fee: NULL
l1_transaction_metadata: NULL
Total cost: 0.00042 ETH
```

**Abstract (L2)**:
```
tx_fee: "5000000000000"  (0.000005 ETH L2 execution fee)
l1_fee: "15000000000000"  (0.000015 ETH L1 DA fee)
l1_transaction_metadata: {"l1GasUsed": "2500", "l1GasPrice": "15000000000"}
Total cost: 0.00002 ETH (0.000005 + 0.000015)
```

### Why NOT Separate Tables?

**Alternative Considered:** Separate `fact_evm_l1_transactions` and `fact_evm_l2_transactions`

**Problems:**
- ❌ Duplicates ~95% of logic (only fee fields differ)
- ❌ Downstream queries must UNION both tables
- ❌ Schema drift risk between L1 and L2 implementations
- ❌ Complicates chain-aware incremental logic

**Current Approach Benefits:**
- ✅ Single `fact_evm_transactions` table (simple UNION ALL)
- ✅ Downstream queries work for both L1 and L2
- ✅ NULL compression makes storage cost negligible
- ✅ Clear which chains are L2 via `l1_fee IS NOT NULL`

### Provider-Specific Notes

**Goldsky** (Abstract):
- Provides `l1_fee` directly in transaction data
- Provides `l1_transaction_metadata` as JSON variant
- No additional calculation needed at Bronze

**Dune** (if used for L2 chains):
- May provide L1 fee in different format
- Bronze layer normalizes to standard format
- Same Gold schema regardless of provider

**Flipside** (if used for L2 chains):
- May provide separate L1 fee columns
- Bronze layer normalizes to standard format
- Same Gold schema regardless of provider

### Testing L2 Support

**Validation Query:**
```sql
-- Verify L2 fields are NULL for L1 chains, populated for L2 chains
select
    artemis_chain_id,
    count(*) as tx_count,
    count(l1_fee) as l2_tx_count,
    avg(case when l1_fee is not null then l1_fee::float else 0 end) as avg_l1_fee
from gold.evm.fact_evm_transactions
group by artemis_chain_id
order by artemis_chain_id;

-- Expected results:
-- eip155:1 (Ethereum):     l2_tx_count=0
-- eip155:8217 (Kaia):      l2_tx_count=0
-- eip155:2741 (Abstract):  l2_tx_count=tx_count (100%)
```

---

## Case 5: origin_function_signature Provider Differences

### The Problem

**Ideal State:**
All providers supply `origin_function_signature` (the function signature of the top-level transaction) for events and traces.

**Reality:**
- **Flipside**: Provides `origin_function_signature` in RAW events and traces (has data)
- **Dune**: Does NOT provide `origin_function_signature` in RAW logs or traces
- **Goldsky**: Does NOT provide `origin_function_signature` in RAW logs (no traces data)

### The Solution: Provider-Based NULL Padding

**Decision:** Set `origin_function_signature` to NULL for providers that don't supply it, rather than joining to transactions to extract it.

**Rationale:**
1. **No Core Usage**: Field not actively used in nextgen Core layer (fact_evm_decoded_events, fact_evm_token_transfers, etc.)
2. **Performance**: Eliminates unnecessary joins in Bronze layer for Dune/Goldsky
3. **Provider Consistency**: Only populate when provider gives it for free (Flipside)
4. **Schema Alignment**: Field kept for UNION ALL compatibility but set to NULL where not provided

**Implementation:**

```sql
-- Ethereum (Flipside): Has data
select
    e.origin_function_signature,  -- Provided in RAW
    ...
from raw_ethereum_events e

-- Kaia (Dune): Set to NULL
select
    null as origin_function_signature,  -- Dune doesn't provide
    ...
from raw_kaia_events re

-- Abstract (Goldsky): Set to NULL
select
    null as origin_function_signature,  -- Goldsky doesn't provide
    ...
from raw_abstract_events re
```

**Gold Layer Comments:**
- Ethereum: `origin_function_signature,  -- Flipside provides (has data)`
- Kaia: `origin_function_signature,  -- ⚠️ Always NULL (Dune doesn't provide) - SCHEMA ALIGNMENT ONLY`
- Abstract: `origin_function_signature,  -- ⚠️ Always NULL (Goldsky doesn't provide) - SCHEMA ALIGNMENT ONLY`

**Performance Impact:**
- **Before**: 3 unnecessary joins (Kaia Bronze events, Kaia Bronze traces, Abstract Bronze events)
- **After**: 0 joins (eliminated all for origin_function_signature)
- **Result**: Simplified Bronze layer, faster builds

**Future Consideration:** If Core layer usage emerges, can add joins back (field is nullable, no schema changes needed).

**Reference:** See [ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md](../analyses/ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md) for detailed analysis.

---

## References

**Source Documents:**
- `models/chains/agents/plans/USDT_ON_ETHEREUM_HANDLING.md`
- `models/chains/agents/plans/BACKGROUND_ON_USDT_ETHEREUM_ISSUE.md`

**Related Documentation:**
- `agents/DESIGN_DECISIONS.md` - Core architectural decisions
- `agents/ARCHITECTURE.md` - Overall system architecture
- `agents/PROCESS_FLOW.md` - Layer-by-layer data flow
