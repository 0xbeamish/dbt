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

## Case 1: Provider-Specific Transaction Address Availability in Events

### The Problem

**Provider Inconsistency:**
Not all providers supply transaction sender/recipient addresses (`tx_from_address`, `tx_to_address`) in event log data.

**Provider Reality:**
- **Flipside**: ✅ Provides `origin_from_address` and `origin_to_address` in RAW events (already has transaction context)
- **Dune**: ✅ Provides `TX_FROM_HEX` in RAW events (no join needed)
- **Goldsky**: ❌ Does NOT provide transaction addresses in RAW event logs (requires join to transactions)

**Impact:**
- Non-standard token events (like USDT Issue/Redeem) need `tx_from_address` to determine minter/burner
- Goldsky cannot derive this from events alone

### The Solution: Provider-Specific Enrichment

**Strategy:**
1. **Flipside & Dune (Bronze):** Rename provider fields to `tx_from_address`/`tx_to_address` - no join needed
2. **Goldsky (Silver):** Join events to transactions to enrich with `tx_from_address`/`tx_to_address`
3. **Core Layer:** All providers have uniform schema with transaction addresses available

### Implementation

#### Flipside (Ethereum) - Bronze Layer

**File:** `bronze_ethereum_events.sql`

**What:** Rename existing RAW fields (no join needed)

```sql
select
    lower(e.origin_from_address) as tx_from_address,  -- Flipside provides in RAW
    lower(e.origin_to_address) as tx_to_address,      -- Flipside provides in RAW
    ...
from raw_ethereum_events e
```

**Silver Layer:** Simple pass-through from Bronze (no enrichment)

#### Dune (Kaia) - Bronze Layer

**File:** `bronze_kaia_events.sql`

**What:** Rename existing RAW fields (no join needed)

```sql
select
    lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- Dune provides in RAW
    ...
from raw_kaia_events re
```

**Silver Layer:** Simple pass-through from Bronze (no enrichment)

#### Goldsky (Abstract) - Silver Layer

**File:** `silver_abstract_events.sql`

**What:** Join to transactions to enrich with transaction addresses

```sql
events_enriched as (
    -- Goldsky limitation: tx addresses not in logs, must join to transactions
    select
        e.*,
        lower(t.from_address) as tx_from_address,  -- Enriched from transactions
        lower(t.to_address) as tx_to_address,      -- Enriched from transactions
        -- Recompute hash including new enrichment
        md5(concat_ws('|',
            e.source_row_hash,  -- Existing Bronze hash
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), '')
        )) as source_row_hash
    from bronze_events e
    inner join {{ ref("silver_abstract_transactions") }} t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)
```

**Why Here:**
- Goldsky doesn't provide transaction addresses in event logs
- Silver layer is appropriate for provider-specific enrichment
- Hash recomputation includes new enrichment (detects transaction address changes)
- Bronze hash preserved for lineage

---

## Case 2: Non-Standard ERC-20 Tokens (USDT Issue/Redeem Events)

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
- Requires `tx_from_address` (transaction sender) to derive minter/burner

### The Solution: Hybrid Standardization

**Strategy:**
1. **Transaction addresses available:** All providers supply `tx_from_address` via Bronze (Flipside, Dune) or Silver (Goldsky) enrichment (see Case 1)
2. **Flag at Core Layer:** Expand `is_token_transfer` to include USDT Issue/Redeem events
3. **Standardize at Core Layer:** Map non-standard events to standard Transfer pattern using `tx_from_address`

### Implementation

#### Step 1: Flag Token Transfers at Core Layer

**File:** `fact_evm_decoded_events.sql`

**What:** Include USDT Issue/Redeem events as token transfers

> **NOTE (PR #3397):** The `is_token_transfer` boolean flag has been replaced by config-driven classification. Token transfers are now identified via `event_category = 'token_transfer'` from `gold_events_metadata`, and extraction rules are defined in `token_transfer_extraction_config.sql`. The CASE-based approach described below reflects the original design; the current implementation uses `build_token_transfer_extraction()` macro.

```sql
-- Original pattern (now replaced by config-driven classification):
(
    (event_name = 'Transfer' and data != '0x')  -- Standard Transfer events (filter out empty data)
    or event_name in ('Issue', 'Redeem')        -- USDT Issue/Redeem events (non-standard mint/burn)
) as is_token_transfer
```

**Why Here:**
- Uses decoded `event_name` instead of raw `topic_0` hashes (cleaner, more maintainable)
- Classification used by downstream fact_evm_token_transfers
- Makes USDT exception explicit and visible
- Now driven by `gold_events_metadata` dimension table (migrated from external `dim_events_silver`)

#### Step 2: Standardize at Core Layer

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
- ✅ Provider-agnostic transaction address availability (Case 1 handles provider differences)
- ✅ Explicit flagging (Core decoded events)
- ✅ Centralized standardization (Core token transfers)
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

## Case 3: Genesis Transactions (Ethereum Launch Day)

### The Problem

**Standard Transaction Assumption:**
All transactions have standard metadata (fees, gas price, nonce, etc.)

**Genesis Reality:**
Ethereum's launch day (July 29, 2015) included special genesis transactions:
- Initial ETH allocations (~8,893 rows)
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

### Existence-Based Incremental Filter Pattern

**The Pattern:**
```sql
{% if is_incremental() %}
    where tx_hash not in (select transaction_hash from {{ this }})
{% endif %}
```

**Why Existence-Based (not Date-Based)?**

| Approach | Static Historical Data | Streaming Data |
|----------|------------------------|----------------|
| **Date filter** | ❌ Returns 0 rows but still executes query | ✅ Filters to recent window |
| **Existence filter** | ✅ Skips entirely when already loaded | ❌ Slow for large tables |

Genesis transactions have a fixed date (2015-07-29). A date filter like `block_timestamp >= CURRENT_DATE - 7` would:
1. Execute the query against the source table
2. Return 0 rows (all data is from 2015)
3. Waste compute on every incremental run

The existence filter checks if data already exists in target and skips the source entirely.

**Shared Pattern:** HyperEVM backfill/missing events use the same pattern (see Case 9)

**When to Use Each:**

| Data Type | Filter Pattern | Example |
|-----------|----------------|---------|
| Streaming (new data daily) | Date-based | `bronze_ethereum_transactions.sql` |
| Static historical (one-time load) | Existence-based | `bronze_ethereum_genesis_transactions.sql` |
| Gap-fill/backfill | Existence-based | `bronze_hyperevm_backfill_events.sql` |

---

## Case 4: Silver Events Hash Recomputation (Goldsky Only)

### The Problem

**Normal Silver Behavior:**
Most Silver tables pass through Bronze `source_row_hash` unchanged (Flipside, Dune).

**Goldsky Silver Events Exception:**
Goldsky Silver events enriches data with `tx_from_address` and `tx_to_address` (via join to transactions), requiring hash recomputation.

### The Solution

**Provider-Specific Pattern:**

**Flipside & Dune:** Bronze provides transaction addresses → Silver pass-through (no hash recomputation)

**Goldsky:** Bronze lacks transaction addresses → Silver joins to transactions → Recompute hash

**Goldsky Implementation:**
```sql
events_enriched as (
    select
        e.*,
        lower(t.from_address) as tx_from_address,
        lower(t.to_address) as tx_to_address,
        -- Recompute hash including new enrichment
        md5(concat_ws('|',
            e.source_row_hash,                       -- Existing Bronze hash
            coalesce(lower(t.to_address), ''),
            coalesce(lower(t.from_address), '')      -- New Silver enrichment
        )) as source_row_hash                        -- Recomputed Silver hash
    from bronze_events e
    inner join {{ ref("silver_abstract_transactions") }} t
        on e.transaction_hash = t.transaction_hash
        and e.block_number = t.block_number
)
```

**Why Recompute:**
- **Change Detection:** Detects transaction address corrections/changes
- **Incremental Efficiency:** Silver hash includes enrichment, not just Bronze fields
- **Data Lineage:** Bronze hash implicitly preserved (part of Silver hash computation)

**Downstream Usage:**
- Silver incremental filtering uses recomputed `source_row_hash`
- Gold/Core carry forward Silver hash (includes both Bronze data and transaction addresses)
- No need for separate `bronze_source_row_hash` column (Bronze hash is input to Silver hash)

---

## Case 5: Chain-Specific Native Token Handling

### The Problem

**Cross-Chain Challenge:**
- Different chains have different native tokens (ETH, KAIA, etc.)
- Native tokens don't have contract addresses (they're not ERC-20)
- Need synthetic contract address for unified processing

### The Solution

**Synthetic Contract Address Pattern:**
```sql
-- Example: Ethereum native token (ETH)
native_token_contract_address = 'eip155:1:native'

-- Pattern: {legacy_chain_agnostic_id}:native
-- - eip155:1:native (Ethereum ETH)
-- - eip155:8217:native (Kaia KAIA)
-- - eip155:2741:native (Abstract ETH)
```

**Source of Truth:**
- Stored in `gold_chains_metadata`
- Controlled in seed file (`chains_seed.csv`)
- Consistent across all models

**Benefits:**
- Native transfers union cleanly with token transfers
- Joins to pricing tables work consistently
- Chain-specific without hardcoding in models

---

## Case 6: Multi-Chain Block Number Collisions

### The Problem

**Single-Chain Assumption:**
Block numbers are unique identifiers (Ethereum block 18,000,000 is unique)

**Multi-Chain Reality:**
Block 18,000,000 exists on Ethereum AND Base AND Kaia, etc.

### The Solution

**Unique Key Enhancement:**
```sql
-- Single-chain (Gold layer per chain)
unique_key = "block_number"

-- Multi-chain (Unified layer - all EVM chains)
unique_key = ["artemis_chain_id", "block_number"]
```

**Applied To All Entity Types:**
| Entity | Single-Chain (Gold) | Multi-Chain (Unified) |
|--------|---------------------|----------------------|
| Blocks | `block_number` | `[artemis_chain_id, block_number]` |
| Transactions | `transaction_hash` | `[artemis_chain_id, transaction_hash]` |
| Events | `[transaction_hash, event_index]` | `[artemis_chain_id, transaction_hash, event_index]` |
| Traces | `[transaction_hash, trace_index]` | `[artemis_chain_id, transaction_hash, trace_index]` |

**Why `artemis_chain_id`:**
- Immutable identifier (UUID derived from chain code + vm_type)
- Doesn't change even if chain metadata changes
- Consistent across all SCD Type 2 versions of `gold_chains_metadata`

---

## Case 9: HyperEVM Backfill & Missing Events

### The Problem

**Data Quality Issues:**
HyperEVM Goldsky source has three data quality challenges:
1. **Backfill data**: Historical gap-fill from separate `raw_hyperevm_backfill_logs_parquet` source (~81M rows)
2. **Missing events**: Manual gap-fill from `missing_hyperevm_logs` JSON source (~133K rows)
3. **Bad transactions**: Two known corrupt transactions that must be excluded

### Root Cause Analysis: Excluded Transactions

Two specific transactions contain corrupt/malformed event log data in the Goldsky parquet source:

| Transaction Hash | Issue | Impact |
|------------------|-------|--------|
| `0x0e9a896f0d466f2080c84a37242160ab09fb84677f6b42237bffc693109324c1` | Truncated topic fields | Schema validation failure in Bronze |
| `0x52c08720d2812d2e43c93a6783b8799b5c7520cd84b7929b23a3afdc5af3de1d` | Malformed data field | Parsing failure in Bronze |

**How Identified:**
- Discovered during initial HyperEVM integration when Bronze layer validation failed
- Manual inspection confirmed corrupt data at source (not a transformation issue)
- Cross-referenced with HyperEVM block explorer - these transactions exist but their event logs are not retrievable
- Carried forward from legacy `fact_hyperevm_events.sql` filtered_backfill CTE

**Could This Happen Again?**
- Yes, Goldsky source data quality issues can occur with any chain
- Monitor Bronze layer validation tests for early detection
- If new corrupt transactions appear, add to the exclusion list in Bronze layer

**Data Impact:**
- Excludes 2 transactions from ~millions of HyperEVM events (<0.0001% data loss)
- No material impact on analytics or downstream models

### The Solution: Multi-Source UNION in Silver

**Pattern:** Same as Ethereum Genesis Transactions (Case 3)

**Files:**
```
RAW:    raw_hyperevm_events.sql, raw_hyperevm_backfill_events.sql, raw_hyperevm_missing_events.sql
Bronze: bronze_hyperevm_events.sql (with excluded tx filter), bronze_hyperevm_backfill_events.sql, bronze_hyperevm_missing_events.sql
Silver: silver_hyperevm_events.sql (UNION ALL of all 3 sources)
```

### Bronze Layer: Incremental Materialization for Static Data

**Why Incremental (not View)?**
- Backfill table is 81M rows - too large to re-read on every downstream run
- Same pattern as Ethereum genesis transactions (Case 3)
- Static historical data doesn't need date-based filtering

**Existence-Based vs Date-Based Incremental Filters:**

| Filter Type | Use Case | Pattern |
|-------------|----------|---------|
| **Date-based** | Streaming data with recent timestamps | `WHERE block_timestamp >= CURRENT_DATE - N` |
| **Existence-based** | Static historical data (genesis, backfill) | `WHERE (pk) NOT IN (SELECT pk FROM {{ this }})` |

**Why Date Filter Fails for Backfill:**
- Backfill data has historical timestamps (not recent)
- Date filter would return 0 rows but still execute the query
- Existence filter skips entirely when data already loaded

**Implementation (Bronze backfill layer):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_backfill_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_HYPEREVM_SMALL',
    database="BRONZE",
    schema="HYPEREVM"
) }}

with raw_backfill as (
    select * from {{ ref("raw_hyperevm_backfill_events") }}
    where transaction_hash not in (
        '0x0e9a896f0d466f2080c84a37242160ab09fb84677f6b42237bffc693109324c1',
        '0x52c08720d2812d2e43c93a6783b8799b5c7520cd84b7929b23a3afdc5af3de1d'
    )
    -- EXISTENCE-BASED INCREMENTAL FILTER (for static historical data)
    -- Pattern: Skip rows that already exist in target table
    -- Why not date filter? Backfill data is historical with scattered dates, not recent timestamps
    -- Reference: bronze_ethereum_genesis_transactions.sql uses same pattern
    {% if is_incremental() %}
        and (lower(transaction_hash), log_index) not in (
            select transaction_hash, event_index from {{ this }}
        )
    {% endif %}
),
```

### Silver Layer: Jinja Conditionals for Incremental Efficiency

**Why Jinja Conditionals (not just Date Filters)?**

The Silver layer uses `{% if not is_incremental() %}` to completely exclude backfill/missing CTEs from incremental runs:

```sql
{% if not is_incremental() %}
bronze_backfill as (select * from {{ ref("bronze_hyperevm_backfill_events") }}),
bronze_missing as (select * from {{ ref("bronze_hyperevm_missing_events") }}),
-- Pre-compute distinct transaction hashes...
{% endif %}
```

**Critical Difference:**
- **Date filter approach**: Query still executes, just returns 0 rows (wastes compute)
- **Jinja conditional approach**: Query NOT compiled into SQL at all (no compute)

**The Logic is Fundamentally Different:**

| Run Type | Main Events | Backfill | Missing | Deduplication Logic |
|----------|-------------|----------|---------|---------------------|
| `--full-refresh` | ✅ Include | ✅ Include | ✅ Include | Anti-join deduplication (backfill > main > missing) |
| Incremental | ✅ Include | ❌ Exclude | ❌ Exclude | Pass-through (no deduplication needed) |

On `--full-refresh`, we need complex anti-join logic to dedupe overlapping data.
On incremental, backfill/missing are already in the target table - only new main events matter.

**Anti-Join Deduplication Pattern:**
```sql
unified_events as (
    {% if not is_incremental() %}
    -- Main events: exclude transactions that exist in backfill (backfill takes precedence)
    select e.* from bronze_events e
    left join backfill_tx_hashes b on e.transaction_hash = b.transaction_hash
    where b.transaction_hash is null
    union all
    -- Backfill events: include all (highest priority)
    select * from bronze_backfill
    union all
    -- Missing events: exclude transactions that exist in main or backfill (gap-fill only)
    select m.* from bronze_missing m
    left join main_and_backfill_tx_hashes mb on m.transaction_hash = mb.transaction_hash
    where mb.transaction_hash is null
    {% else %}
    -- Incremental: only process main bronze events (backfill/missing already loaded)
    select * from bronze_events
    {% endif %}
)
```

**Pre-computed Hash CTEs for Efficient Anti-Joins:**
```sql
-- Pre-compute distinct transaction hashes for efficient anti-join lookups
backfill_tx_hashes as (
    select distinct transaction_hash from bronze_backfill
),
main_and_backfill_tx_hashes as (
    select distinct transaction_hash from bronze_events
    union  -- UNION (not UNION ALL) implicitly dedupes overlapping hashes
    select distinct transaction_hash from bronze_backfill
),
```

**Excluded Transactions (Bronze layer):**
```sql
and transaction_hash not in (
    '0x0e9a896f0d466f2080c84a37242160ab09fb84677f6b42237bffc693109324c1',
    '0x52c08720d2812d2e43c93a6783b8799b5c7520cd84b7929b23a3afdc5af3de1d'
)
```

### Priority-Based Deduplication

**Data Priority (highest to lowest):**
1. **Backfill**: Highest priority - official gap-fill from Goldsky
2. **Main**: Standard streaming data
3. **Missing**: Lowest priority - manual gap-fill only where no other data exists

**Anti-Join Logic:**
- Main events: `LEFT JOIN backfill WHERE backfill.tx IS NULL` (exclude if in backfill)
- Missing events: `LEFT JOIN (main UNION backfill) WHERE combined.tx IS NULL` (exclude if in either)

### Key Points Summary

- Backfill/missing only included on `--full-refresh` (static historical data)
- Bronze uses existence-based filter for static data (not date-based)
- Silver uses Jinja conditionals to exclude static data CTEs from incremental runs entirely
- Priority: backfill > main > missing (backfill takes precedence)
- Bad transactions filtered in Bronze layer with explicit exclusion list
- Gold layer unchanged (references Silver transparently)
- Pattern mirrors Ethereum genesis transactions (Case 3)

---

## Best Practices for Handling New Edge Cases

### 1. Enrich Upstream, Standardize Downstream

**Do:**
- Join to source tables at Bronze/Silver to get missing data
- Add flags/indicators at Unified layer
- Apply standardization logic at Core layer

**Don't:**
- Create special-case logic past Silver layers
- Bypass core pipeline logic
- Duplicate standardization across layers

### 2. Document Edge Cases

**Required:**
- Comment explaining WHY the edge case exists
- Reference to source documentation (contract address, EIP, etc.)
- Example of the non-standard pattern
- Link to evaluation document if complex

### 3. Test Edge Cases Explicitly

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

## L2 Chains (Abstract and Rollups)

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

> **Note:** Case 7 is missing from this document (cases jump from 6 to 8). This numbering gap was present in the original document.

## Case 8: origin_function_signature Provider Differences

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

**Related Documentation:**
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Core architectural decisions
- [ARCHITECTURE.md](./ARCHITECTURE.md) - Overall system architecture
- PROCESS_FLOW.md - Layer-by-layer data flow (archived to `../archive/overview/PROCESS_FLOW.md`)
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables and SCD Type 2 implementation
- [OVERVIEW.md](./OVERVIEW.md) - High-level system overview
