# Dimensions Documentation

## Overview

The `models/dimensions/` folder contains shared reference data (dimension tables) used across all chains and protocols in the NextGen DBT pipeline. These dimensions follow the medallion architecture (RAW → BRONZE → SILVER → GOLD) and implement Slowly Changing Dimensions (SCD Type 2) patterns where applicable.

Dimensions provide:
- **Chain metadata**: Blockchain network configurations and native token details
- **Token metadata**: Contract addresses, symbols, decimals per chain
- **Pricing data**: Historical token prices from CoinGecko
- **Application metadata**: Protocol and application reference data

---

## Directory Structure

```
models/dimensions/
├── chains/                           # Chain metadata (SCD Type 2)
│   ├── raw/raw_chains_metadata.sql      # Source: chains_seed (dbt seed or external)
│   ├── bronze/bronze_chains_metadata.sql
│   ├── silver/silver_chains_metadata.sql
│   └── gold/dim_chains.sql          # FINAL: GOLD.CHAINS_METADATA.chains
│
├── coingecko_token_contracts/       # Token contract addresses by chain
│   ├── raw/
│   │   ├── raw_chain_contract_addresses_coingecko.sql  # CoinGecko API data
│   │   └── raw_chain_contract_addresses_seed.sql      # Manual seed data
│   ├── bronze/
│   │   ├── bronze_chain_contract_addresses_coingecko.sql
│   │   └── bronze_chain_contract_addresses_seed.sql
│   ├── silver/silver_chain_contract_addresses_map.sql
│   └── gold/coingecko_contract_metadata.sql  # FINAL: GOLD.COINGECKO_TOKEN_CONTRACTS.contract_metadata
│
├── coingecko_token_prices/          # Token pricing data
│   ├── raw/                          # CoinGecko API snapshots
│   │   ├── raw_coingecko_metrics_snapshots.sql
│   │   ├── raw_coingecko_token_prices.sql
│   │   ├── raw_coingecko_token_market_caps.sql
│   │   ├── raw_coingecko_token_volumes.sql
│   │   └── raw_coingecko_token_circulating_supply.sql
│   ├── bronze/                       # Normalization + deduplication
│   │   ├── bronze_coingecko_historical_metrics.sql
│   │   ├── bronze_coingecko_latest_metrics_deduplicated_v2.sql
│   │   ├── bronze_coingecko_prices_today.sql
│   │   └── bronze_coingecko_prices_yesterday.sql
│   ├── silver/                       # Unified pricing view
│   │   ├── silver_coingecko_token_unified.sql       # By coingecko_id
│   │   └── silver_coingecko_token_unified_by_chain.sql  # By chain + contract
│   ├── gold/                         # Production pricing tables
│   │   ├── daily_token_prices_by_id.sql    # FINAL: GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_id
│   │   └── daily_token_prices_by_chain.sql # FINAL: GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_chain
│   └── agents/                       # Diagnostic and analysis queries
│       ├── diagnostics/
│       └── performance/
│
└── applications/                     # Application/protocol metadata (SCD Type 2)
    ├── raw/
    │   ├── raw_applications_seed.sql
    │   └── raw_applications_manual.sql
    ├── bronze/
    │   ├── bronze_applications_seed.sql
    │   └── bronze_applications_manual.sql
    ├── silver/
    │   ├── silver_applications_seed.sql
    │   └── silver_applications_manual.sql
    └── gold/dim_applications.sql     # FINAL: dim_applications
```

---

## Key Dimension Tables

### 1. dim_chains

**Location**: `GOLD.CHAINS_METADATA.chains`
**Type**: SCD Type 2 (tracks historical changes)
**Purpose**: Authoritative source for chain metadata

**Key Columns**:
- `artemis_chain_id` (VARCHAR) - Immutable chain identifier for PK/FK relationships
- `chain` (VARCHAR) - Human-readable chain name (e.g., 'ethereum', 'base')
- `vm_type` (VARCHAR) - Virtual machine type ('evm', 'movevm', 'svm', etc.)
- `chain_id_format` (VARCHAR) - Format standard (e.g., 'eip155')
- `chain_id_number` (INTEGER) - Numeric chain ID (e.g., 1 for Ethereum)
- `legacy_chain_agnostic_id` (VARCHAR) - Legacy identifier (e.g., 'eip155:1')
- `native_token_contract_address` (VARCHAR) - Synthetic address for native token (e.g., 'eip155:1:native')
- `native_token_symbol` (VARCHAR) - Native token symbol (e.g., 'ETH')
- `native_token_decimals` (INTEGER) - Native token decimals (e.g., 18 for ETH)
- `coingecko_id` (VARCHAR) - CoinGecko identifier for pricing (e.g., 'ethereum')
- `is_active` (BOOLEAN) - Whether chain is currently active
- `is_current` (BOOLEAN) - SCD Type 2 current row indicator
- `effective_start_ts` (TIMESTAMP) - When this version became effective
- `effective_end_ts` (TIMESTAMP) - When this version was superseded (NULL if current)

**SCD Type 2 Pattern**:
```sql
-- Current chains only
select * from dim_chains where is_current = true

-- Historical view (all versions)
select * from dim_chains order by artemis_chain_id, effective_start_ts

-- Point-in-time query
select *
from dim_chains
where effective_start_ts <= '2024-01-01'
  and (effective_end_ts > '2024-01-01' or effective_end_ts is null)
```

**Usage in Pipeline**:
- **Bronze layer**: Injects `artemis_chain_id` and `vm_type` into fact tables
- **Native transfers**: Uses `native_token_contract_address`, `native_token_symbol`, `native_token_decimals`
- **Pricing**: Joins via `coingecko_id` for native token prices
- **Filtering**: Uses `is_active` to exclude inactive chains

**Production Examples** (3 chains, 3 providers):

| Chain | Provider | artemis_chain_id | native_token_symbol | coingecko_id | L1/L2 |
|-------|----------|------------------|---------------------|--------------|-------|
| **Ethereum** | Flipside | `eip155:1` | ETH | ethereum | L1 |
| **Kaia** | Dune | `eip155:8217` | KAIA | kaia | L1 |
| **Abstract** | Goldsky | `eip155:2741` | ETH | ethereum | L2 |

**Note**: Abstract (L2) shares the same `coingecko_id` as Ethereum because both use ETH as native token. The `artemis_chain_id` uniquely identifies each chain.

**IMPORTANT**: The following columns are IMMUTABLE for a given chain:
- `native_token_contract_address`
- `native_token_symbol`
- `native_token_decimals`

These values are stored directly in fact tables for query convenience (avoids joins) without risk of reprocessing from dimension changes.

---

### 2. coingecko_contract_metadata

**Location**: `GOLD.COINGECKO_TOKEN_CONTRACTS.contract_metadata`
**Type**: View (always reflects current state)
**Purpose**: Maps CoinGecko token IDs to contract addresses per chain

**Key Columns**:
- `coingecko_token_id` (VARCHAR) - CoinGecko identifier (e.g., 'usd-coin')
- `chain` (VARCHAR) - Chain name (e.g., 'ethereum')
- `contract_address` (VARCHAR) - Token contract address (lowercased)
- `symbol` (VARCHAR) - Token symbol (e.g., 'USDC')
- `decimals` (INTEGER) - Token decimals (e.g., 6 for USDC)
- `json` (VARIANT) - Raw JSON from CoinGecko API
- `source_system` (VARCHAR) - Data source ('coingecko_api', 'manual_seed')
- `ingested_at` (TIMESTAMP) - When data was ingested

**Usage in Pipeline**:
- **Token pricing**: Joins contract addresses to prices via `coingecko_token_id`
- **Token transfers**: Enriches transfers with token metadata (symbol, decimals)
- **Cross-chain**: Same token can exist on multiple chains

**Example Join**:
```sql
-- Join token transfers to pricing
select
    tt.*,
    cm.symbol,
    cm.decimals,
    p.price
from fact_evm_token_transfers tt
left join coingecko_contract_metadata cm
    on tt.contract_address = cm.contract_address
    and tt.chain = cm.chain
left join daily_token_prices_by_chain p
    on cm.coingecko_token_id = p.coingecko_id
    and tt.block_date = p.date
    and tt.chain = p.chain
```

---

### 3. daily_token_prices_by_id

**Location**: `GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_id`
**Type**: Incremental table
**Purpose**: Daily token prices keyed by `(coingecko_id, date)` - no chain context

**Key Columns**:
- `coingecko_id` (VARCHAR) - CoinGecko identifier (e.g., 'ethereum')
- `date` (DATE) - Price date (UTC)
- `price` (FLOAT) - USD price
- `extraction_date` (DATE) - When data was extracted from CoinGecko
- `coingecko_timestamp_ms` (BIGINT) - CoinGecko timestamp (milliseconds)
- `source_system` (VARCHAR) - Data source ('coingecko_api')
- `source_table` (VARCHAR) - Upstream table name

**Unique Key**: `["date", "coingecko_id"]`
**Clustering**: `["date", "coingecko_id"]`

**When to Use**:
- You already have `coingecko_id` (e.g., from `dim_chains.coingecko_id`)
- Token-level analysis that doesn't care about specific chains
- Native token pricing (ETH, AVAX, BNB, etc.)

**When NOT to Use**:
- If you need to join on `(chain, contract_address)` → Use `daily_token_prices_by_chain` instead

**Example Usage**:
```sql
-- Price native transfers using coingecko_id from dim_chains
select
    nt.*,
    p.price as native_token_price_usd,
    nt.amount_native * p.price as amount_usd
from fact_evm_native_transfers nt
inner join dim_chains c
    on nt.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join daily_token_prices_by_id p
    on c.coingecko_id = p.coingecko_id
    and nt.block_date = p.date
```

**Legacy Mapping**:
- Replaces: `get_coingecko_price_with_latest()` macro
- Replaces: `get_coingecko_price_with_current_day()` macro
- Replaces: `get_multiple_coingecko_price_with_latest_by_ids()` macro

---

### 4. daily_token_prices_by_chain

**Location**: `GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_chain`
**Type**: Incremental table
**Purpose**: Daily token prices keyed by `(date, chain, contract_address)`

**Key Columns**:
- `date` (DATE) - Price date (UTC)
- `chain` (VARCHAR) - Chain name (e.g., 'ethereum')
- `coingecko_id` (VARCHAR) - CoinGecko identifier
- `contract_address` (VARCHAR) - Token contract address (lowercased)
- `decimals` (INTEGER) - Token decimals
- `symbol` (VARCHAR) - Token symbol
- `price` (FLOAT) - USD price
- `extraction_date` (DATE) - When data was extracted
- `coingecko_timestamp_ms` (BIGINT) - CoinGecko timestamp

**Unique Key**: `["date", "chain", "contract_address"]`
**Clustering**: `["chain", "date", "contract_address"]`

**When to Use**:
- You have `(chain, contract_address)` and need pricing
- Token transfer pricing (most common use case)
- Chain-specific token analysis

**Example Usage**:
```sql
-- Price token transfers directly
select
    tt.*,
    p.price as token_price_usd,
    (tt.amount_raw / pow(10, p.decimals)) * p.price as amount_usd
from fact_evm_token_transfers tt
left join daily_token_prices_by_chain p
    on tt.chain = p.chain
    and tt.contract_address = p.contract_address
    and tt.block_date = p.date
```

**Legacy Mapping**:
- Replaces: `get_multiple_coingecko_price_with_latest()` macro
- Replaces: `get_coingecko_prices_on_chains()` macro

**Incremental Strategy**:
- 3-day lookback: `date >= dateadd(day, -3, max(date))`
- Deduplicates with `max()` aggregations grouped by `(date, chain, contract_address)`
- Handles dimension table updates gracefully

---

### 5. dim_applications

**Location**: `dim_applications` (schema TBD)
**Type**: SCD Type 2 (tracks historical changes)
**Purpose**: Application and protocol metadata

**Key Columns**:
- `application_id` (VARCHAR) - Immutable application identifier
- `app_name` (VARCHAR) - Application name
- `category_code` (VARCHAR) - Application category
- `sub_category_code` (VARCHAR) - Sub-category
- `coingecko_id` (VARCHAR) - CoinGecko identifier for token pricing
- `defillama_protocol_id` (VARCHAR) - DeFiLlama identifier
- `token_symbol` (VARCHAR) - Application token symbol
- `website_url` (VARCHAR) - Application website
- `is_visible` (BOOLEAN) - Whether application is visible in UI
- `is_current` (BOOLEAN) - SCD Type 2 current row indicator
- `effective_start_ts` (TIMESTAMP) - When this version became effective
- `effective_end_ts` (TIMESTAMP) - When this version was superseded

**Usage**:
- Protocol-level analysis and reporting
- Token identification and filtering
- Integration with external data sources (CoinGecko, DeFiLlama)

---

## Data Sourcing Patterns

### Pattern 1: Seed-Based Dimensions (chains, applications)

**Flow**: Seed → RAW → BRONZE → SILVER → GOLD

1. **Seed**: Data defined in CSV files or external tables
   - `chains_seed` (external reference)
   - `applications_seed` (external reference)

2. **RAW**: Pass-through view
   ```sql
   select * from {{ ref("chains_seed") }}
   ```

3. **BRONZE**: Normalization + validation
   - Lowercase addresses
   - Type casting
   - Add `ingested_at`, `source_system`

4. **SILVER**: SCD Type 2 transformation
   - Compute `effective_start_ts`, `effective_end_ts`
   - Generate `change_id` (unique per version)
   - Generate `attribute_hash` (for change detection)
   - Set `is_current` flag

5. **GOLD**: Unified view with source prioritization
   - Combine multiple sources (seed + manual + API)
   - Deduplicate using `source_rank` (seed=1, manual=2, API=3)

### Pattern 2: API-Based Dimensions (coingecko pricing)

**Flow**: API Snapshot → RAW → BRONZE → SILVER → GOLD

1. **RAW**: Incremental snapshots from CoinGecko API
   - `raw_coingecko_metrics_snapshots` (latest prices)
   - `raw_coingecko_token_prices` (historical prices)
   - Raw JSON unpacking (slow for full refresh)

2. **BRONZE**: Deduplication + normalization
   - Handle overlapping snapshots (historical + latest)
   - Date adjustments (timezone handling)
   - Row hashing for change detection

3. **SILVER**: Unified pricing view
   - `silver_coingecko_token_unified`: By `coingecko_id`
   - `silver_coingecko_token_unified_by_chain`: Expanded to chains via contract metadata

4. **GOLD**: Production-ready tables
   - `daily_token_prices_by_id`: Simple pass-through (by coingecko_id)
   - `daily_token_prices_by_chain`: Deduplicated (by chain + contract_address)

---

## Join Patterns

### Pattern 1: Enrich Bronze with Chain Metadata

**Pattern applies to ALL providers** (Flipside, Dune, Goldsky):

```sql
-- Bronze layer: Inject artemis_chain_id and vm_type
-- Example: Ethereum (Flipside)
select
    t.*,
    c.artemis_chain_id,  -- 'eip155:1'
    c.vm_type            -- 'evm'
from bronze_ethereum_transactions t
cross join (
    select artemis_chain_id, vm_type
    from dim_chains
    where chain = 'ethereum'
      and vm_type = 'evm'
      and is_current = true
) c

-- Same pattern for Kaia (Dune)
select
    t.*,
    c.artemis_chain_id,  -- 'eip155:8217'
    c.vm_type            -- 'evm'
from bronze_kaia_transactions t
cross join (
    select artemis_chain_id, vm_type
    from dim_chains
    where chain = 'kaia'
      and vm_type = 'evm'
      and is_current = true
) c

-- Same pattern for Abstract (Goldsky)
select
    t.*,
    c.artemis_chain_id,  -- 'eip155:2741'
    c.vm_type            -- 'evm'
from bronze_abstract_transactions t
cross join (
    select artemis_chain_id, vm_type
    from dim_chains
    where chain = 'abstract'
      and vm_type = 'evm'
      and is_current = true
) c
```

**Key Point**: The join pattern is identical across all 3 providers. Only the `chain` filter value changes.

### Pattern 2: Price Native Transfers

```sql
-- Use coingecko_id from dim_chains for native token pricing
select
    nt.transaction_hash,
    nt.amount_native,
    p.price as eth_price_usd,
    nt.amount_native * p.price as amount_usd
from fact_evm_native_transfers nt
inner join dim_chains c
    on nt.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join daily_token_prices_by_id p
    on c.coingecko_id = p.coingecko_id
    and nt.block_date = p.date
```

### Pattern 3: Price Token Transfers

```sql
-- Use chain + contract_address for token pricing
select
    tt.transaction_hash,
    tt.contract_address,
    tt.amount_raw,
    p.decimals,
    p.symbol,
    p.price as token_price_usd,
    (tt.amount_raw / pow(10, p.decimals)) * p.price as amount_usd
from fact_evm_token_transfers tt
left join daily_token_prices_by_chain p
    on tt.chain = p.chain
    and tt.contract_address = p.contract_address
    and tt.block_date = p.date
```

### Pattern 4: Lookup Token Metadata

```sql
-- Get token symbol and decimals via contract address
select
    tt.transaction_hash,
    tt.contract_address,
    cm.symbol,
    cm.decimals,
    tt.amount_raw / pow(10, cm.decimals) as amount_native
from fact_evm_token_transfers tt
left join coingecko_contract_metadata cm
    on tt.contract_address = cm.contract_address
    and tt.chain = cm.chain
```

---

## Performance Considerations

### 1. Dimension Table Materialization

**Views (Always Current)**:
- `coingecko_contract_metadata`: Lightweight, always reflects current state
- Pattern: When freshness > storage cost

**Incremental Tables (Historical + Current)**:
- `dim_chains`: SCD Type 2 tracking
- `daily_token_prices_by_id`: Large historical dataset
- `daily_token_prices_by_chain`: Large historical dataset
- Pattern: When storage + query performance > freshness

### 2. Clustering Strategies

**dim_chains**:
- No explicit clustering (small table, <1000 rows)
- SCD queries use `is_current` filter (indexed)

**daily_token_prices_by_id**:
- Cluster: `["date", "coingecko_id"]`
- Rationale: Queries filter by date first, then token

**daily_token_prices_by_chain**:
- Cluster: `["chain", "date", "contract_address"]`
- Rationale: Queries filter by chain first (partition pruning)

### 3. Join Optimization

**Broadcast Joins** (small dimensions):
- `dim_chains` (broadcast to all nodes)
- `coingecko_contract_metadata` (view, relatively small)

**Partition-Aligned Joins** (large dimensions):
- `daily_token_prices_by_chain`: Cluster by chain matches fact table filtering
- Snowflake prunes partitions before join

**Point Lookups**:
- Use `is_current = true` for SCD Type 2 current state
- Avoids scanning historical versions

---

## Immutable vs Mutable Attributes

### Immutable (Safe to Store in Fact Tables)

These attributes will NEVER change for a given entity:

**Chain Attributes**:
- `native_token_contract_address` (synthetic, won't change)
- `native_token_symbol` (e.g., 'ETH' for Ethereum)
- `native_token_decimals` (e.g., 18 for Ethereum)

**Token Attributes**:
- `decimals` (per contract address - immutable on blockchain)
- `contract_address` (immutable identifier)

**Rationale**: Storing these in fact tables avoids joins without risking stale data.

### Mutable (Must Join from Dimension)

These attributes can change over time:

**Chain Attributes**:
- `is_active` (chains can be deactivated)
- `is_expensive` (cost classification can change)
- `coingecko_id` (mapping can be corrected)

**Token Attributes**:
- `symbol` (can be updated by token contract)
- `price` (changes daily)

**Rationale**: These must be joined from dimension tables to reflect current values.

---

## SCD Type 2 Implementation

### Why SCD Type 2?

**Benefits**:
- Track historical changes to chain/application metadata
- Point-in-time queries (what was the config on date X?)
- Audit trail (who changed what, when?)

**Trade-offs**:
- Additional storage (multiple versions per entity)
- Query complexity (must filter `is_current = true`)

### Implementation Pattern

**Key Columns**:
```sql
change_id             -- Unique per version (PK)
[entity]_sk           -- Surrogate key (auto-increment)
[entity]_id           -- Business key (immutable)
attribute_hash        -- MD5 hash of mutable attributes
effective_start_ts    -- When this version became effective
effective_end_ts      -- When this version was superseded (NULL if current)
is_current            -- Boolean flag for current version
```

**Incremental Logic**:
```sql
{% if is_incremental() %}
    where change_id not in (select change_id from {{ this }})
{% endif %}
```

**Current State Query**:
```sql
select * from dim_chains where is_current = true
```

**Point-in-Time Query**:
```sql
select *
from dim_chains
where effective_start_ts <= '2024-01-01'
  and (effective_end_ts > '2024-01-01' or effective_end_ts is null)
```

---

## External Dependencies

### Current State (Phase 1)

The following dimension tables are **external references** (not in dbt lineage):

1. **GOLD.DIMENSIONS.dim_events_silver**
   - Used by: `fact_evm_decoded_events`
   - Purpose: Event signature decoding
   - Migration: Phase 2+

2. **GOLD.DIMENSIONS.dim_daily_token_prices_by_id**
   - Used by: `fact_evm_native_transfers`
   - Purpose: Native token pricing
   - Status: Currently external, **will be migrated to GOLD.COINGECKO_TOKEN_PRICES**

3. **chains_seed** (source table)
   - Used by: `dim_chains` pipeline
   - Purpose: Chain metadata seed data
   - Status: External reference (not managed by dbt)

### Migration Plan

See: `/Users/chris/Projects/dbt/nextgen_dbt/models/core/evm/agents/roadmaps/EXTERNAL_DEPENDENCIES.md`

---

## Testing and Validation

### Schema Tests

```yaml
# models/dimensions/chains/gold/schema.yml
models:
  - name: dim_chains
    columns:
      - name: artemis_chain_id
        tests:
          - unique
          - not_null
      - name: is_current
        tests:
          - accepted_values:
              values: [true, false]
```

### Data Quality Checks

```sql
-- Verify SCD Type 2 integrity: No overlapping versions
select
    artemis_chain_id,
    count(*) as version_count,
    sum(case when is_current then 1 else 0 end) as current_count
from dim_chains
group by artemis_chain_id
having current_count != 1  -- Should always be exactly 1
```

```sql
-- Verify pricing completeness: No missing dates for active tokens
select
    coingecko_id,
    min(date) as first_date,
    max(date) as last_date,
    datediff(day, min(date), max(date)) as days_span,
    count(distinct date) as days_with_data,
    days_span - days_with_data + 1 as missing_days
from daily_token_prices_by_id
group by coingecko_id
having missing_days > 0
```

---

## Multi-Provider Validation

### Design Goal: Provider-Agnostic Dimensions

**Principle**: Dimension tables (especially `dim_chains`) must work identically across all blockchain data providers without provider-specific logic.

### Production Validation (3 Providers)

**Test**: Do all 3 chains produce identical dimension joins despite different providers?

| Aspect | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) | Status |
|--------|---------------------|-------------|---------------------|---------|
| **Bronze Enrichment** | ✅ Identical | ✅ Identical | ✅ Identical | PASS |
| **Chain Metadata Join** | `artemis_chain_id='eip155:1'` | `artemis_chain_id='eip155:8217'` | `artemis_chain_id='eip155:2741'` | PASS |
| **Native Token Pricing** | `coingecko_id='ethereum'` | `coingecko_id='kaia'` | `coingecko_id='ethereum'` | PASS |
| **VM Type** | `vm_type='evm'` | `vm_type='evm'` | `vm_type='evm'` | PASS |
| **Join Pattern** | Identical SQL | Identical SQL | Identical SQL | PASS |

**Result**: ✅ **All patterns work identically across 3 providers** - no provider-specific dimension logic required.

### L1/L2 Considerations

**Question**: Do L2 chains (Abstract) require different dimension handling than L1 chains (Ethereum, Kaia)?

**Answer**: No. L2-specific fields (`l1_fee`, `l1_transaction_metadata`) are handled at the **fact table level**, not in dimensions.

**Dimension Perspective**:
- Both L1 and L2 chains have the same `dim_chains` schema
- Both use `artemis_chain_id` as immutable identifier
- Both use `coingecko_id` for pricing native tokens
- L1/L2 distinction is captured in chain attributes (e.g., `is_l2` flag) but doesn't affect join patterns

**Fact Table Perspective**:
- L2 chains populate `l1_fee` and `l1_transaction_metadata` at Bronze layer
- L1 chains NULL-pad these fields
- Unified schema accommodates both without separate dimension tables

### Key Learnings from Multi-Provider Migration

1. **Immutable Identifiers are Critical**:
   - `artemis_chain_id` provides stable reference across all providers
   - Example: Ethereum always `eip155:1` whether from Flipside, Dune, or Goldsky

2. **Provider Differences Isolated to Bronze**:
   - Gas price units differ (Gwei vs Wei) → Bronze normalizes
   - Address formats differ → Bronze lowercases
   - Dimension joins remain identical

3. **Shared Native Tokens**:
   - Abstract (L2) and Ethereum (L1) both use ETH → same `coingecko_id='ethereum'`
   - Dimension table handles this naturally via separate `artemis_chain_id` values

4. **SCD Type 2 Works Across Providers**:
   - Chain metadata changes tracked historically
   - Provider changes don't break dimension history
   - Example: If Abstract switches from Goldsky → QuickNode, `dim_chains` unchanged

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - Overall system architecture
- [PROCESS_FLOW.md](./PROCESS_FLOW.md) - Data flow through layers
- [EXTERNAL_DEPENDENCIES.md](../models/core/evm/agents/roadmaps/EXTERNAL_DEPENDENCIES.md) - External dimension migration plan
- [UNIQUE_KEY_FIXES_COMPLETED.md](../models/core/evm/agents/roadmaps/UNIQUE_KEY_FIXES_COMPLETED.md) - Unique key optimization details
