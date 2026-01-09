
## NextGen Chains Processing Architecture

### 1.1: Gold Layer as Views

**Proposal**: Gold layer materialized as **views** (not incremental tables), with all incremental logic and clustering handled in Silver.

Review patterns here:
- `nextgen_dbt/models/chains/evm/ethereum/flipside/gold/gold_ethereum_transactions.sql`
- `nextgen_dbt/models/chains/evm/kaia/dune/gold/gold_kaia_transactions.sql`

**Pattern**:
```sql
{{ config(
    alias="fact_transactions",
    materialized="view",  -- VIEW, not incremental
    database="GOLD",
    schema="ETHEREUM"
) }}

select * from {{ ref("silver_ethereum_transactions") }}
```

**Benefits**:
- **Single source of truth**: Silver handles all incremental logic
- **Avoids double-processing**: No duplicate filtering/clustering
- **Clean abstraction**: Gold provides consistent interface for unified layer
- **Consistent across providers**: Flipside, Dune, Goldsky all use identical pattern

README: `nextgen_dbt/documentation/overview/DESIGN_DECISIONS.md` (Section 5)

**Questions**:
1. **View-only materialization strategy**:
   - Does this approach make sense for Gold as a pure abstraction layer?
   - Any concerns about query performance with Gold as views (vs incremental tables)?

2. **Schema consistency enforcement**:
   - Gold schema enforced via `schema.yml` files - is this sufficient for ensuring cross-chain compatibility?
   - Should we add additional validation tests for schema alignment?

---

### 1.2: Provider-Specific Wei Normalization (Bronze Layer)

**Proposal**: Normalize all gas prices to **Wei** at Bronze layer, isolating provider-specific logic from downstream layers.

Review normalization patterns here:
- **Flipside** (Ethereum): `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_transactions.sql`
- **Dune** (Kaia): `nextgen_dbt/models/chains/evm/kaia/dune/bronze/bronze_kaia_transactions.sql`
- **Goldsky** (Abstract): `nextgen_dbt/models/chains/evm/abstract/goldsky/bronze/bronze_abstract_transactions.sql`

**Provider-Specific Transformations**:

| Provider | Gas Price (RAW) | Bronze Transformation | Result (Bronze) |
|----------|-----------------|----------------------|-----------------|
| **Flipside** | Gwei (float) | `(gas_price::float * 1e9)::varchar` | Wei (string) |
| **Dune** | Wei (hex) | `try_to_number(gas_price, '999999999999999999999999')` | Wei (decimal) |
| **Goldsky** | Wei (string) | `gas_price::varchar` | Wei (string) |

**Example (Flipside � Wei scaling required)**:
```sql
-- Bronze: Convert Gwei to Wei (multiply by 1e9)
(coalesce(gas_price::float, 0) * 1e9)::varchar as gas_price,
(coalesce(effective_gas_price::float, 0) * 1e9)::varchar as effective_gas_price
```

**Example (Dune � NO scaling, just hex conversion)**:
```sql
-- Bronze: Already Wei, just convert hex to decimal (NO multiplication)
try_to_number(gas_price, '999999999999999999999999') as gas_price,
try_to_number(effective_gas_price, '999999999999999999999999') as effective_gas_price
```

**Example (Goldsky � NO scaling, just type cast)**:
```sql
-- Bronze: Already Wei, just cast to varchar (NO multiplication)
gas_price::varchar as gas_price,
effective_gas_price::varchar as effective_gas_price
```

README: `nextgen_dbt/documentation/overview/DESIGN_DECISIONS.md` (Section 8)

**Questions**:
1. **Wei as standard unit**:
   - Does standardizing on Wei (not Gwei or Ether) at Bronze make sense for downstream calculations?
   - Any edge cases where Wei precision causes issues (e.g., very small amounts)?

2. **Provider-specific variations**:
   - Are there other provider-specific normalizations beyond gas prices we should document?
   - How should we handle new providers with different formats (e.g., QuickNode)?

3. **L1/L2 field handling**:
   - L1 chains NULL-pad `l1_fee` and `l1_transaction_metadata` - is this acceptable?

---

### 1.3: Address Normalization (Bronze Layer)

**Proposal**: Lowercase ALL address columns at Bronze layer (one-time cost) to enable fast equality joins downstream.

Review implementation here: `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_events.sql`

**Pattern**:
```sql
-- Bronze: Address normalization
lower(e.contract_address) as contract_address,
lower(e.origin_from_address) as tx_from_address,
lower(e.origin_to_address) as tx_to_address
```

**Benefit**: 3-5x faster joins (no `LOWER()` calls downstream)

**Before** (without normalization):
```sql
-- Expensive: LOWER() on both sides of join
where lower(t.from_address) = lower(d.address)
```

**After** (with normalization):
```sql
-- Fast: Direct equality (addresses lowercased at Bronze)
where t.from_address = d.address
```

README: `nextgen_dbt/documentation/overview/PROCESS_FLOW.md` (Section: Performance Optimizations #3)

**Questions**:
1. **Lowercase standard**:
   - Should we enforce lowercase for ALL address-like fields (including checksummed addresses)?
   - Any use cases where preserving original case matters?

2. **Non-EVM addresses**:
   - How should we handle non-EVM chains (Solana base58, Stellar, etc.)?
   - Should we generalize this pattern or keep it EVM-specific?

---

### 1.4: Hashing Mutable Attributes (Bronze Layer)

**Proposal**: Compute MD5 hash of ONLY mutable/correctable fields (exclude immutable blockchain data and metadata).

Review hash implementation here: `nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_events.sql:96-107`

**Hash Composition Philosophy**:

**EXCLUDED** (immutable blockchain data):
- Unique keys (`block_number`, `transaction_hash`, `event_index`)
- Timestamps (`block_timestamp`)
- Status fields (`tx_succeeded`, `event_removed`)
- Computed fields (`block_date`, `topic_data`)

**INCLUDED** (mutable/correctable content):
- Addresses (`contract_address`, `tx_from_address`, `tx_to_address`)
- Transaction data (`value`, `gas_used`, `input_data`)
- Event data (`topic_0`, `topic_1`, `topic_2`, `topic_3`, `data`)

**Example**:
```sql
md5(concat_ws('|',
    coalesce(lower(e.contract_address), ''),
    coalesce(lower(e.origin_from_address), ''),
    coalesce(lower(e.origin_to_address), ''),
    coalesce(e.topic_0, ''),
    coalesce(e.topic_1, ''),
    coalesce(e.topic_2, ''),
    coalesce(e.topic_3, ''),
    coalesce(e.data, '')
)) as source_row_hash
```

**Production validation**: 90-95% efficiency (1% typical change rate across Flipside, Dune, Goldsky)

README: `nextgen_dbt/documentation/overview/DESIGN_DECISIONS.md` (Section 2)

**Questions**:
1. **Hash composition criteria**:
   - Do the included/excluded field categories make sense for all entity types (blocks, transactions, events, traces)?
   - Any fields we're missing that SHOULD be hashed (or shouldn't be)?

2. **Efficiency validation**:
   - 1% change rate seems consistent - have you seen different patterns in stablecoin jobs?
   - Are there scenarios where change rates are much higher (e.g., pricing data)?

3. **Hash recomputation downstream**:
   - When should downstream layers recompute hash (e.g., Silver events adding `tx_from_address`)?
   - Is "hash-of-hash" pattern acceptable (vs rehashing all original fields)?

---

### 1.5: Hash-Based Incremental Filtering

**Proposal**: Use `(unique_key, hash) NOT IN` pattern to skip 90-95% of unchanged records during incremental runs.

Review filtering logic here: `nextgen_dbt/macros/incremental/chain_aware_incremental_filter.sql`

**Pattern**:
```sql
{% if is_incremental() %}
where block_date >= dateadd(day, -3, sysdate())
  and (
      transaction_hash,
      artemis_chain_id,
      source_row_hash
  ) not in (
      select transaction_hash, artemis_chain_id, source_row_hash
      from {{ this }}
      where block_date >= dateadd(day, -3, sysdate())
  )
{% endif %}
```

**Key Principle**: Hash is NOT part of unique_key config (enables updates, not duplicates)

**Config**:
```sql
{{ config(
    unique_key=["transaction_hash", "artemis_chain_id"],  -- Natural key only
    incremental_strategy="merge"
) }}
```

**Performance**:
- Ethereum (Flipside): 3M row window � 30K changed (1%)
- Kaia (Dune): 300K row window � 3K changed (1%)
- Abstract (Goldsky): 30K row window � 300 changed (1%)

README: `nextgen_dbt/documentation/overview/DESIGN_DECISIONS.md` (Section 1)

**Questions**:
1. **3-day lookback window**:
   - Is 3 days sufficient for capturing late-arriving data across all providers?
   - Have you seen longer delays requiring wider lookback windows?


### 1.6: Genesis Transactions Handling (Silver Layer)

**Proposal**: Handle genesis transactions (block 0) via `UNION ALL` in Silver, with fallback pricing for historical valuation.

Review implementation here: `nextgen_dbt/models/chains/evm/ethereum/flipside/silver/silver_ethereum_transactions.sql`

**Pattern**:
```sql
-- Regular transactions
select * from {{ ref("bronze_ethereum_transactions") }}
where {{ incremental_filter }}

UNION ALL

-- Genesis transactions (block 0)
select
    *,
    0.31 as fallback_price  -- Historical ETH price ($0.31 on July 30, 2015)
from {{ ref("bronze_ethereum_genesis_transactions") }}
where {{ incremental_filter }}
```

**Why Separate**:
- Genesis block has no gas fees (`gas_price = 0`, `gas_used = 0`)
- CoinGecko pricing unavailable for genesis date
- Fallback price enables historical USD valuation

README: `nextgen_dbt/documentation/overview/PROCESS_FLOW.md` (Special Flows #1)

**Questions**:
1. **Fallback pricing**:
   - Thoughts on how I handled the injection of genesis pricing?

3. **Other special cases**:
   - Are there other block types requiring special handling (e.g., beacon chain deposits)?
   - Should we generalize this pattern for all "special blocks"?
   - Look at the blocks table - Injected builder variables. Will this be required elsewhere?

---

### 1.7: Unified Layer Cross-Chain Aggregation

**Proposal**: UNION ALL Gold tables in unified layer (`GOLD.EVM`) with chain-aware incremental filtering.

Review unified pattern here: `nextgen_dbt/models/chains/evm/all/fact_evm_traces.sql`

**Pattern**:
```sql
with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
)

select * from {{ ref("gold_ethereum_traces") }} gt
where {{ chain_aware_incremental_filter(
    'gt',
    ['transaction_hash', 'trace_index'],
    lookback_days=3
) }}

UNION ALL

select * from {{ ref("gold_kaia_traces") }} gt_kaia
where {{ chain_aware_incremental_filter(...) }}

-- Future: Just add UNION ALL for new chains
```

**Benefits**:
- **SELECT * maintainability**: No column listing (schemas aligned at Gold)
- **Clustering**: `[artemis_chain_id, block_date]` for efficient cross-chain queries
- **Clean additions**: New chains require only new UNION ALL block

README: `nextgen_dbt/documentation/overview/PROCESS_FLOW.md` (Unified Layer section)

**Questions**:
1 **Clustering strategy**:
   - Is `[artemis_chain_id, block_date]` optimal for your query patterns?
   - Should we add additional clustering dimensions (e.g., `contract_address` for events)?

3. **Unified vs separated**:
   - Any performance concerns with 10+ chains in single unified table?
   - What have we tried here in the past?

---

### 1.8: Chain-Aware Conditional Incrementals

**Proposal**: Use `chain_aware_incremental_filter` macro to automatically handle new vs existing chains differently.

Review macro logic here: `nextgen_dbt/macros/incremental/chain_aware_incremental_filter.sql`

**Logic**:
```sql
(
    -- Path 1: New chain (not in target table) � Full load
    source.artemis_chain_id NOT IN (
        SELECT artemis_chain_id FROM existing_chains
    )
    OR
    -- Path 2: Existing chain � Hash-based incremental
    (
        source.artemis_chain_id IN (
            SELECT artemis_chain_id FROM existing_chains
        )
        AND source.block_date >= dateadd(day, -3, sysdate())
        AND (unique_key, artemis_chain_id, source_row_hash) NOT IN (
            SELECT unique_key, artemis_chain_id, source_row_hash
            FROM target_table
            WHERE block_date >= dateadd(day, -3, sysdate())
        )
    )
)
```

**Benefits**:
- **Seamless onboarding**: New chains automatically get full historical load
- **Efficiency**: Existing chains skip 90-95% unchanged records depending on lookback
- **No code changes**: Adding chain = adding UNION ALL block only
- **Chain independence**: Each chain's filtering evaluated independently

README: `nextgen_dbt/documentation/overview/DESIGN_DECISIONS.md` (Section 6)

**Questions**:
1. **Automatic detection**:
   - Does automatic new chain detection (via `existing_chains` CTE) feel safe?
   - Any scenarios where we'd want manual control over full load vs incremental?
   - One row present in the downstream for a given chain would make it switch to date incremental and not a full chain load

2. **First run behavior**:
   - When adding a new chain, full load could take hours - is this acceptable?
   - What is a current reference estimate for how long a FULL CHAIN would take to process?

3. **Backfill scenarios**:
   - How should we handle backfilling existing chains (e.g., fixing historical data)?

4. **Hash filtering inheritance**:
   - Core layer inherits chain-aware logic from unified layer - is two-level filtering clear?
   - Any concerns about "hash of hash" cascading through multiple layers?

---

## Example Queries: Schema Consistency Across Chains

### Events: Identical Schema Across All Providers

**Ethereum (Flipside):**
```sql
SELECT
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    event_index,
    contract_address,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    tx_from_address,
    tx_to_address,
    artemis_chain_id,
    vm_type,
    source_system
FROM GOLD.ETHEREUM.fact_events
WHERE block_date >= '2024-01-01'
LIMIT 10;
```

**Kaia (Dune):**
```sql
SELECT
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    event_index,
    contract_address,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    tx_from_address,
    tx_to_address,
    artemis_chain_id,
    vm_type,
    source_system
FROM GOLD.KAIA.fact_events
WHERE block_date >= '2024-01-01'
LIMIT 10;
```

**Abstract (Goldsky):**
```sql
SELECT
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    event_index,
    contract_address,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    tx_from_address,
    tx_to_address,
    artemis_chain_id,
    vm_type,
    source_system
FROM GOLD.ABSTRACT.fact_events
WHERE block_date >= '2024-01-01'
LIMIT 10;
```

**Key Point**: Identical column names and types across all 3 chains (3 providers) → enables clean `SELECT *` in unified layer.

---

### Transactions: L1 vs L2 Field Differences

**Ethereum (L1 Chain - Flipside):**
```sql
SELECT
    block_number,
    block_timestamp,
    transaction_hash,
    from_address,
    to_address,
    value,
    gas_price,            -- Wei (converted from Gwei at Bronze)
    effective_gas_price,  -- Wei (converted from Gwei at Bronze)
    gas_used,
    tx_fee,
    l1_fee,               -- NULL for L1 chains
    l1_transaction_metadata, -- NULL for L1 chains
    artemis_chain_id,
    source_system
FROM GOLD.ETHEREUM.fact_transactions
WHERE block_date >= '2024-01-01'
LIMIT 10;

-- Result: l1_fee = NULL, l1_transaction_metadata = NULL
```

**Kaia (L1 Chain - Dune):**
```sql
SELECT
    block_number,
    block_timestamp,
    transaction_hash,
    from_address,
    to_address,
    value,
    gas_price,            -- Wei (converted from hex at Bronze)
    effective_gas_price,  -- Wei (converted from hex at Bronze)
    gas_used,
    tx_fee,
    l1_fee,               -- NULL for L1 chains
    l1_transaction_metadata, -- NULL for L1 chains
    artemis_chain_id,
    source_system
FROM GOLD.KAIA.fact_transactions
WHERE block_date >= '2024-01-01'
LIMIT 10;

-- Result: l1_fee = NULL, l1_transaction_metadata = NULL
```

**Abstract (L2 Chain - Goldsky):**
```sql
SELECT
    block_number,
    block_timestamp,
    transaction_hash,
    from_address,
    to_address,
    value,
    gas_price,            -- Wei (no conversion at Bronze)
    effective_gas_price,  -- Wei (no conversion at Bronze)
    gas_used,
    tx_fee,               -- L2 execution fee
    l1_fee,               -- POPULATED: L1 data availability cost
    l1_transaction_metadata, -- POPULATED: JSON with L1 gas details
    artemis_chain_id,
    source_system
FROM GOLD.ABSTRACT.fact_transactions
WHERE block_date >= '2024-01-01'
LIMIT 10;

-- Result: l1_fee = '5000000000000' (example), l1_transaction_metadata = {l1_gas_used: 1234, l1_gas_price: 50000000000}
```

**Key Difference**: L2 chains populate `l1_fee` and `l1_transaction_metadata` for L1 data availability costs.

---

### L1 Fee Comparison Query

```sql
-- Compare total transaction costs across L1 vs L2
WITH ethereum_costs AS (
    SELECT
        'Ethereum (L1)' as chain,
        COUNT(*) as tx_count,
        SUM(tx_fee::float) as total_l2_fees,
        SUM(COALESCE(l1_fee::float, 0)) as total_l1_fees,
        SUM(tx_fee::float + COALESCE(l1_fee::float, 0)) as total_fees
    FROM GOLD.ETHEREUM.fact_transactions
    WHERE block_date >= '2024-12-01'
),
abstract_costs AS (
    SELECT
        'Abstract (L2)' as chain,
        COUNT(*) as tx_count,
        SUM(tx_fee::float) as total_l2_fees,
        SUM(COALESCE(l1_fee::float, 0)) as total_l1_fees,
        SUM(tx_fee::float + COALESCE(l1_fee::float, 0)) as total_fees
    FROM GOLD.ABSTRACT.fact_transactions
    WHERE block_date >= '2024-12-01'
)

SELECT * FROM ethereum_costs
UNION ALL
SELECT * FROM abstract_costs;

-- Expected Result:
-- Ethereum: total_l1_fees = 0 (L1 chains don't pay L1 fees)
-- Abstract: total_l1_fees > 0 (L2 chains pay for L1 data availability)
```

---


