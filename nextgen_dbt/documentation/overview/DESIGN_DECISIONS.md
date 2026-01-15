# Design Decisions: NextGen DBT Architecture

This document captures critical architectural decisions made during the development of the NextGen DBT pipeline. These decisions form the foundation of the system and should be understood before making changes.

---

## 1. Hash-Based Incremental Strategy

### Decision: Use Content Hash for Change Detection

**Problem:** How do we efficiently detect when upstream data has been corrected or changed?

**Solution:** Implement a dual-layer detection mechanism:
1. **Unique Key** (e.g., `block_number`, `transaction_hash`) - Identifies *which* record
2. **Content Hash** (`source_row_hash`) - Detects *if* the record content has changed

### How It Works

**Key Principle:** Hash is a content fingerprint, NOT part of the unique key

```sql
-- ✅ CORRECT Configuration
{{ config(
    unique_key="transaction_hash",  -- Natural key only
    incremental_strategy="merge"
) }}
```

**Why This Matters:**
- `unique_key` identifies the record (one row per unique_key value)
- `source_row_hash` detects content changes (content fingerprint)
- If hash were in `unique_key`, changed records would create duplicates ❌
- By keeping hash OUT of `unique_key`, we get updates instead ✅

**Example: Block Gas Used Correction**
```
Block 18,000,000 gas_used changes from 15,000,000 to 15,000,001:

1. Unique key (block_number=18000000) stays the same
2. Hash changes (because gas_used is in the hash)
3. Filter detects: (18000000, new_hash) NOT IN target
4. Merge strategy: Finds existing row with block_number=18000000
5. Result: UPDATES existing row (not create duplicate) ✅
```

**Detection Logic:**
- **New record:** Unique key doesn't exist → Insert
- **Unchanged record:** Unique key exists AND hash matches → Skip
- **Changed record:** Unique key exists BUT hash differs → Update

### Hash Computation Location

**Decision:** Compute hash once at Bronze layer, carry forward to downstream layers

**Rationale:**
- **Single source of truth:** Hash computed once, consistently
- **Performance:** Avoid redundant MD5 computations
- **Consistency:** Same hash definition across all layers
- **Exception:** Silver events recomputes hash when adding enrichments (see below)

---

## 2. Hash Composition Philosophy

### Decision: Hash Only Mutable/Correctable Fields

**Problem:** What fields should be included in the content hash?

**Solution:** Include ONLY fields that can change and represent actual content/state. Exclude immutable fields and metadata.

### Fields to EXCLUDE from Hash

**Immutable Blockchain Data:**
- Unique keys (`block_number`, `transaction_hash`, `event_index`, `trace_index`)
- Cryptographically derived values (`block_hash`, `parent_hash`)
- Timestamps (`block_timestamp`) - block time never changes
- Positional data (`transaction_index`) - immutable once confirmed
- Status flags (`tx_succeeded`, `event_removed`) - immutable historical facts
- Signature components (`r`, `s`, `v`) - immutable cryptographic data
- Merkle roots (`receipts_root`, `state_root`, `transactions_root`)

**Metadata/Tracking Columns:**
- `source_system` - Pipeline metadata
- `ingested_at` - First ingestion timestamp (preserved via `merge_exclude_columns`)
- `updated_at` - Modification timestamp (always updated)
- `source_row_hash` - The hash itself (can't include itself!)
- Computed columns derived from hashed fields (`block_date` from `block_timestamp`)

### Fields to INCLUDE in Hash

**Mutable/Correctable Content:**
- User-facing values (`from_address`, `to_address`, `value`, `gas_used`)
- Transaction data (`input_data`, `gas_price`, `effective_gas_price`)
- Event data (`contract_address`, `topics`, `data`)
- Trace data (`call_type`, `sub_traces`, `trace_address`)
- Block metrics (`tx_count`, `gas_limit`, `size`, `miner`)

**Example: Transaction Hash**
```sql
md5(concat_ws('|',
    coalesce(lower(from_address), ''),      -- ✅ Can be corrected if misidentified
    coalesce(lower(to_address), ''),        -- ✅ Can be corrected
    coalesce(value_precise_raw::varchar, ''), -- ✅ Can be corrected
    coalesce(input_data, ''),               -- ✅ Can be corrected
    coalesce(gas_used::varchar, ''),        -- ✅ Can be corrected
    coalesce(gas_price::varchar, '')        -- ✅ Can be corrected
    -- ❌ NOT transaction_hash (unique key)
    -- ❌ NOT block_timestamp (immutable)
    -- ❌ NOT tx_succeeded (immutable status)
)) as source_row_hash
```

### Benefits

1. **Noise Reduction:** Exclude immutable fields that add no change detection value
2. **Performance:** Smaller hash inputs = faster MD5 computation
3. **Clarity:** Hash composition clearly shows what matters for change detection
4. **Efficiency:** **90-95% of records skipped on subsequent runs** (1% typical change rate)

**Production Validation** (proven across 3 providers):
- **Ethereum (Flipside)**: 3M row window → 30K changed (1%)
- **Kaia (Dune)**: 300K row window → 3K changed (1%)
- **Abstract (Goldsky)**: 30K row window → 300 changed (1%)
- **Time savings**: ~60-120 seconds → ~5-10 seconds per layer

---

## 3. Hash Recomputation Strategy (Silver Events Exception)

### Decision: Recompute Hash by Hashing the Existing Hash + New Fields

**Problem:** Silver events enriches Bronze data with `tx_from_address`. Should we:
- A) Recompute hash from all original Bronze fields + new field?
- B) Hash the existing Bronze hash + new field?

**Solution:** Use Approach B - Hash of Hash ✅

```sql
-- ✅ RECOMMENDED: Hash the Bronze hash + new enrichment
md5(concat_ws('|',
    source_row_hash,                    -- Existing Bronze hash
    coalesce(lower(tx_from_address), '') -- New Silver enrichment
)) as source_row_hash
```

**Why This Works:**
- Bronze hash changes → Silver hash changes (change detected)
- `tx_from_address` changes → Silver hash changes (change detected)
- Same inputs → Same hash (deterministic)
- **Mathematically valid:** MD5 is deterministic regardless of input type

**Benefits:**
1. **Simpler Code:** Only 2 values to concatenate (vs 9+ Bronze fields)
2. **More Maintainable:** Auto-adapts if Bronze hash fields change
3. **Better Performance:** Fewer values to hash = faster
4. **Clear Intent:** Code clearly shows "add tx_from_address to existing hash"
5. **Robust:** Single source of truth remains in Bronze

**Alternative (NOT Recommended):**
```sql
-- ❌ FRAGILE: Must manually list all Bronze fields
md5(concat_ws('|',
    coalesce(lower(contract_address), ''),
    coalesce(topic_0, ''),
    coalesce(topic_1, ''),
    coalesce(topic_2, ''),
    coalesce(topic_3, ''),
    coalesce(data, ''),
    coalesce(lower(tx_from_address), ''),  -- Enrichment field
    coalesce(lower(tx_to_address), '')     -- Must maintain this list!
)) as source_row_hash
```

**Note:** `tx_from_address` and `tx_to_address` are transaction-level fields enriched in Silver for events (provider-dependent: Flipside/Dune provide in RAW, Goldsky requires Silver join).

### Preserve Original Hash for Lineage

**Decision:** Keep both `bronze_source_row_hash` and `source_row_hash` in Silver events

**Rationale:**
- **Data Lineage:** Can trace back to original Bronze hash
- **Debugging:** Can identify if change was due to Bronze field vs `tx_from_address`
- **Auditing:** Better data quality visibility
- **Low Cost:** Minimal storage (~32GB per billion events)

```sql
events_with_hash as (
    select
        *,
        source_row_hash as bronze_source_row_hash,  -- Preserve original
        md5(concat_ws('|',
            source_row_hash,
            coalesce(lower(tx_from_address), '')
        )) as source_row_hash  -- Recomputed Silver hash
    from events_with_tx_info
)
```

---

## 4. Unique Key Definitions

### Decision: Use Natural Blockchain Identifiers

**Problem:** What should uniquely identify each record type?

**Solution:** Use the natural blockchain identifiers that reflect the actual uniqueness of blockchain data

| Entity | Unique Key | Rationale |
|--------|-----------|-----------|
| **Blocks** | `block_number` | Block numbers are globally unique and sequential |
| **Transactions** | `transaction_hash` | Transaction hashes are cryptographically unique |
| **Events** | `[transaction_hash, event_index]` | Events are unique within a transaction |
| **Traces** | `[transaction_hash, trace_index]` | Traces are unique within a transaction |

**For Multi-Chain (Unified Layer):**
- Add `artemis_chain_id` to all unique keys
- Example: `[artemis_chain_id, transaction_hash]`
- Ensures uniqueness across chains

---

## 5. Layer-by-Layer Filtering Strategy

### Decision: Different Filtering Strategies Per Layer

| Layer | Materialization | Hash Computation | Filtering Strategy | Rationale |
|-------|----------------|------------------|-------------------|-----------|
| **RAW** | Incremental | ❌ None | Timestamp (5-day lookback) | Direct from source, no transformations |
| **BRONZE** | Incremental | ✅ Compute | `(unique_key, hash) NOT IN` | First transformation layer, establish hash |
| **SILVER** | Incremental | ❌ Carry forward* | `hash NOT IN` | Hash-based change detection, enrichments |
| **GOLD** | **VIEW** | ❌ Carry forward | **No filtering** (views Silver) | Thin abstraction layer, Silver handles logic |
| **UNIFIED** | Incremental | ❌ Carry forward | Chain-aware + hash | Multi-chain aggregation, efficient filtering |
| **CORE** | Incremental | ❌ Carry forward | Chain-aware + hash | Complex joins, pricing enrichments |

*Exception: Silver events recomputes hash when adding `tx_from_address`

**Why Different Strategies:**
- **Bronze:** Full hash filtering because this is where data quality matters most
- **Silver:** Hash filtering because we're enriching/transforming
- **Gold:** **Views only** - all incremental logic and clustering handled in Silver (avoids double-processing)
- **Unified:** Chain-aware hash filtering for multi-chain aggregation
- **CORE:** Chain-aware hash filtering because complex enrichments (pricing) can change

**Critical Gold Layer Change** (as of Goldsky/Abstract migration):
- Gold is now materialized as `view` (NOT incremental)
- Silver handles all incremental logic, clustering, and filtering
- Gold provides clean abstraction layer for cross-chain consumption
- Pattern is consistent across all 3 providers: Flipside (Ethereum), Dune (Kaia), Goldsky (Abstract)
- **Why**: Avoids double-processing, maintains single source of truth in Silver, simplifies Gold layer

---

## 6. Chain-Aware Incremental Strategy

### Decision: New Chains Get Full Load, Existing Chains Get Hash-Based Filtering

**Problem:** How do we seamlessly onboard new chains without manual code changes?

**Solution:** Dual-path filtering logic

```sql
(
    -- Path 1: New chain (not in target table) → Full load
    source.chain NOT IN (
        SELECT chain FROM target_table
    )
    OR
    -- Path 2: Existing chain → Hash-based filtering
    (
        source.chain IN (
            SELECT chain FROM target_table
        )
        AND (unique_key, artemis_chain_id, source_row_hash) NOT IN (
            SELECT unique_key, artemis_chain_id, source_row_hash
            FROM target_table
            WHERE block_date >= dateadd(day, -3, sysdate())
        )
    )
)
```

**Benefits:**
- **Seamless Onboarding:** New chains automatically get full historical load
- **Efficiency:** Existing chains skip unchanged records (90-95% savings, 1% typical change rate)
- **No Code Changes:** Adding new chains requires no filter updates (just UNION ALL)
- **Chain Independence:** Each chain's filtering is evaluated independently

**Production Validation** (3-chain, 3-provider pattern):
- **Ethereum** (Flipside, L1): First implementation, established the standard
- **Kaia** (Dune, L1): Second implementation, validated provider-agnostic design
- **Abstract** (Goldsky, L2): Third implementation, confirmed L2 support and 3-provider pattern
- All 3 chains use identical Gold schemas despite different providers
- All 3 chains achieve 1% typical change rate (90-95% efficiency)

---

## 6.5. Chain Metadata Injection via gold_chains_metadata

### Decision: Inject Immutable Chain Identifiers at Bronze Layer via Dimension Join

**Problem:** How do we assign consistent chain identifiers (`artemis_chain_id`, `vm_type`) to blockchain data from different chains and providers?

**Solution:** CROSS JOIN to `gold_chains_metadata` dimension table at Bronze layer to inject chain metadata.

### Pattern (Identical Across ALL Providers)

**Ethereum (Flipside)**:
```sql
-- Bronze layer: models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_transactions.sql
with raw_source as (
    select * from {{ ref("raw_ethereum_transactions") }}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,  -- 'eip155:1'
        chain,             -- 'ethereum'
        vm_type            -- 'evm'
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
)

select
    s.*,
    c.artemis_chain_id,  -- Injected: 'eip155:1'
    c.chain,            -- Injected: 'ethereum'
    c.vm_type            -- Injected: 'evm'
from raw_source s
cross join chain_assignment c
```

**Kaia (Dune)**:
```sql
-- Bronze layer: models/chains/evm/kaia/dune/bronze/bronze_kaia_transactions.sql
with raw_source as (
    select * from {{ ref("raw_kaia_transactions") }}
),

chain_assignment as (
    select
        artemis_chain_id,  -- 'eip155:8217'
        chain,             -- 'kaia'
        vm_type            -- 'evm'
    from {{ ref("gold_chains_metadata") }}
    where chain = 'kaia'
        and is_current = true
)

select
    s.*,
    c.artemis_chain_id,  -- Injected: 'eip155:8217'
    c.chain,            -- Injected: 'kaia'
    c.vm_type            -- Injected: 'evm'
from raw_source s
cross join chain_assignment c
```

**Abstract (Goldsky)**:
```sql
-- Bronze layer: models/chains/evm/abstract/goldsky/bronze/bronze_abstract_transactions.sql
with raw_source as (
    select * from {{ ref("raw_abstract_transactions") }}
),

chain_assignment as (
    select
        artemis_chain_id,  -- 'eip155:2741'
        chain,             -- 'abstract'
        vm_type            -- 'evm'
    from {{ ref("gold_chains_metadata") }}
    where chain = 'abstract'
        and is_current = true
)

select
    s.*,
    c.artemis_chain_id,  -- Injected: 'eip155:2741'
    c.chain,            -- Injected: 'abstract'
    c.vm_type            -- Injected: 'evm'
from raw_source s
cross join chain_assignment c
```

### Key Benefits

1. **Immutable Identifiers**: `artemis_chain_id` is the same across all providers
   - Ethereum: Always `eip155:1` (Flipside, Dune hypothetical, Goldsky hypothetical)
   - Kaia: Always `eip155:8217` (Dune, Flipside hypothetical)
   - Abstract: Always `eip155:2741` (Goldsky, Dune hypothetical)

2. **Provider Independence**: Pattern identical across Flipside, Dune, Goldsky
   - Only the `chain` filter value changes
   - No provider-specific logic in dimension join
   - Dimension table is completely provider-agnostic

3. **Single Source of Truth**: All chain metadata comes from `gold_chains_metadata`
   - Native token symbol, decimals, coingecko_id
   - Chain identifiers, VM type
   - Active/inactive status

4. **Downstream Simplicity**: Once injected at Bronze, carried forward through all layers
   - Silver: `select *, artemis_chain_id, vm_type from bronze`
   - Gold: `select *, artemis_chain_id, vm_type from silver`
   - Unified: UNION ALL with `artemis_chain_id` as clustering key
   - Core: Chain-aware filtering via `chain` column

5. **Cross-Chain Joins**: Enables efficient fact table joins across chains
   ```sql
   -- Unified layer clustering
   cluster_by=["artemis_chain_id", "block_date"]

   -- Efficient filtering
   where artemis_chain_id = 'eip155:1'  -- Partition pruning
   ```

### Why CROSS JOIN?

**Question**: Why CROSS JOIN instead of LEFT JOIN?

**Answer**: The `chain_metadata` CTE returns exactly 1 row (filtered to single chain with `is_current = true`).

- **CROSS JOIN**: Simpler, clearer intent (cartesian product of N rows × 1 row = N rows)
- **LEFT JOIN**: Would require `ON 1=1` (ugly) or arbitrary join condition
- **Performance**: Identical (Snowflake optimizes both to same execution plan)

### Native Token Metadata

In addition to `artemis_chain_id` and `vm_type`, Bronze can also inject **immutable** native token attributes from `gold_chains_metadata`:

```sql
chain_assignment as (
    select
        artemis_chain_id,
        vm_type,
        native_token_symbol,              -- 'ETH', 'KAIA', etc.
        native_token_decimals,            -- 18
        native_token_contract_address,    -- 'eip155:1:native'
        coingecko_id                      -- 'ethereum', 'kaia', etc.
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
)
```

**These fields are IMMUTABLE** for a given chain, so safe to store in fact tables without risk of dimension drift requiring reprocessing.

### Validation: Multi-Provider Consistency

**Test**: Do all 3 providers produce identical `artemis_chain_id` assignments?

| Chain | Provider | artemis_chain_id | vm_type | Dimension Join Pattern |
|-------|----------|------------------|---------|------------------------|
| Ethereum | Flipside | `eip155:1` | `evm` | ✅ Identical |
| Kaia | Dune | `eip155:8217` | `evm` | ✅ Identical |
| Abstract | Goldsky | `eip155:2741` | `evm` | ✅ Identical |

**Result**: ✅ **All 3 providers use identical dimension join pattern** - only the `chain` filter value differs.

---

## 7. Merge Configuration Best Practices

### Decision: Use `merge_exclude_columns` to Preserve `ingested_at`

**Problem:** How do we track both first ingestion time AND last update time?

**Solution:**
```sql
{{ config(
    unique_key="transaction_hash",
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "ingested_at"]
) }}

SELECT
    ...,
    current_timestamp::timestamp_ntz AS ingested_at,  -- First ingestion (preserved)
    current_timestamp::timestamp_ntz AS updated_at    -- Always updated
```

**How It Works:**
- **First Insert:** Both `ingested_at` and `updated_at` set to current time
- **Subsequent Updates:** Only `updated_at` changes, `ingested_at` preserved
- `merge_exclude_columns` tells DBT: "Don't update these columns during merge"

**Why This Matters:**
- `ingested_at` = when record first appeared in this layer (data lineage)
- `updated_at` = when record was last modified (change tracking)
- Enables queries like: "Show records that changed in the last 24 hours"

---

## 8. Provider-Specific Normalization at Bronze Layer

### Decision: Isolate Provider-Specific Logic to Bronze, Standardize at Silver/Gold

**Problem:** Different blockchain data providers (Flipside, Dune, Goldsky) have different data formats, units, and structures. How do we maintain a provider-agnostic pipeline?

**Solution:** Bronze layer contains ALL provider-specific normalization logic. Silver and Gold layers are 100% identical across providers.

### Provider-Specific Patterns (Validated in Production)

**Gas Price Normalization:**
- **Flipside (Ethereum)**: Gas prices in **Gwei** → Multiply by 1e9 to convert to Wei
  ```sql
  (gas_price::float * 1e9)::varchar as gas_price  -- Gwei → Wei
  ```
- **Dune (Kaia)**: Gas prices already in **Wei**, hex values → Convert hex to decimal
  ```sql
  try_to_number(gas_price, '999999999999999999999999') as gas_price  -- Hex → Decimal Wei
  ```
- **Goldsky (Abstract)**: Gas prices in **Wei**, string format → Direct passthrough
  ```sql
  gas_price::varchar as gas_price  -- Already Wei
  ```

**L1/L2 Field Population:**
- **L1 chains** (Ethereum, Kaia): `l1_fee` and `l1_transaction_metadata` are **NULL**
- **L2 chains** (Abstract): These fields are populated with L1 data availability costs
  ```sql
  -- L1 chains
  null as l1_fee,
  null as l1_transaction_metadata

  -- L2 chains
  l1_fee::varchar as l1_fee,  -- Populated
  l1_transaction_metadata::variant as l1_transaction_metadata  -- JSON with L1 gas details
  ```

**Address Normalization** (ALL providers):
- All providers convert addresses to lowercase at Bronze
- Consistent pattern: `lower(from_address) as from_address`
- Enables efficient joins without `LOWER()` calls downstream

### Why This Design Works

**1. Provider Independence:**
- Adding a new provider (e.g., QuickNode) only requires new Bronze models
- Silver, Gold, Unified, Core layers remain unchanged
- Example: Abstract (Goldsky) added with zero changes to downstream layers

**2. Single Source of Truth:**
- Silver layer establishes the "contract" for what blockchain data looks like
- All providers must normalize to this contract at Bronze
- Gold enforces 100% schema consistency (via schema.yml)

**3. L1/L2 Flexibility:**
- Unified schema accommodates both L1 and L2 chains
- L1 chains NULL-pad L2-specific fields (minimal storage cost)
- L2 chains populate L1 fee fields for accurate cost tracking

**4. Testability:**
- Can compare outputs across providers for same chain
- Validation: Ethereum (Flipside) vs Ethereum (Dune hypothetical) → identical Gold output
- Data quality issues are caught at Bronze before propagating

### Production Validation

**3 Providers, 3 Chains, Identical Schemas:**

| Chain | Provider | L1/L2 | Gas Unit (Source) | Gas Unit (Bronze) | Gold Schema |
|-------|----------|-------|-------------------|-------------------|-------------|
| **Ethereum** | Flipside | L1 | Gwei | Wei (×1e9) | Standard |
| **Kaia** | Dune | L1 | Wei (hex) | Wei (decimal) | Standard |
| **Abstract** | Goldsky | L2 | Wei (string) | Wei (string) | Standard + l1_fee |

**Key Finding**: Despite 3 different providers with 3 different formats, all produce bit-identical Gold schemas (except L2 fields which are NULL for L1 chains).

---

## 9. Transfer Model Architecture: Separate vs Unified

### Decision: Use Separate Models for Token and Native Transfers

**Problem:** How should we model transfers given that token transfers and native transfers come from different sources with different pricing logic?

**Solution:** Maintain separate models:
- `fact_evm_token_transfers` - Extracts from decoded events (Transfer events)
- `fact_evm_native_transfers` - Extracts from traces + transactions (3 sources)
- `fact_evm_transfers` - UNION ALL of both

**Alternative Considered:**
Single unified model with CASE statements to handle both transfer types in one query.

### Why Separate Models

**1. Different Data Sources**
- **Token transfers:** Come from events (ERC-20 Transfer events)
- **Native transfers:** Come from traces (call value) + transactions (tx value) + gas fees
- These are fundamentally different blockchain entities

**2. Different Pricing Logic**
- **Token transfers:** Join to pricing on `(block_date, chain, contract_address)`
  - Uses `dim_daily_chain_token_prices`
  - Includes decimals and symbol metadata
- **Native transfers:** Join to pricing on `(block_date, coingecko_id)`
  - Uses `dim_daily_token_prices_by_id`
  - Requires chain→coingecko_id mapping
  - Includes fallback pricing for genesis transactions

**3. Different Amount Calculations**
- **Token transfers:** `amount_native = amount_raw / pow(10, decimals)` (variable decimals)
- **Native transfers:** `amount_native = amount_raw / 1e18` (fixed decimals, except gas fees use 1e9)

**4. Optimization Benefits**
- Can cluster differently:
  - Token transfers: `["artemis_chain_id", "block_date", "contract_address"]`
  - Native transfers: `["artemis_chain_id", "block_date"]` (no contract_address)
- Can optimize each query independently
- Easier to debug (can query each type separately)

**5. Code Clarity**
- Each model has single, clear responsibility
- Simpler SQL (no complex CASE statements for conditional joins)
- Easier to maintain and understand

### Benefits of Current Approach

| Factor | Separate Models ✅ | Unified Model |
|--------|-------------------|---------------|
| Code Complexity | Lower | Higher (CASE statements) |
| Maintainability | Higher (clear separation) | Lower (mixed logic) |
| Optimization | Better (separate clustering) | Worse (single strategy) |
| Debugging | Easier (query each type) | Harder (filter by type) |
| Performance | Better (optimized per type) | Worse (conditional joins) |
| Schema Clarity | Clear separation | Mixed sources |

### Implementation Notes

- Both source models include `transfer_type` column ('token' or 'native')
- `fact_evm_transfers` is a simple `UNION ALL` - no complex merging logic
- Schemas must be identical for `UNION ALL` to work
- See `SCHEMA_REFERENCE.md` for full schema definitions

---

## References

**Source Documents:**
- `models/chains/agents/archive/hashing/EVALUATION_HASHING_STRATEGY.md`
- `models/chains/agents/archive/hashing/EVALUATION_HASH_COMPUTATION_OPTIMIZATION.md`
- `models/chains/agents/archive/hashing/EVALUATION_PRESERVE_BRONZE_HASH.md`
- `models/core/agents/plans/UNIFIED_TRANSFERS_APPROACH.md`

**Related Documentation:**
- `ARCHITECTURE.md` - Overall system architecture
- `INCREMENTAL_STRATEGY.md` - Detailed incremental processing guide
- `SCHEMA_REFERENCE.md` - Core layer schema definitions
- `MACROS.md` - Macro usage and patterns
