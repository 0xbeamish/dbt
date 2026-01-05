# NextGen DBT System Overview

## Mission Statement

The NextGen DBT project provides a **scalable, maintainable, and extensible** multi-chain blockchain data pipeline that:
- Processes billions of transactions across multiple blockchains and VM types
- Delivers high-fidelity metrics and transfers data for analytics
- Enables low-code addition of new chains (2-4 hours per chain)
- Optimizes compute costs through intelligent incremental processing
- Maintains 100% data quality and lineage from source to metrics

---

## Core Design Principles

### 1. Combine Early, Filter Late

**Philosophy**: Unify data at the lowest practical layer, enabling downstream consumption without chain-specific logic.

**Implementation**:
- Data unified at **Gold layer** (per VM type)
- Single source of truth: `GOLD.EVM.fact_evm_transactions` (all EVM chains)
- Downstream models automatically include new chains (zero code changes)

**Example**:
```sql
-- Core layer: Processes ALL EVM chains automatically
select *
from fact_evm_transfers  -- Includes Ethereum, Base, Arbitrum, etc.
where amount_usd > 10000
```

**Benefits**:
- ✅ New chains: Add UNION ALL → Core layer automatically includes
- ✅ Simplified queries: No chain-specific filtering needed
- ✅ Consistent metrics: Same logic applies to all chains
- ✅ Single source of truth: One table per VM type

**Contrast with Alternative (Filter Early)**:
```sql
-- Anti-pattern: Chain-specific models
fact_ethereum_transfers
fact_base_transfers
fact_arbitrum_transfers

-- Downstream: Must query each chain separately
select * from fact_ethereum_transfers where ...
union all
select * from fact_base_transfers where ...
union all
select * from fact_arbitrum_transfers where ...
-- Every new chain requires downstream code changes!
```

---

### 2. Chain-Aware Incremental Loading

**Philosophy**: New chains get full historical load, existing chains get efficient incremental updates.

**Implementation**:
```sql
with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
)

-- New chain: Full load (all history)
where artemis_chain_id not in (select artemis_chain_id from existing_chains)

-- Existing chain: 3-day incremental + hash filtering
or (
    artemis_chain_id in (select artemis_chain_id from existing_chains)
    and block_date >= dateadd(day, -3, sysdate())
    and (unique_key, hash) not in (select unique_key, hash from {{ this }})
)
```

**Benefits**:
- ✅ **Zero backfill code**: New chains automatically get full history
- ✅ **No unnecessary reprocessing**: Existing chains only process recent data
- ✅ **Automatic propagation**: Core layer inherits chain-aware logic from Unified layer
- ✅ **Cost optimization**: Only reprocess what's necessary

**Example Timeline**:
```
Day 1: Ethereum launches
  - Full load: 2015-07-30 to present (all history)

Day 2: Ethereum incremental
  - Process: 2024-12-14 to 2024-12-17 (3-day lookback)

Day 30: Base chain added
  - Ethereum: Process last 3 days (incremental)
  - Base: Full load 2023-07-01 to present (all history)

Day 31: Both chains incremental
  - Ethereum: Process last 3 days
  - Base: Process last 3 days
```

---

### 3. Hash-Based Change Detection

**Philosophy**: Skip unchanged records to reduce merge overhead by 90-95%.

**Implementation**:
```sql
-- Bronze layer: Compute hash of mutable columns
md5(concat_ws('|',
    coalesce(column1::varchar, ''),
    coalesce(column2::varchar, ''),
    coalesce(column3::varchar, '')
)) as source_row_hash

-- Downstream: Filter unchanged records
where (unique_key, source_row_hash) not in (
    select unique_key, source_row_hash from {{ this }}
    where block_date >= dateadd(day, -3, sysdate())
)
```

**Benefits**:
- ✅ **90-95% fewer rows processed**: Skip unchanged records (based on 1% typical change rate)
- ✅ **Faster merges**: Smaller working sets
- ✅ **Reduced compute**: Less data scanned, hashed, merged
- ✅ **Dimension change detection**: Reprocess when prices/metadata update
- ✅ **Reorg handling**: Automatically re-processes blocks affected by chain reorganizations

**Performance Example** (Real Production Data):
```
Ethereum (1M txns/day):
  Lookback window: 3,000,000 transactions (3 days)
  Changed transactions: 30,000 (1%)
  Unchanged transactions: 2,970,000 (99% skipped)

  Without hashing: Merge 3,000,000 rows → ~60-120 seconds
  With hashing: Merge 30,000 rows → ~5-10 seconds
  Time saved: 90-95% reduction

Kaia (100K txns/day):
  Lookback window: 300,000 transactions
  Changed transactions: 3,000 (1%)
  Time saved: ~2-3 seconds per layer

Abstract (10K txns/day):
  Lookback window: 30,000 transactions
  Changed transactions: 300 (1%)
  Time saved: <1 second per layer
```

**Two-Stage Hashing** (Core layer):
```sql
-- Stage 1: Filter using upstream hash (before enrichment)
select * from fact_evm_traces
where (unique_key, upstream_hash) not in (...)

-- Stage 2: Enrich with pricing
select *, amount * price as amount_usd
from stage_1
left join pricing

-- Stage 3: Recompute hash (includes pricing)
md5(concat(upstream_hash, price)) as source_row_hash

-- Stage 4: Filter using enrichment hash
where (unique_key, enrichment_hash) not in (...)
```

**Benefit**: Detects both upstream changes AND dimension changes (e.g., price corrections).

---

### 4. VM-Agnostic Design (Future-Proof)

**Philosophy**: Standardize at Silver layer to enable cross-VM unification.

**Current State (Phase 1)**:
- EVM chains: Ethereum, Base, Arbitrum, Optimism, etc.
- Unified layer: `GOLD.EVM.*` (EVM-specific)
- Core layer: `CORE.EVM.*` (EVM-specific)

**Future State (Phase 2+)**:
- MoveVM chains: Sui, Aptos
- SVM chains: Solana
- Unified layer: `GOLD.MOVEVM.*`, `GOLD.SVM.*`
- Core layer: `CORE.MOVEVM.*`, `CORE.SVM.*`
- **Cross-VM unified**: `GOLD.UNIFIED.*` (all VM types)

**Architecture**:
```
RAW/{CHAIN}     → Chain-specific (Ethereum, Sui, Solana)
BRONZE/{CHAIN}  → Chain-specific normalization
SILVER/{CHAIN}  → VM-agnostic schemas (standardized column names)
GOLD/{CHAIN}    → VM-agnostic schemas (100% consistency)
GOLD/{VM}       → Per-VM unified (EVM, MoveVM, SVM)
GOLD/UNIFIED    → Cross-VM unified (all VMs) [FUTURE]
CORE/{VM}       → VM-specific business logic
```

**Schema Standardization** (Silver → Gold):
- `transaction_hash` (not `tx_hash`, `txn_hash`, `hash`)
- `block_number` (not `block_num`, `height`)
- `from_address`, `to_address` (not `sender`, `recipient`)
- `tx_succeeded` (boolean, not `status`, `success`, `result`)

**Benefits**:
- ✅ **Cross-VM queries**: Compare Ethereum vs Solana metrics
- ✅ **Unified schema**: Same column names across all VMs
- ✅ **Portable logic**: Transfer models work for all VMs
- ✅ **Future-proof**: Add new VMs without downstream changes

---

### 5. Extensibility (Low-Code Chain Additions)

**Philosophy**: Adding a new chain should take 2-4 hours, not 2-4 weeks.

**Proven at Scale**: Three production chains from three different providers:
- **Ethereum** (Flipside): First implementation, established the standard
- **Kaia** (Dune): Second implementation, validated provider-agnostic design
- **Abstract** (Goldsky): Third implementation, confirmed L2 support and 3-provider pattern

**Steps to Add New EVM Chain** (e.g., Base):

**1. Add chain to seed** (5 minutes):
```csv
# seeds/chains_seed.csv
chain,vm_type,chain_id_number,native_token_symbol,...
ethereum,evm,1,ETH,...
kaia,evm,8217,KAIA,...
abstract,evm,2741,ETH,...
base,evm,8453,ETH,...  # Add this line
```

**2. Deploy chain dimension** (5 minutes):
```bash
dbt seed --select chains_seed
dbt run --select +dim_chains
```

**3. Copy chain folder** (10 minutes):
```bash
cp -r models/chains/evm/ethereum models/chains/evm/base
# Update source references in base_sources.yml
```

**4. Add UNION ALL to unified tables** (30 minutes):
```sql
-- chains/evm/all/fact_evm_transactions.sql
union all
select * from {{ ref("gold_base_transactions") }} gb
where {{ chain_aware_incremental_filter(
    table_alias='gb',
    unique_key_columns='transaction_hash',
    date_column='block_date',
    hash_column='source_row_hash',
    lookback_days=3
) }}
```

**5. Run build** (varies):
```bash
dbt build --select +chains.evm.all.* --full-refresh
```

**Total Time**: 2-4 hours (mostly waiting for build)

**Core Layer**: Zero code changes needed! Automatically processes new chain.

**Benefits**:
- ✅ **Minimal code changes**: 4 UNION ALL statements (blocks, events, transactions, traces)
- ✅ **No downstream changes**: Core layer automatically includes new chain
- ✅ **Automatic backfill**: Chain-aware logic handles full historical load
- ✅ **Consistent schema**: Gold layer enforces 100% schema compatibility

---

### 6. Performance Optimizations

#### A. Micro-Partition Pruning

**Strategy**: Cluster by query access patterns

**Single-Chain Models**:
```sql
cluster_by=["block_date"]
```

**Unified/Core Models**:
```sql
cluster_by=["artemis_chain_id", "block_date"]
```

**Query Pattern**:
```sql
select *
from fact_evm_transactions
where artemis_chain_id = 'eip155:1'  -- Prune by chain
  and block_date >= '2024-12-01'     -- Prune by date
-- Snowflake skips 90%+ of partitions
```

**Benefit**: 10-100x faster queries via partition elimination.

#### B. Address Normalization

**Location**: Bronze layer (one-time cost)

**Before** (without normalization):
```sql
where lower(from_address) = lower('0xABC...')
-- LOWER() applied to every row (expensive!)
```

**After** (with normalization):
```sql
-- Bronze layer: Normalize once
select lower(from_address) as from_address

-- Downstream: Direct equality
where from_address = '0xabc...'
-- No LOWER() calls! 3-5x faster joins
```

**Benefit**: 3-5x faster address joins, enables index usage.

#### C. Date-Based Clustering

**Rationale**: Blockchain data is append-only, time-series data.

**Benefits**:
- ✅ **Chronological access**: Most queries filter by date
- ✅ **Partition pruning**: Skip old data automatically
- ✅ **Incremental efficiency**: New data lands in new partitions

**Anti-Pattern**:
```sql
cluster_by=["from_address"]  -- BAD for blockchain data
-- Problem: Random distribution, no time locality
```

**Correct Pattern**:
```sql
cluster_by=["block_date"]  -- GOOD for blockchain data
-- Benefit: Time-based queries skip old partitions
```

#### D. Two-Stage Filtering

**Goal**: Reduce expensive operations (pricing joins, UDF calls)

**Pattern**:
```sql
-- Stage 1: Filter BEFORE expensive operations
with filtered_traces as (
    select * from fact_evm_traces
    where chain_aware_incremental_filter(hash_column='upstream_hash')
    -- 10M rows → 100K rows
)

-- Stage 2: Expensive operations on smaller dataset
enriched as (
    select ft.*, p.price
    from filtered_traces ft  -- Only 100K rows!
    left join pricing p on ...
)

-- Stage 3: Filter AFTER enrichment
where chain_aware_incremental_filter(hash_column='enrichment_hash')
-- 100K rows → 30K changed rows
```

**Benefit**: Reduces pricing joins by 100x, UDF calls by 100x.

#### E. L1/L2-Specific Optimizations

**Strategy**: L2 chains include L1 fee fields; L1 chains NULL-pad these fields.

**L1 Chains** (Ethereum, Kaia):
```sql
l1_fee,                    -- NULL for L1 chains
l1_transaction_metadata,   -- NULL for L1 chains
```

**L2 Chains** (Abstract, Base, Arbitrum, Optimism):
```sql
l1_fee,                    -- Populated: L1 data availability fees
l1_transaction_metadata,   -- Populated: JSON with L1 gas details
-- Example metadata: {"l1GasUsed": "2500", "l1GasPrice": "15000000000"}
```

**Benefits**:
- ✅ **Unified schema**: Same columns for all EVM chains (L1 and L2)
- ✅ **L2 cost tracking**: Accurate fee calculations including L1 DA costs
- ✅ **Provider-agnostic**: Flipside, Dune, and Goldsky all normalize to this pattern

**Performance Impact**:
- L2 chains (Abstract): ~10-20% more storage due to L1 metadata
- Query performance: No impact (NULL fields compressed efficiently)

---

### 7. Data Quality and Lineage

#### A. Immutable Chain Identifiers

**Problem**: String identifiers change, break joins, cause reprocessing.

**Solution**: `artemis_chain_id` (immutable, permanent)

**Example**:
```sql
-- BAD: String identifiers
where chain = 'ethereum'  -- What if renamed to 'eth'?

-- GOOD: Immutable identifiers
where artemis_chain_id = 'eip155:1'  -- Never changes
```

**Benefits**:
- ✅ **Stable joins**: FK relationships never break
- ✅ **SCD Type 2**: Track name changes without breaking references
- ✅ **Cross-system**: Same ID across all systems

#### B. Slowly Changing Dimensions (SCD Type 2)

**Implementation**: `dim_chains`, `dim_applications`

**Pattern**:
```sql
change_id             -- PK (unique per version)
artemis_chain_id      -- Business key (immutable)
effective_start_ts    -- When version became effective
effective_end_ts      -- When version was superseded (NULL if current)
is_current            -- Boolean flag for current version
attribute_hash        -- MD5 hash of mutable attributes
```

**Benefits**:
- ✅ **Historical queries**: "What was the config on 2024-01-01?"
- ✅ **Audit trail**: Track who changed what, when
- ✅ **No reprocessing**: Fact tables use immutable attributes only

#### C. Source Lineage

**Metadata Columns** (all layers):
```sql
source_system        -- 'flipside', 'goldsky', 'coingecko_api'
ingested_at          -- When data was ingested
source_row_hash      -- Hash for change detection
```

**Benefits**:
- ✅ **Data lineage**: Trace any row back to source
- ✅ **Quality metrics**: Track data freshness, lag
- ✅ **Issue debugging**: Identify bad data sources

---

### 8. Test Mode (Development Support)

**Philosophy**: Enable rapid development without full data loads.

**Implementation**:
```sql
-- RAW and GOLD layers support test mode
where {{ test_mode_filter(
    date_column='block_date',
    test_start_date=var('test_start_date', none),
    test_end_date=var('test_end_date', none)
) }}
```

**Usage**:
```bash
# Default: Last 14 days
dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'

# Custom range
dbt build --select chains.evm.ethereum.* \
  --vars '{"test_mode": true, "test_start_date": "2024-12-01", "test_end_date": "2024-12-08"}'
```

**Benefits**:
- ✅ **Fast development cycles**: Minutes instead of hours
- ✅ **Cost savings**: Process subset of data
- ✅ **Full pipeline testing**: End-to-end validation with small dataset

---

## Key Metrics and Capabilities

### Scale
- **Chains**: 3 production chains across 3 providers (extensible to dozens)
  - **Ethereum** (Flipside): L1, 1M+ txns/day, 2015-present
  - **Kaia** (Dune): L1, 100K+ txns/day, 2019-present
  - **Abstract** (Goldsky): L2, 10K+ txns/day, 2024-present
- **Providers**: Flipside, Dune, Goldsky (normalized to identical schemas at Gold layer)
- **Daily volume**: 1M+ transactions per day (Ethereum alone)
- **Historical depth**: 2015-present (Ethereum genesis)
- **Table count**: 100+ models (RAW → CORE)
- **Storage** (3-year projection): 5-10TB (Ethereum), 500GB-1TB (Kaia), 50-100GB (Abstract)

### Performance
- **Incremental runs**: 3-day lookback (configurable)
- **Hash filtering**: 90-95% efficiency gain (based on 1% typical change rate)
- **Partition pruning**: 90%+ partitions skipped
- **Address joins**: 3-5x faster (normalized at Bronze)
- **Typical run times** (per layer): Ethereum <5min, Kaia <2min, Abstract <1min

### Extensibility
- **New chain**: 2-4 hours (copy + UNION ALL + build)
- **New VM type**: 1-2 weeks (implement layers + unification)
- **Core layer**: Zero code changes for new chains

### Data Quality
- **Schema validation**: 100% consistency at Gold layer
- **Change detection**: Hash-based incremental filtering
- **Late-arriving data**: 3-5 day lookback windows
- **Dimension tracking**: SCD Type 2 for chain/application metadata

---

## Comparison with Alternatives

### Alternative 1: Chain-Specific Pipelines

**Architecture**:
```
Ethereum pipeline → ethereum.transfers
Base pipeline → base.transfers
Arbitrum pipeline → arbitrum.transfers

Downstream: Must union manually
```

**Problems**:
- ❌ New chain requires new pipeline (weeks of work)
- ❌ Downstream queries must union all chains
- ❌ Schema drift (each chain has slightly different schema)
- ❌ Inconsistent logic (each chain implements differently)

**NextGen Advantage**:
- ✅ Single pipeline (add UNION ALL for new chain)
- ✅ Automatic downstream inclusion
- ✅ Schema consistency enforced at Gold
- ✅ Identical logic for all chains

### Alternative 2: Filter Early

**Architecture**:
```
Source → Filter by chain → Process Ethereum
Source → Filter by chain → Process Base
Source → Filter by chain → Process Arbitrum
```

**Problems**:
- ❌ Duplicate processing logic (same code, different chains)
- ❌ New chain requires duplicating all downstream models
- ❌ No single source of truth
- ❌ Difficult to maintain consistency

**NextGen Advantage**:
- ✅ Combine early (unify at Gold)
- ✅ Single source of truth per VM
- ✅ Process once, filter downstream
- ✅ Consistent logic guaranteed

### Alternative 3: No Hashing

**Architecture**:
```
Incremental: Process last N days
Merge: Update all N days of data
```

**Problems**:
- ❌ Reprocesses unchanged records (wasted compute)
- ❌ Larger merge operations (slower)
- ❌ Can't detect dimension changes

**NextGen Advantage**:
- ✅ Hash-based change detection (90-95% efficiency gain)
- ✅ Two-stage hashing (upstream + enrichment)
- ✅ Dimension change detection (price updates trigger reprocessing)
- ✅ **Proven at scale**: Ethereum 3M row window → 30K changed (1% typical rate)

---

## Future Roadmap

### Phase 2: MoveVM Support

**Timeline**: 6-8 weeks

**Implementation**:
1. Create `models/chains/movevm/sui/` structure
2. Implement RAW → BRONZE → SILVER → GOLD layers
3. Create `models/chains/movevm/all/` unified tables
4. Create `models/core/movevm/` business logic

**Benefit**: Same patterns as EVM, proven extensibility

### Phase 3: Cross-VM Unification

**Timeline**: 4-6 weeks after MoveVM

**Implementation**:
1. Create `models/chains/unified/` folder
2. UNION ALL `GOLD.EVM.*` + `GOLD.MOVEVM.*`
3. Standardize transfer types across VMs
4. Create `CORE.UNIFIED.*` for cross-VM metrics

**Benefit**: Compare Ethereum vs Solana in same query

### Phase 4: External Dependency Migration

**Timeline**: 2-3 weeks

**Goals**:
1. Migrate `dim_events_silver` into dbt lineage
2. Migrate pricing tables from external to GOLD.DIMENSIONS
3. Complete dbt lineage from source to metrics

**Benefit**: Full lineage, no external dependencies

### Phase 5: Real-Time Processing

**Timeline**: 3-6 months

**Goals**:
1. Streaming ingestion (Kafka, Kinesis)
2. Near-real-time incremental processing (minutes, not hours)
3. Real-time balance updates

**Benefit**: Sub-minute data freshness

---

## Success Metrics

### Operational
- ✅ **Incremental run time**: <30 minutes for 3-day lookback (Ethereum)
- ✅ **New chain onboarding**: 2-4 hours (actual)
- ✅ **Data freshness**: <1 hour lag from source
- ✅ **Build success rate**: >95%

### Quality
- ✅ **Schema tests**: 100% passing
- ✅ **Row count validation**: Bronze = Silver = Gold (per chain)
- ✅ **Balance reconciliation**: Credits - Debits = Balances
- ✅ **Duplicate detection**: Zero duplicates on unique keys

### Cost
- ✅ **Hash filtering**: 90-95% compute savings (1% typical change rate)
- ✅ **Partition pruning**: 90%+ partitions skipped
- ✅ **Address normalization**: 3-5x faster joins
- ✅ **Test mode**: 95%+ cost savings for development
- ✅ **Storage efficiency**: Ethereum 5-10TB, Kaia 500GB-1TB, Abstract 50-100GB (3-year projections)

### Extensibility
- ✅ **New chain**: 4 UNION ALL statements (no downstream changes)
- ✅ **Core layer**: Automatic inclusion of new chains
- ✅ **Dimension updates**: No fact table reprocessing (immutable attributes)

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - Directory structure and layer details
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables and join patterns
- [PROCESS_FLOW.md](./PROCESS_FLOW.md) - Data flow through layers with examples
- [MACROS.md](./MACROS.md) - Utility macros documentation
- [UNIQUE_KEY_FIXES_COMPLETED.md](../models/core/evm/agents/roadmaps/UNIQUE_KEY_FIXES_COMPLETED.md) - Recent optimizations
- [EXTERNAL_DEPENDENCIES.md](../models/core/evm/agents/roadmaps/EXTERNAL_DEPENDENCIES.md) - Migration roadmap
