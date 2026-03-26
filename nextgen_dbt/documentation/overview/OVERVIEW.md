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
from GOLD.EVM.fact_evm_transactions  -- Includes all 26 enabled EVM chains
where block_date >= '2024-01-01'
limit 100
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
fact_arbitrum_transfers
fact_optimism_transfers

-- Downstream: Must query each chain separately
select * from fact_ethereum_transfers where ...
union all
select * from fact_arbitrum_transfers where ...
union all
select * from fact_optimism_transfers where ...
-- Every new chain requires downstream code changes!
```

---

### 2. Chain-Aware Incremental Loading

**Philosophy**: New chains get full historical load, existing chains get efficient incremental updates.

**Implementation** (via `build_evm_union_all_sql` macro):
```sql
-- At compile time, the macro queries the target table for existing chains:
{% set existing_chains_query %}
    select distinct chain from {{ this }} where chain is not null
{% endset %}

-- New chain (not in target): Full load (all history)
-- where 1=1 (no date filter)

-- Existing chain: Date-based incremental with lookback window
-- where block_date >= dateadd(day, -3, sysdate())
```

**Benefits**:
- ✅ **Zero backfill code**: New chains automatically get full history
- ✅ **No unnecessary reprocessing**: Existing chains only process recent data
- ✅ **Automatic propagation**: Core layer inherits chain-aware logic from Unified layer
- ✅ **Cost optimization**: Only reprocess what's necessary

**Example**: When a new chain is added, existing chains continue 3-day incremental while the new chain gets full historical load. Next run, all chains use 3-day incremental.

---

### 3. Hash-Based Change Detection

**Philosophy**: Skip unchanged records to reduce merge overhead by estimate 90-95%.

**Implementation**: Compute MD5 hash of mutable columns at Bronze layer, then filter out unchanged records in incremental runs using `(unique_key, hash) NOT IN` pattern.

**Performance** (Production Data):
- **Ethereum**: 3M row window → 30K changed (1% change rate) → estimate 90-95% time savings
- **Typical change rate**: 1% across all chains (Flipside, Dune, Goldsky)
- **Two-stage hashing**: Core layer detects both upstream changes AND dimension updates (pricing, metadata)

**Benefits**: 90-95% fewer rows processed, faster merges, automatic dimension change detection, reorg handling

*See DESIGN_DECISIONS.md for detailed hash composition and two-stage filtering implementation.*

---

### 4. VM-Agnostic Design (Future-Proof)

**Philosophy**: Standardize at Silver layer to enable cross-VM unification.

**Current State (Phase 1)**:
- 28 EVM chains across 4 providers (Goldsky, Flipside, Dune, SonarX), 26 enabled
- Unified layer: `GOLD.EVM.*` (EVM-specific) — `+enabled: true`
- Core layer: dbt_project.yml default `+enabled: false`, but key models (`fact_evm_decoded_events`, `fact_evm_token_transfers`, `eoa_addresses`, and views) override to `enabled=true` → write to `GOLD.EVM`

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

**Proven at Scale**: 28 EVM chains across 4 providers (26 enabled, 2 disabled):
- **Goldsky** (14 chains): abstract, berachain, celo, codex, hyperevm, ink, linea, plasma, plume, soneium, story (disabled), tempo, unichain, worldchain
- **Flipside** (8 chains): ethereum, arbitrum, avalanche, base, bsc, gnosis (disabled), optimism, polygon
- **Dune** (5 chains): kaia, monad, sei, sonic, zksync
- **SonarX** (1 chain): tron

**Process**: Add to chains seed → Deploy dimension → Copy chain folder → Add entry to `evm_chains_config()` macro → Run build. Total time: 2-4 hours (mostly build time). **Core layer: Zero code changes needed** - automatically includes new chain via chain-aware incremental logic.

**Benefits**: Minimal code changes (1 config entry), automatic backfill, schema consistency enforced at Gold layer, no downstream changes required.

*See ARCHITECTURE.md for detailed step-by-step chain addition instructions.*

---

### 6. Performance Optimizations

**Key optimizations implemented across all layers**:

- **Micro-Partition Pruning**: Cluster by `[artemis_chain_id, block_date]` enables 10-100x faster queries via partition elimination (Snowflake skips large percentage of of partitions)
- **Address Normalization**: Lowercase once at Bronze layer (faster joins, enables index usage)
- **Date-Based Clustering**: Time-series clustering for chronological access patterns (blockchain data is append-only)
- **Two-Stage Filtering**: Filter before expensive operations (pricing joins, UDF calls) → 100x reduction in expensive operations
- **L1/L2 Schema**: Unified schema with L1 fee fields (NULL for L1 chains, populated for L2s) enables accurate L2 cost tracking with no query performance impact

**Production Results**: TBD.

---

### 7. Data Quality and Lineage

#### A. Immutable Chain Identifiers

**Problem**: String identifiers change, break joins, cause reprocessing.

**Solution**: `artemis_chain_id` (immutable, permanent)

**Example**:
```sql
-- For filtering: use human-readable chain name
where chain = 'ethereum'

-- For joins and unique keys: use immutable MD5 hash identifier
where artemis_chain_id = 'f38cb808e213b4972ff42b8af9a04bf6'  -- MD5 hash of chain+vm_type, never changes
```

**Benefits**:
- ✅ **Stable joins**: FK relationships never break (even if `chain` name changes)
- ✅ **SCD Type 2**: Track name changes without breaking references
- ✅ **Cross-system**: Same ID across all systems
- ✅ **Convention**: Use `chain` for human-readable filtering, `artemis_chain_id` for unique keys and joins

#### B. Slowly Changing Dimensions (SCD Type 2)

**Implementation**: `chains`, `protocols`, `protocol_contracts`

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

**Implementation**: Test mode is integrated into `get_lookback_days()`. The separate `test_mode_filter` macro has been removed from the codebase. All filter macros (`build_date_cte_filter`, `build_date_pred_filter`, etc.) respect test mode automatically.

**Usage**:
```bash
# Test mode: 1-day lookback for quick dev runs
dbt build --select chains.evm.ethereum.* --vars '{"test_mode": true}'

# Custom lookback (explicit always wins)
dbt build --select chains.evm.ethereum.* --vars '{"lookback_days": 7}'
```

**Benefits**:
- ✅ **Fast development cycles**: Minutes instead of hours
- ✅ **Cost savings**: Process subset of data
- ✅ **Full pipeline testing**: End-to-end validation with small dataset

---

## Key Metrics and Capabilities

### Scale
- **Chains**: 28 EVM chains across 4 providers (26 enabled, 2 disabled)
  - **Goldsky** (14): abstract, berachain, celo, codex, hyperevm, ink, linea, plasma, plume, soneium, story (disabled), tempo, unichain, worldchain
  - **Flipside** (8): ethereum, arbitrum, avalanche, base, bsc, gnosis (disabled), optimism, polygon
  - **Dune** (5): kaia, monad, sei, sonic, zksync
  - **SonarX** (1): tron
- **Providers**: Flipside, Dune, Goldsky, SonarX (normalized to identical schemas at Gold layer)
- **Daily volume**: 1M+ transactions per day (Ethereum alone)
- **Historical depth**: 2015-present (Ethereum genesis)
- **Table count**: 100+ models (RAW → CORE)
- **Storage** (3-year projection): 5-10TB (Ethereum), 500GB-1TB (Kaia), 50-100GB (Abstract)

### Extensibility
- **New chain**: 2-4 hours (copy reference code + add to `evm_chains_config()` + build)
- **New VM type**: 1-2 weeks (implement layers + unification)
- **Core layer**: Zero code changes for new chains

### Data Quality
- **Schema validation**: 100% consistency at Gold layer
- **Change detection**: Hash-based incremental filtering
- **Late-arriving data**: 3-5 day lookback windows
- **Dimension tracking**: SCD Type 2 for chain/application metadata

---

## Future Roadmap

**Planned enhancements leveraging current architecture**:

- **Phase 1 - External Dependency Migration** *(complete)*: Migrated `dim_events_silver` to `gold_events_metadata` within dbt lineage (PR #3397). Pricing tables (`daily_token_prices_by_chain`, `daily_token_prices_by_id`) also within dbt lineage.
- **Phase 2 - Horizontal Expansion** *(largely complete)*: Expanded from 3 to 28 EVM chains across 4 providers (Goldsky, Flipside, Dune, SonarX) using proven 2-4 hour chain addition process.
- **Phase 3 - Vertical Expansion** (parallel with Phase 2): Continue downstream flow for stablecoins, application-centric metrics, and aggregate metric calculations in Core layer.
- **Phase 4 - MoveVM Support**: Implement RAW → GOLD layers for Sui/Aptos using same patterns as EVM. Proven extensibility applied to new VM type.
- **Phase 5 - Cross-VM Unification** (if needed and feasible): UNION ALL `GOLD.EVM.*` + `GOLD.MOVEVM.*` → `GOLD.UNIFIED.*` for cross-VM queries.

**Note**: Gold layer column definitions are centralized via `gold_columns()` and `gold_schema()` macros, ensuring schema consistency across all 28 chains.

---

## Success Metrics

### Operational
- ✅ **Incremental run time**: X total minutes
- ✅ **New chain onboarding**: Y hours code to data availability
- ✅ **Data freshness**: Z hours ingest to reporting
- ✅ **Build success rate**: ?%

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
- ✅ **New chain**: 1 entry in `evm_chains_config()` macro (no downstream changes)
- ✅ **Core layer**: Automatic inclusion of new chains
- ✅ **Dimension updates**: No fact table reprocessing (immutable attributes)

---

## Related Documentation

### Core Documentation
- [ARCHITECTURE.md](./ARCHITECTURE.md) - Directory structure, layer details, folder organization, and macro reference
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables (chains, protocols, protocol_contracts) and SCD Type 2 implementation
- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Architectural design decisions and rationale
- [MEDALLION_ARCHITECTURE.md](./MEDALLION_ARCHITECTURE.md) - Medallion pattern overview

### Reference Documentation
- [SCHEMA_REFERENCE.md](./SCHEMA_REFERENCE.md) - Complete schema definitions across all layers
- [SPECIAL_CASES.md](./SPECIAL_CASES.md) - Edge cases and special handling patterns

### Agent Guides
- [CHAIN_MIGRATION_GUIDE.md](../agents/CHAIN_MIGRATION_GUIDE.md) - Guide for adding new EVM chains
- [DIM_CHAINS_SETUP.md](../agents/DIM_CHAINS_SETUP.md) - Chain dimension setup guide