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
│   ├── raw/raw_chains_metadata.sql
│   ├── bronze/bronze_chains_metadata.sql
│   ├── silver/silver_chains_metadata.sql
│   └── gold/gold_chains_metadata.sql     # FINAL: GOLD.CHAINS_METADATA.chains
│
├── protocols/                        # Protocol metadata (SCD Type 2)
│   ├── seeds/protocols_seed.csv          # Source: protocol definitions
│   ├── raw/raw_protocols.sql
│   ├── bronze/bronze_protocols.sql
│   ├── silver/silver_protocols.sql
│   └── gold/gold_protocols.sql           # FINAL: GOLD.PROTOCOLS_METADATA.protocols
│
├── protocol_contracts/               # Protocol contract addresses (SCD Type 2)
│   ├── seeds/protocol_contracts_seed.csv # Source: contract definitions
│   ├── raw/raw_protocol_contracts.sql
│   ├── bronze/bronze_protocol_contracts.sql
│   ├── silver/silver_protocol_contracts.sql
│   └── gold/gold_protocol_contracts.sql  # FINAL: GOLD.PROTOCOLS_METADATA.protocol_contracts
│
└── coingecko/                       # CoinGecko parent (identity → price hierarchy)
    ├── README.md                     # Parent overview (3-seed inventory + hierarchy framing)
    ├── token_contracts/              # Token contract addresses by chain
    │   ├── raw/
    │   │   ├── raw_chain_contract_addresses_coingecko.sql  # CoinGecko API data
    │   │   └── raw_chain_contract_addresses_seed.sql       # Manual seed data
    │   ├── bronze/
    │   │   ├── bronze_chain_contract_addresses_coingecko.sql
    │   │   └── bronze_chain_contract_addresses_seed.sql
    │   ├── silver/silver_chain_contract_addresses_map.sql
    │   └── gold/coingecko_contract_metadata.sql  # FINAL: GOLD.COINGECKO_TOKEN_CONTRACTS.contract_metadata
    │
    └── token_prices/                 # Token pricing data
        ├── raw/                       # CoinGecko API snapshots
        │   ├── raw_coingecko_metrics_snapshots.sql
        │   ├── raw_coingecko_token_prices.sql
        │   ├── raw_coingecko_token_market_caps.sql
        │   ├── raw_coingecko_token_volumes.sql
        │   └── raw_coingecko_token_circulating_supply.sql
        ├── bronze/                    # Normalization + deduplication
        │   ├── bronze_coingecko_historical_metrics.sql
        │   ├── bronze_coingecko_latest_metrics_deduplicated_v2.sql
        │   ├── bronze_coingecko_prices_today.sql
        │   └── bronze_coingecko_prices_yesterday.sql
        ├── silver/                    # Unified pricing view
        │   ├── silver_coingecko_token_unified.sql       # By coingecko_id
        │   └── silver_coingecko_token_unified_by_chain.sql  # By chain + contract
        ├── gold/                      # Production pricing tables
        │   ├── daily_token_prices_by_id.sql    # FINAL: GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_id
        │   └── daily_token_prices_by_chain.sql # FINAL: GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_chain
        └── agents/                    # Diagnostic and analysis queries; agentic helper documentation, etc.
```

---

## Key Dimension Tables

### 1. gold_chains_metadata (chains)

**Location**: `GOLD.CHAINS_METADATA.chains`
**Type**: SCD Type 2 (tracks historical changes)
**Purpose**: Authoritative source for chain metadata

**Key Columns**:
- `artemis_chain_id` (VARCHAR) - Immutable chain identifier for PK/FK relationships
- `chain` (VARCHAR) - Human-readable chain name (e.g., 'ethereum', 'base')
- `vm_type` (VARCHAR) - Virtual machine type ('evm', 'movevm', 'svm', etc.)
- `chain_id_format` (VARCHAR) - Format standard (e.g., 'eip155')
- `chain_id_reference` (VARCHAR) - CAIP-2 reference portion of the chain identifier (e.g., '1' for Ethereum, 'pio-mainnet-1' for Provenance)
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
select * from GOLD.CHAINS_METADATA.chains where is_current = true

-- Historical view (all versions)
select * from GOLD.CHAINS_METADATA.chains order by artemis_chain_id, effective_start_ts

-- Point-in-time query
select *
from GOLD.CHAINS_METADATA.chains
where effective_start_ts <= '2024-01-01'
  and (effective_end_ts > '2024-01-01' or effective_end_ts is null)
```

**Usage in Pipeline**:
- **Bronze layer**: Injects `artemis_chain_id` and `vm_type` into fact tables
- **Native transfers**: Uses `native_token_contract_address`, `native_token_symbol`, `native_token_decimals`
- **Pricing**: Joins via `coingecko_id` for native token prices
- **Filtering**: Uses `is_active` to exclude inactive chains

**Production Examples** (29 EVM chains across 4 providers — Goldsky, Flipside, Dune, SonarX):

| Chain | Provider | artemis_chain_id | native_token_symbol | coingecko_id | L1/L2 |
|-------|----------|------------------|---------------------|--------------|-------|
| **Ethereum** | Flipside | `eip155:1` | ETH | ethereum | L1 |
| **Kaia** | Dune | `eip155:8217` | KAIA | kaia | L1 |
| **Abstract** | Goldsky | `eip155:2741` | ETH | ethereum | L2 |
| **Arbitrum** | Flipside | `eip155:42161` | ETH | ethereum | L2 |
| **Optimism** | Flipside | `eip155:10` | ETH | ethereum | L2 |
| **BSC** | Flipside | `eip155:56` | BNB | binancecoin | L1 |
| ...   | ...      | ...              | ...                 | ...          | ...   |

**Note**: Abstract (L2) shares the same `coingecko_id` as Ethereum because both use ETH as native token. The `artemis_chain_id` uniquely identifies each chain.

**IMPORTANT**: The following columns are IMMUTABLE for a given chain:
- `native_token_contract_address`
- `native_token_symbol`
- `native_token_decimals`

These values are stored directly in fact tables for query convenience (avoids joins) without risk of reprocessing from dimension changes.

---

### 2. protocols

**Location**: `GOLD.PROTOCOLS_METADATA.protocols`
**Type**: SCD Type 2 (tracks historical changes)
**Purpose**: Centralized protocol metadata (names, types, external IDs)

**Replaces**: `dim_all_apps_gold` with enhanced metadata and true IDs

**Key Columns**:
- `artemis_protocol_id` (VARCHAR) - Immutable protocol identifier for PK/FK relationships
- `protocol_code` (VARCHAR) - Human-readable protocol code (e.g., 'circle', 'uniswap')
- `protocol_name` (VARCHAR) - Display name (e.g., 'Circle', 'Uniswap')
- `protocol_type` (VARCHAR) - Protocol type (e.g., 'stablecoin', 'dex', 'lending')
- `category_code` (VARCHAR) - Category classification
- `subcategory_code` (VARCHAR) - Subcategory classification
- `coingecko_id` (VARCHAR) - CoinGecko identifier for pricing
- `defillama_protocol_id` (VARCHAR) - DeFiLlama identifier
- `website_url` (VARCHAR) - Protocol website
- `icon_url` (VARCHAR) - Protocol icon URL
- `description` (TEXT) - Protocol description
- `is_visible` (BOOLEAN) - Whether visible in UI
- `is_current` (BOOLEAN) - SCD Type 2 current row indicator
- `effective_start_ts` (TIMESTAMP) - When this version became effective
- `effective_end_ts` (TIMESTAMP) - When this version was superseded

**Usage in Pipeline**:
- **Protocol enrichment**: Joined by `artemis_protocol_id` to enrich protocol contracts
- **External integrations**: `coingecko_id` and `defillama_protocol_id` for pricing/TVL data
- **UI/Reporting**: Display names, icons, descriptions for user-facing applications

**Example Query**:
```sql
-- Get all stablecoin protocols
SELECT
    protocol_code,
    protocol_name,
    coingecko_id,
    defillama_protocol_id
FROM GOLD.PROTOCOLS_METADATA.protocols
WHERE category_code = 'stablecoin'
  AND is_current = true
ORDER BY protocol_name;
```

---

### 3. protocol_contracts

**Location**: `GOLD.PROTOCOLS_METADATA.protocol_contracts`
**Type**: SCD Type 2 (tracks historical changes)
**Purpose**: Unified registry of all protocol-associated addresses (tokens, bridges, treasuries, pools, etc.)

**Replaces**: Legacy per-chain stablecoin contract tables (19+ separate tables) and protocol special addresses dimension

**Key Columns**:
  - `artemis_protocol_contract_id` (VARCHAR) - Immutable identifier: `{chain_id}:{contract_address}`
  - `artemis_chain_id` (VARCHAR) - FK to chains dimension
  - `artemis_protocol_id` (VARCHAR) - FK to protocols dimension
  - `chain` (VARCHAR) - Chain name
  - `vm_type` (VARCHAR) - VM type from chain
  - `contract_address` (VARCHAR) - Contract address (lowercased)
  - `protocol_code` (VARCHAR) - Protocol code (natural key)
  - `protocol_name` (VARCHAR) - Protocol display name (denormalized)
- **Three-tier classification**:
  - `contract_type` (VARCHAR) - Level 1: token, bridge, treasury, pool, router, vault, etc.
  - `contract_subtype` (VARCHAR) - Level 2: erc20, erc721, reserve, liquidity_pool, etc.
  - `asset_class` (VARCHAR) - Level 3: stablecoin, governance_token, utility_token, etc. (NULL for non-tokens)
- **Token metadata**:
  - `token_symbol` (VARCHAR) - Token symbol
  - `token_name` (VARCHAR) - Token name
  - `decimals` (INTEGER) - Token decimals
- **Bridge relationships**:
  - `destination_chain_id` (VARCHAR) - FK to chains (for bridges only)
  - `destination_chain` (VARCHAR) - Destination chain name
  - `bridge_direction` (VARCHAR) - Bridge direction (inbound/outbound/bidirectional)
- **Parent-child linking**:
  - `parent_contract_address` (VARCHAR) - Links bridges→tokens, treasuries→tokens
- **Deployment info**:
  - `deployment_block` (BIGINT) - Block number deployed
  - `deployment_date` (DATE) - Deployment date
  - `deployment_tx_hash` (VARCHAR) - Deployment transaction hash
  - `deployer_address` (VARCHAR) - Deployer address
- **Contract metadata**:
  - `is_proxy` (BOOLEAN) - Is proxy contract
  - `implementation_address` (VARCHAR) - Implementation address (if proxy)
  - `description` (TEXT) - Contract description
- **Lifecycle tracking**:
  - `is_active` (BOOLEAN) - Currently active
  - `deprecated_date` (DATE) - When deprecated
  - `replacement_contract_id` (VARCHAR) - Replacement contract
- **SCD Type 2**:
  - `is_current` (BOOLEAN) - Current version indicator
  - `effective_start_ts` (TIMESTAMP) - Version effective date
  - `effective_end_ts` (TIMESTAMP) - Version superseded date

**Usage in Pipeline - Stablecoin Example**:
```sql
-- Filter token transfers to stablecoins only
SELECT
    t.transaction_hash,
    t.from_address,
    t.to_address,
    t.amount_native,
    pc.token_symbol,
    pc.protocol_name
FROM GOLD.EVM.fact_evm_token_transfers t
INNER JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts pc
    ON t.contract_address = pc.contract_address
    AND t.artemis_chain_id = pc.artemis_chain_id
    AND pc.is_current = true
WHERE pc.asset_class = 'stablecoin'
  AND t.block_date >= '2024-01-01';

-- Replaces 9 jobs per chain × 20 chains = 180 separate legacy stablecoin jobs!
```

**Three-Tier Classification Examples**:
```sql
-- Level 1: All tokens
WHERE contract_type = 'token'

-- Level 2: All ERC-20 tokens
WHERE contract_subtype = 'erc20'

-- Level 3: All stablecoins
WHERE asset_class = 'stablecoin'
```

**Parent-Child Relationship Example**:
```sql
-- Find all bridges for USDC
SELECT
    bridge.contract_address as bridge_address,
    bridge.destination_chain,
    token.token_symbol,
    token.contract_address as token_address
FROM GOLD.PROTOCOLS_METADATA.protocol_contracts bridge
INNER JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts token
    ON bridge.parent_contract_address = token.contract_address
    AND bridge.artemis_chain_id = token.artemis_chain_id
WHERE bridge.contract_type = 'bridge'
  AND token.token_symbol = 'USDC'
  AND bridge.is_current = true
  AND token.is_current = true;
```

**Treasury/Special Addresses**:
Legacy "premint" addresses are now `contract_type = 'treasury'` with `contract_subtype = 'reserve'`.

---

### 4. coingecko_contract_metadata

**Location**: `GOLD.COINGECKO_TOKEN_CONTRACTS.contract_metadata`
**Type**: View (always reflects current state - created off of materialized silver table)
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

### 5. daily_token_prices_by_id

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
- You already have `coingecko_id` (e.g., from `gold_chains_metadata.coingecko_id`)
- Token-level analysis that doesn't care about specific chains
- Native token pricing (ETH, AVAX, BNB, etc.)

**When NOT to Use**:
- If you need to join on `(chain, contract_address)` → Use `daily_token_prices_by_chain` instead

**Example Usage**:
```sql
-- Price native transfers using coingecko_id from gold_chains_metadata
select
    nt.*,
    p.price as native_token_price_usd,
    nt.amount_native * p.price as amount_usd
from fact_evm_native_transfers nt
inner join gold_chains_metadata c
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

### 6. daily_token_prices_by_chain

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
   - Blocked from full refresh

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

## Performance Considerations

### 1. Dimension Table Materialization

**Views (Always Current)**:
- `coingecko_contract_metadata`: Lightweight, always reflects current state
- Pattern: When freshness > storage cost

**Incremental Tables (Historical + Current)**:
- `gold_chains_metadata`: SCD Type 2 tracking
- `daily_token_prices_by_id`: Large historical dataset
- `daily_token_prices_by_chain`: Large historical dataset
- Pattern: When storage + query performance > freshness

### 2. Clustering Strategies

**gold_chains_metadata**:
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
- `gold_chains_metadata` (broadcast to all nodes)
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
-- Read all of silver each run; merge upserts by change_id.
-- SCD2 closure rows reuse their existing change_id but carry updated effective_end_ts/is_current,
-- so they must reach the merge to close the prior version. A `change_id not in (...)` filter here
-- would drop those rows and leave multiple is_current=true versions in gold (#4043).
select * from {{ ref("silver_<entity>") }}
```

**Current State Query**:
```sql
select * from GOLD.CHAINS_METADATA.CHAINS where is_current = true
```

**Point-in-Time Query**:
```sql
select *
from GOLD.CHAINS_METADATA.CHAINS
where effective_start_ts <= '2024-01-01'
  and (effective_end_ts > '2024-01-01' or effective_end_ts is null)
```

---

## External Dependencies

### Current State

The following dimension tables were previously **external references** but have been migrated:

1. ~~**GOLD.DIMENSIONS.dim_events_silver**~~ **RESOLVED**
   - Used by: `fact_evm_decoded_events`
   - Purpose: Event signature decoding
   - Status: Now uses `{{ ref('gold_events_metadata') }}` within dbt lineage (PR #3397). The events_metadata pipeline (RAW -> Bronze -> Silver -> Gold) replaces the external dim_events_silver reference.

2. ~~**GOLD.DIMENSIONS.dim_daily_token_prices_by_id**~~ **RESOLVED**
   - Used by: `fact_evm_native_transfers`
   - Purpose: Native token pricing
   - Status: Now uses `{{ ref('daily_token_prices_by_id') }}` within dbt lineage

3. **chains_seed** (source table)
   - Used by: `gold_chains_metadata` pipeline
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
  - name: gold_chains_metadata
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
from GOLD.CHAINS_METADATA.CHAINS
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
from GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_id
group by coingecko_id
having missing_days > 0
```

---

## Multi-Provider Validation

### Design Goal: Provider-Agnostic Dimensions

**Principle**: Dimension tables (especially `GOLD.CHAINS_METADATA.CHAINS`) must work identically across all blockchain data providers without provider-specific logic.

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
- Both L1 and L2 chains have the same `gold_chains_metadata` schema
- Both use `artemis_chain_id` as immutable identifier
- Both use `coingecko_id` for pricing native tokens
- L1/L2 distinction is captured in chain attributes (e.g., `is_l2` flag) but doesn't affect join patterns

### Key Learnings from Multi-Provider Migration

1. **Immutable Identifiers are Critical**:
   - `artemis_chain_id` provides stable reference across all providers
   - Example: Ethereum always `eip155:1` whether from Flipside, Dune, or Goldsky

2. **Shared Native Tokens**:
   - Abstract (L2) and Ethereum (L1) both use ETH → same `coingecko_id='ethereum'`
   - Dimension table handles this naturally via separate `artemis_chain_id` values

3. **SCD Type 2 Works Across Providers**:
   - Chain metadata changes tracked historically
   - Provider changes don't break dimension history
   - Example: If Abstract switches from Goldsky → QuickNode, `gold_chains_metadata` unchanged

---

## Related Documentation

- [ARCHITECTURE.md](./ARCHITECTURE.md) - Overall system architecture
- PROCESS_FLOW.md - Data flow through layers (archived to `../archive/overview/PROCESS_FLOW.md`)
- [CHAIN_MIGRATION_GUIDE.md](../agents/CHAIN_MIGRATION_GUIDE.md) - Guide for adding new chains (includes dimension setup)
