# Schema Reference: Core Layer Tables

This document defines the standard schema patterns for Core layer processed tables. These tables build on Unified layer base tables to create business logic tables for transfers, balances, and decoded events.

---

## Guiding Principles

- **Inherit standard columns** from unified tables
- **Add business logic columns** (amounts, prices, balances)
- **Maintain `block_date`** for optimized joins and clustering
- **Standardize schemas** across related table families

---

## Standard Required Columns

All Core processed tables inherit these columns from Unified layer tables:

### Block Context (Required)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `block_number` | INTEGER | Block number | From unified tables |
| `block_timestamp` | TIMESTAMP_NTZ | Block timestamp | From unified tables |
| `block_date` | DATE | Block date | Carried forward for clustering and joins |

### Transaction Context (Required for transfer-related tables)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `transaction_hash` | VARCHAR | Transaction hash | From unified tables |
| `transaction_index` | INTEGER | Transaction index | From unified tables |
| `event_index` | INTEGER | Event index | -1 for non-event transfers |
| `trace_index` | INTEGER | Trace index | -1 for non-trace transfers |

### Chain & VM Metadata (Required)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `artemis_chain_id` | VARCHAR | Immutable Artemis chain ID | For PK/FK relationships |
| `chain` | VARCHAR | Human-readable chain name | For filtering (e.g., 'ethereum') |
| `vm_type` | VARCHAR | VM type identifier | From unified tables |

### Source Metadata (Required)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `source_system` | VARCHAR | Data source system | From unified tables |
| `ingested_at` | TIMESTAMP_NTZ | Ingestion timestamp | From unified tables |
| `updated_at` | TIMESTAMP_NTZ | Last update timestamp | From unified tables |
| `source_row_hash` | VARCHAR | Content hash | For change detection |

### L2-Specific Fields (Optional - Unified/Gold Layer Only)

**Note**: These fields are present in Unified/Gold layer transaction tables but typically not carried to Core layer.

| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `l1_fee` | VARCHAR | L1 data availability fee | NULL for L1 chains (Ethereum, Kaia); Populated for L2 chains (Abstract) |
| `l1_transaction_metadata` | VARIANT | L1 metadata JSON | NULL for L1 chains; Contains L1 gas details for L2 chains |

**Production Examples**:
- **Ethereum (L1)**: `l1_fee=NULL`, `l1_transaction_metadata=NULL`
- **Kaia (L1)**: `l1_fee=NULL`, `l1_transaction_metadata=NULL`
- **Abstract (L2)**: `l1_fee='5000000000000'`, `l1_transaction_metadata={"l1GasUsed": "2500", "l1GasPrice": "15000000000"}`

---

## Table-Specific Schemas

### 1. fact_evm_decoded_events

**Unique Key:** `["transaction_hash", "event_index", "artemis_chain_id"]`

**Purpose:** Decoded EVM event logs with event dimension join and UDF decoding

**Schema:**
```sql
-- Block context
block_number              INTEGER
block_timestamp           TIMESTAMP_NTZ
block_date                DATE

-- Transaction context
transaction_hash          VARCHAR
transaction_index         INTEGER
event_index               INTEGER

-- Event data
contract_address          VARCHAR        -- Lowercased
topic_0                   VARCHAR        -- Event signature hash
topics                    ARRAY          -- All topics
data                      VARCHAR        -- Event data hex string

-- Chain metadata
artemis_chain_id          VARCHAR
vm_type                   VARCHAR

-- Decoded event fields
event_name                VARCHAR        -- From dim_events_silver
event_info                VARIANT        -- From dim_events_silver
decoded_log               VARIANT        -- UDF decoded parameters (JSON)
decoded_log_status        BOOLEAN        -- Decoding success status

-- Override fields (for pre-computed decoded events)
has_override              BOOLEAN        -- True when override_decoded_log is populated
override_event_type             VARCHAR        -- Type of override (e.g., 'genesis_transfer', 'tip20_transfer')
override_decoded_log      VARIANT        -- Pre-computed decoded log (bypasses UDF)

-- Source metadata
source_system             VARCHAR
ingested_at               TIMESTAMP_NTZ
updated_at                TIMESTAMP_NTZ
source_row_hash           VARCHAR
```

**Notes:**
- Joins to `dim_events_silver` (external to nextgen dbt - migration planned) on `topic_0` and `indexed_topic_count`
- Uses UDF for decoding: `decode_evm_event_log()`
- `decoded_log` is JSON object: `{"from": "...", "to": "...", "value": "..."}`
- **Override Pattern**: When `has_override = true`, the `override_decoded_log` is used directly and the UDF is bypassed via IFF (not COALESCE, which evaluates all arguments)
- TODO: Replace external dim_events_silver reference with dbt model (see EXTERNAL_DEPENDENCIES.md)

---

### 2. Token Transfer Pipeline (standardized → classified → enriched)

**Unique Key:** `["transaction_hash", "event_index", "artemis_chain_id"]`

**Purpose:** ERC-20 token transfers extracted from Transfer events with pricing

**Schema:**
```sql
-- Block context
block_number              INTEGER
block_timestamp           TIMESTAMP_NTZ
block_date                DATE

-- Transaction context
transaction_hash          VARCHAR
transaction_index         INTEGER
event_index               INTEGER
trace_index               INTEGER        -- Always -1 (from events)

-- Transfer data
contract_address          VARCHAR        -- Token contract (lowercased)
from_address              VARCHAR        -- From decoded_log (lowercased)
to_address                VARCHAR        -- From decoded_log (lowercased)
amount_raw                NUMBER         -- Raw token amount
amount_native             NUMBER         -- amount_raw / pow(10, decimals)
amount_usd                NUMBER         -- amount_native * price_usd

-- Pricing data
price_usd                 NUMBER         -- Token price in USD
decimals                  INTEGER        -- Token decimals
token_symbol              VARCHAR        -- Token symbol

-- Classification
transfer_type             VARCHAR        -- Always 'token'

-- Chain metadata
artemis_chain_id          VARCHAR
vm_type                   VARCHAR

-- Source metadata
source_system             VARCHAR
ingested_at               TIMESTAMP_NTZ
updated_at                TIMESTAMP_NTZ
source_row_hash           VARCHAR
```

**Notes:**
- Extracts Transfer events (topic_0 = `0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef`)
- Joins to `daily_token_prices_by_chain` on `(date, artemis_chain_id, contract_address)` using coingecko_id
- Uses `coalesce(p.decimals, 18)` for decimals fallback
- Uses `coalesce(p.symbol, 'UNKNOWN')` for symbol fallback
- Special handling for USDT Issue/Redeem events (see SPECIAL_CASES.md Case 2)

---

### 3. fact_evm_native_transfers

**Unique Key:** `["transaction_hash", "trace_index", "artemis_chain_id"]`

**Purpose:** Native token transfers (ETH, AVAX, etc.) from traces, transactions, and gas fees with pricing

**Schema:**
```sql
-- Block context
block_number              INTEGER
block_timestamp           TIMESTAMP_NTZ
block_date                DATE

-- Transaction context
transaction_hash          VARCHAR
transaction_index         INTEGER
event_index               INTEGER        -- Always -1 (from traces)
trace_index               INTEGER        -- From traces (-1 for tx value/fees)

-- Transfer data
contract_address          VARCHAR        -- Synthetic: 'eip155:<chain_id>:native'
from_address              VARCHAR        -- Lowercased
to_address                VARCHAR        -- Lowercased
amount_raw                NUMBER         -- Raw native amount (wei for EVM)
amount_native             NUMBER         -- amount_raw / 1e18 (wei to ETH)
amount_usd                NUMBER         -- amount_native * price_usd

-- Pricing data
price_usd                 NUMBER         -- Native token price
decimals                  INTEGER        -- Always 18 for EVM native tokens
token_symbol              VARCHAR        -- Native token symbol (ETH, AVAX, etc.)

-- Classification
transfer_type             VARCHAR        -- Always 'native'

-- Chain metadata
artemis_chain_id          VARCHAR
vm_type                   VARCHAR

-- Source metadata
source_system             VARCHAR
ingested_at               TIMESTAMP_NTZ
updated_at                TIMESTAMP_NTZ
source_row_hash           VARCHAR
```

**Notes:**
- Combines three sources: traces (native transfers), transactions (tx value), gas fees
- Joins to `daily_token_prices_by_chain` on `(date, coingecko_id)` using `coingecko_id_for_pricing` (gas token ID)
- L2 chains use gas token pricing (e.g., Abstract uses 'ethereum' for ETH gas token)
- Uses `fallback_price` for genesis transactions ($0.31 for Ethereum)
- Synthetic `contract_address`: `legacy_chain_agnostic_id || ':native'` (e.g., 'eip155:1:native')
- Source from `gold_chains_metadata.native_token_contract_address`

---

### 4. fact_evm_transfers

**Unique Key:** `["transaction_hash", "event_index", "trace_index", "artemis_chain_id", "transfer_type"]`

**Purpose:** Unified view of all transfers (token + native)

**Schema:**
```sql
-- Same columns as fact_evm_classified_token_transfers and fact_evm_native_transfers
-- Simple UNION ALL of both tables
```

**Notes:**
- `UNION ALL of fact_evm_classified_token_transfers and fact_evm_native_transfers`
- Both source tables must have identical schemas
- `transfer_type` distinguishes 'token' vs 'native'
- See DESIGN_DECISIONS.md for rationale on separate models vs unified approach

---

### 5. fact_evm_address_credits

**Unique Key:** `["transaction_hash", "event_index", "trace_index", "artemis_chain_id", "address", "contract_address"]`

**Purpose:** Inbound transfers (credits) to addresses

**Schema:**
```sql
-- Block context
block_number              INTEGER
block_timestamp           TIMESTAMP_NTZ
block_date                DATE

-- Transaction context
transaction_hash          VARCHAR
transaction_index         INTEGER
event_index               INTEGER
trace_index               INTEGER

-- Address & token
address                   VARCHAR        -- to_address from fact_evm_transfers
contract_address          VARCHAR        -- Token/native contract

-- Credit amounts
credit_raw                NUMBER         -- amount_raw from fact_evm_transfers
credit_native             NUMBER         -- amount_native from fact_evm_transfers
credit_usd                NUMBER         -- amount_usd from fact_evm_transfers

-- Token metadata
decimals                  INTEGER        -- Token decimals
token_symbol              VARCHAR        -- Token symbol

-- Classification
transfer_type             VARCHAR        -- 'token' or 'native'

-- Chain metadata
artemis_chain_id          VARCHAR
vm_type                   VARCHAR

-- Source metadata
source_system             VARCHAR
ingested_at               TIMESTAMP_NTZ
updated_at                TIMESTAMP_NTZ
source_row_hash           VARCHAR
```

**Notes:**
- Filters `fact_evm_transfers` where `to_address` is not burn/null/system addresses
- `address` is `to_address` from `fact_evm_transfers`
- Excludes today's data (`block_date < current_date()`)

---

### 6. fact_evm_address_debits

**Unique Key:** `["transaction_hash", "event_index", "trace_index", "artemis_chain_id", "address", "contract_address"]`

**Purpose:** Outbound transfers (debits) from addresses

**Schema:**
```sql
-- Block context
block_number              INTEGER
block_timestamp           TIMESTAMP_NTZ
block_date                DATE

-- Transaction context
transaction_hash          VARCHAR
transaction_index         INTEGER
event_index               INTEGER
trace_index               INTEGER

-- Address & token
address                   VARCHAR        -- from_address from fact_evm_transfers
contract_address          VARCHAR        -- Token/native contract

-- Debit amounts
debit_raw                 NUMBER         -- amount_raw from fact_evm_transfers
debit_native              NUMBER         -- amount_native from fact_evm_transfers
debit_usd                 NUMBER         -- amount_usd from fact_evm_transfers

-- Token metadata
decimals                  INTEGER        -- Token decimals
token_symbol              VARCHAR        -- Token symbol

-- Classification
transfer_type             VARCHAR        -- 'token' or 'native'

-- Chain metadata
artemis_chain_id          VARCHAR
vm_type                   VARCHAR

-- Source metadata
source_system             VARCHAR
ingested_at               TIMESTAMP_NTZ
updated_at                TIMESTAMP_NTZ
source_row_hash           VARCHAR
```

**Notes:**
- Filters `fact_evm_transfers` where `from_address` is not burn/null/system addresses
- `address` is `from_address` from `fact_evm_transfers`
- Excludes today's data (`block_date < current_date()`)

---

### 7. agg_evm_address_balances

**Unique Key:** `["address", "contract_address", "block_date", "artemis_chain_id"]`

**Purpose:** Running balances for addresses over time (aggregated from credits/debits)

**Schema:**
```sql
-- Time context
block_date                DATE           -- Daily snapshot
block_number              INTEGER        -- Latest block for this date

-- Address & token
address                   VARCHAR        -- Address (lowercased)
contract_address          VARCHAR        -- Token contract address
address_prefix            VARCHAR        -- First 5 chars (anonymization)

-- Balance amounts
balance_raw               NUMBER         -- Running balance in raw units
balance_native            NUMBER         -- Running balance in native units
balance_usd               NUMBER         -- Running balance in USD

-- Token metadata
decimals                  INTEGER        -- Token decimals
token_symbol              VARCHAR        -- Token symbol

-- Classification
transfer_type             VARCHAR        -- 'token' or 'native'

-- Chain metadata
artemis_chain_id          VARCHAR
vm_type                   VARCHAR

-- Source metadata
source_system             VARCHAR
ingested_at               TIMESTAMP_NTZ
updated_at                TIMESTAMP_NTZ
source_row_hash           VARCHAR
```

**Notes:**
- **Aggregate table:** Uses window functions to calculate running balances
- Combines `fact_evm_address_credits` (positive) and `fact_evm_address_debits` (negative)
- Window function: `sum(flow) over (partition by contract_address, address, artemis_chain_id, vm_type order by block_date, block_number rows unbounded preceding)`
- Incremental logic brings forward latest balance for addresses with new activity
- `address_prefix` is `left(address, 5)` for anonymization/grouping
- Unique key uses `block_date` (not `block_timestamp`) for date granularity (see DESIGN_DECISIONS.md)

---

## Schema Patterns

### Transfer Tables Pattern
All transfer-related tables share these columns:
- `block_timestamp`, `block_date`, `block_number`
- `transaction_hash`, `transaction_index`
- `event_index`, `trace_index` (with -1 for non-applicable)
- `contract_address`, `from_address`, `to_address`
- `amount_raw`, `amount_native`, `amount_usd`
- `price_usd`, `decimals`, `token_symbol`, `transfer_type`
- Standard metadata columns

### Credit/Debit Tables Pattern
Both credit and debit tables:
- Inherit all columns from `fact_evm_transfers`
- Rename `to_address`/`from_address` to `address`
- Rename `amount_*` to `credit_*`/`debit_*`
- Filter out burn/null/system addresses
- Exclude today's data

### Balance Table Pattern
Balance aggregation table:
- Uses window functions (not materialized credits/debits)
- Calculates running balances per `(contract_address, address, artemis_chain_id, vm_type)`
- Includes `address_prefix` for anonymization
- Incremental logic brings forward latest balance
- Uses `block_date` for date granularity (not `block_timestamp`)

### Override Pattern (Events)

The 3-column override pattern allows pre-computed decoded event data to bypass the UDF:

| Column | Type | Description |
|--------|------|-------------|
| `has_override` | BOOLEAN | True when override is populated |
| `override_event_type` | VARCHAR | Classification of override source |
| `override_decoded_log` | VARIANT | Pre-computed decoded log JSON |

**Override Types:**
- `genesis_transfer` - Synthetic Transfer events for genesis balances (e.g., Optimism stablecoin genesis)
- `tip20_transfer` - Tempo TIP-20 token transfer events
- `backfill_events` - Historical gap-fill events

**Implementation:**
```sql
-- In fact_evm_decoded_events, IFF ensures UDF is bypassed when override exists:
iff(
    e.has_override = true,
    e.override_decoded_log,  -- Use pre-computed value
    udf_decode_event(...)    -- Only called when has_override is false/null
) as decoded_log
```

**Key Points:**
- **IFF vs COALESCE**: Must use IFF because COALESCE evaluates all arguments (UDF would still be called)
- **Bronze Origin**: Override columns are NULL-padded at Bronze level for regular events
- **Tack-In Population**: Override columns are populated by tack-in datasets (genesis, backfill, etc.)
- **Flow Through**: Columns flow from Bronze → Silver → Gold → Unified → Decoded

**Adding New Override Sources:**
1. Create Bronze tack-in model with 3 override columns populated
2. UNION into Silver layer (if active) or referenced from Gold
3. Ensure `override_decoded_log` matches expected structure: `{event_name: ..., decoded_flat: {...}}`

---

## Clustering Recommendations

**Transfer Tables:**
```sql
cluster_by=["artemis_chain_id", "block_date", "contract_address"]
```

**Credit/Debit Tables:**
```sql
cluster_by=["artemis_chain_id", "block_date", "address"]
```

**Balance Table:**
```sql
cluster_by=["artemis_chain_id", "block_date", "contract_address", "address"]
```

---

## Data Quality Standards

### Address Filtering
All credit/debit/balance tables exclude:
- `'0x0000000000000000000000000000000000000000'` (EVM burn address)
- `'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'` (Tron null address)
- `'system'` (system address)

### Date Filtering
All processed tables exclude today's data:
- `block_date < current_date()` (incomplete data)

### Incremental Filtering
All tables use chain-aware incremental filtering:
- New chains: Full load (all historical data)
- Existing chains: Hash-based filtering with 3-day lookback

---

## Migration Checklist

When adding new chains or VM types:
1. Ensure unified tables have required columns
2. Processed tables automatically inherit from unified tables
3. Test schema compatibility with `SELECT *` unions
4. Verify pricing joins work for new chains
5. Update chain→coingecko_id mapping in `chains_seed.csv` for native transfers
6. Verify synthetic `native_token_contract_address` in `gold_chains_metadata` (from chains_seed.csv)

---

## Related Documentation

- [DESIGN_DECISIONS.md](./DESIGN_DECISIONS.md) - Why certain schema patterns were chosen
- [SPECIAL_CASES.md](./SPECIAL_CASES.md) - Edge cases (provider differences, USDT, genesis transactions, L2 chains, etc.)
- [INCREMENTAL_STRATEGY.md](./INCREMENTAL_STRATEGY.md) - How incremental loading works per layer
- [ARCHITECTURE.md](./ARCHITECTURE.md) - Overall system architecture
- PROCESS_FLOW.md - Data flow through layers (archived to `../archive/overview/PROCESS_FLOW.md`)
- [DIMENSIONS.md](./DIMENSIONS.md) - Dimension tables and SCD Type 2 implementation
- [OVERVIEW.md](./OVERVIEW.md) - High-level system overview
