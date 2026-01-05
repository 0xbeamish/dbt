# Standard Schema: Unified Tables

**Database:** `GOLD`  
**Schema:** `UNIFIED`  
**Purpose:** Cross-chain, cross-VM standardized fact tables

---

## ⚠️ Production Status

**NOT IN PRODUCTION YET** - These cross-VM unified tables are placeholders for future cross-VM analytics.

**Current Production Approach:**
1. **VM-Specific Outputs**: Create outputs by VM type (`outputs/evm/`, `outputs/movevm/`)
2. **Combine Outputs**: Union VM-specific outputs in `outputs/all/` when schemas align
3. **App-Specific Models**: Send combined outputs to app-specific, stablecoin-specific models

**Why This Approach:**
- Cross-VM schema alignment at the base table level is complex
- VM-specific outputs allow independent scaling by VM type
- Combining outputs provides more flexibility than unified base tables
- App-specific models consume from combined outputs, not unified base tables

**Future Consideration:**
These unified base tables may be used for simple cross-VM queries, but the primary production path is: VM-specific outputs → Combined outputs → App-specific models.

---

## Overview

All unified tables follow a consistent schema pattern with **required columns** that enable cross-chain and cross-VM operations. These tables are placeholders for potential future cross-VM analytics, but **are not currently used in production**.

**Key Principles:**
- ✅ **Standardized column names** across all tables
- ✅ **Required metadata columns** for lineage and debugging
- ✅ **`block_date` column** for optimized joins and clustering
- ✅ **Cross-chain support** via `chain` and `chain_id` columns
- ✅ **Cross-VM support** via `vm_type` column

---

## Standard Required Columns

All unified tables **must** include these columns in this order:

### 1. Block Context (Required)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `block_number` | INTEGER | Block number | Primary identifier for blocks table |
| `block_timestamp` | TIMESTAMP_NTZ | Block timestamp | Precise timestamp of block |
| `block_date` | DATE | Block date (derived) | **OPTIMIZATION:** Computed from `block_timestamp::date` for clustering and joins |

### 2. Transaction Context (Required for transactions, events, traces)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `transaction_hash` | VARCHAR | Transaction hash | Standardized naming (not `tx_hash`) |
| `transaction_index` | INTEGER | Transaction index within block | Standardized naming (not `tx_position`) |

### 3. Chain & VM Metadata (Required)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `artemis_chain_id` | VARCHAR | Immutable chain identifier | PK/FK to dim_chains, used for joins to get chain metadata |
| `vm_type` | VARCHAR | VM type identifier | e.g., 'evm', 'movevm', 'hypercore' |

**Note**: `chain` and `chain_id` strings are NOT stored in fact tables. Use `artemis_chain_id` for joins to `dim_chains` to get chain metadata (name, symbol, legacy_chain_agnostic_id, etc.).

### 4. Source Metadata (Required)
| Column | Type | Description | Notes |
|--------|------|-------------|-------|
| `source_system` | VARCHAR | Data source system | e.g., 'flipside', 'sui-indexer' |
| `ingested_at` | TIMESTAMP_NTZ | Ingestion timestamp | When row was ingested into Bronze layer |
| `source_row_hash` | VARCHAR | Row content hash | MD5 hash for incremental efficiency (from Bronze) |

---

## Table-Specific Schemas

### 1. `fact_blocks`

**Unique Key:** `["block_number", "artemis_chain_id", "vm_type"]`

**Standard Columns (in order):**
```sql
block_number              INTEGER        -- Primary key
block_timestamp           TIMESTAMP_NTZ   -- Block timestamp
block_date                DATE           -- OPTIMIZATION: For clustering and joins
-- Block-specific fields (chain-dependent)
network                   VARCHAR
blockchain                VARCHAR
tx_count                  INTEGER
difficulty                NUMBER
extra_data                VARCHAR
gas_limit                 NUMBER
gas_used                  NUMBER
block_hash                VARCHAR
parent_hash               VARCHAR
receipts_root             VARCHAR
sha3_uncles               VARCHAR
size                      NUMBER
uncle_blocks              INTEGER
miner                     VARCHAR        -- Lowercased in Bronze
nonce                     VARCHAR
base_fee_per_gas          NUMBER
withdrawals               VARIANT
withdrawals_root          VARCHAR
blob_gas_used             NUMBER
excess_blob_gas           NUMBER
parent_beacon_block_root  VARCHAR
block_burn                NUMBER
-- Standard metadata
artemis_chain_id          VARCHAR        -- Required (immutable chain identifier, PK/FK to dim_chains)
vm_type                   VARCHAR        -- Required
source_system             VARCHAR        -- Required
ingested_at               TIMESTAMP_NTZ  -- Required
source_row_hash           VARCHAR        -- Required
```

**Notes:**
- Block-specific fields vary by chain (e.g., EIP-1559 fields only on certain chains)
- `miner` is lowercased in Bronze layer
- All addresses are normalized to lowercase
- `chain` and `chain_id` strings are NOT stored. Use `artemis_chain_id` for joins to `dim_chains` to get chain metadata.

---

### 2. `fact_transactions`

**Unique Key:** `["transaction_hash", "artemis_chain_id", "vm_type"]`

**Standard Columns (in order):**
```sql
block_number              INTEGER        -- Foreign key to blocks
block_timestamp           TIMESTAMP_NTZ  -- Block timestamp
block_date                DATE           -- OPTIMIZATION: For clustering and joins
transaction_hash          VARCHAR        -- Primary key (standardized naming)
nonce                     INTEGER
from_address              VARCHAR        -- Lowercased in Bronze
to_address                VARCHAR        -- Lowercased in Bronze
value                     NUMBER         -- Native token value (wei for EVM)
input_data                VARCHAR        -- Transaction input/call data
gas_limit                 NUMBER
gas_price                 NUMBER
gas_used                  NUMBER
tx_fee                    NUMBER         -- Calculated: gas_used * gas_price
max_fee_per_gas           NUMBER         -- EIP-1559
max_priority_fee_per_gas  NUMBER         -- EIP-1559
effective_gas_price       NUMBER         -- EIP-1559
tx_type                   INTEGER        -- Transaction type (0, 1, 2, etc.)
transaction_index         INTEGER        -- Position in block (standardized naming)
tx_succeeded              BOOLEAN        -- Transaction success status
blob_gas_used             NUMBER         -- EIP-4844 (blobs)
blob_gas_price            NUMBER         -- EIP-4844 (blobs)
l1_fee                    NUMBER         -- L1 fee for L2 chains (NULL for L1 chains). Used in revenue: fees = (gas_price * gas_used) + l1_fee
l1_transaction_metadata   VARIANT        -- L1 transaction metadata JSON for L2 chains (NULL for L1 chains). Contains: l1_gas_used, l1_gas_price, l1_fee_scalar, l1_block_number, l1_base_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar
-- Standard metadata
artemis_chain_id          VARCHAR        -- Required (immutable chain identifier, PK/FK to dim_chains)
vm_type                   VARCHAR        -- Required
source_system             VARCHAR        -- Required
ingested_at               TIMESTAMP_NTZ  -- Required
fallback_price            NUMBER         -- Genesis transaction fallback price ($0.31), null otherwise
source_row_hash           VARCHAR        -- Required
```

**Notes:**
- `transaction_hash` uses standardized naming (not `tx_hash`)
- `transaction_index` uses standardized naming (not `tx_position`)
- `from_address` and `to_address` are lowercased in Bronze layer
- `fallback_price` is only populated for genesis transactions (Ethereum July 30, 2015)
- `l1_fee`: NULL for L1 chains, populated for L2 chains. Critical field used in revenue calculations.
- `l1_transaction_metadata`: NULL for L1 chains, JSON object for L2 chains. Contains extended L1 metadata fields (l1_gas_used, l1_gas_price, l1_fee_scalar, l1_block_number, l1_base_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar). Access via: `l1_transaction_metadata:l1_block_number::integer`

---

### 3. `fact_traces`

**Unique Key:** `["transaction_hash", "trace_index", "artemis_chain_id", "vm_type"]`

**Standard Columns (in order):**
```sql
block_number              INTEGER        -- Foreign key to blocks
block_timestamp           TIMESTAMP_NTZ  -- Block timestamp
block_date                DATE           -- OPTIMIZATION: For clustering and joins
transaction_hash          VARCHAR        -- Foreign key to transactions (standardized naming)
transaction_index         INTEGER        -- Position in block (standardized naming)
trace_index               INTEGER        -- Position within transaction
from_address              VARCHAR        -- Lowercased in Bronze
to_address                VARCHAR        -- Lowercased in Bronze
value                     NUMBER         -- Native token value (wei for EVM)
value_precise_raw         NUMBER         -- Precise value (no decimal conversion)
value_precise              NUMBER         -- Precise value with decimals
gas                       NUMBER         -- Gas allocated
gas_used                  NUMBER         -- Gas consumed
input                     VARCHAR        -- Call input data
output                    VARCHAR        -- Call output data
type                      VARCHAR        -- Trace type (CALL, DELEGATECALL, STATICCALL, CREATE, etc.)
identifier                VARCHAR        -- Additional identifier (trace_address from source)
tx_succeeded              BOOLEAN        -- Transaction success status
trace_succeeded           BOOLEAN        -- Trace success status
error_reason              VARCHAR        -- Error message if failed
-- Standard metadata
chain                     VARCHAR        -- Required
vm_type                   VARCHAR        -- Required
chain_id                  VARCHAR        -- Required (EIP-155 format)
source_system             VARCHAR        -- Required
ingested_at               TIMESTAMP_NTZ  -- Required
source_row_hash           VARCHAR        -- Required
```

**Notes:**
- `transaction_hash` uses standardized naming (not `tx_hash`)
- `transaction_index` uses standardized naming (not `tx_position`)
- `from_address` and `to_address` are lowercased in Bronze layer
- Trace types: CALL, DELEGATECALL, STATICCALL, CREATE, SELFDESTRUCT, etc.

---

### 4. `fact_events`

**Unique Key:** `["transaction_hash", "event_index", "artemis_chain_id", "vm_type"]`

**Standard Columns (in order):**
```sql
block_number              INTEGER        -- Foreign key to blocks
block_timestamp           TIMESTAMP_NTZ  -- Block timestamp
block_date                DATE           -- OPTIMIZATION: For clustering and joins
transaction_hash          VARCHAR        -- Foreign key to transactions
transaction_index         INTEGER        -- Position in block
event_index               INTEGER        -- Position within transaction
contract_address          VARCHAR        -- Contract that emitted event (lowercased in Bronze)
topic_0                   VARCHAR        -- First topic (event signature hash)
topics                    ARRAY          -- All indexed topics (array)
topic_data                VARCHAR        -- Concatenated topic data
data                      VARCHAR        -- Unindexed event data
-- Standard metadata
chain                     VARCHAR        -- Required
vm_type                   VARCHAR        -- Required
chain_id                  VARCHAR        -- Required (EIP-155 format)
source_system             VARCHAR        -- Required
ingested_at               TIMESTAMP_NTZ  -- Required
source_row_hash           VARCHAR        -- Required
```

**Notes:**
- `contract_address` is lowercased in Bronze layer
- `topic_0` is the keccak256 hash of the event signature (e.g., '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef' for Transfer(address,address,uint256))
- `topics` is an array of indexed parameters
- `data` contains unindexed parameters (ABI-encoded)

---

## Schema Enforcement

### Column Ordering
All tables **must** follow this column order:
1. Block context (`block_number`, `block_timestamp`, `block_date`)
2. Transaction context (if applicable: `transaction_hash`, `transaction_index`)
3. Table-specific fields (blocks, transactions, traces, events)
4. Standard metadata (`artemis_chain_id`, `vm_type`, `source_system`, `ingested_at`, `source_row_hash`)

### Naming Conventions
- ✅ Use `transaction_hash` (not `tx_hash`)
- ✅ Use `transaction_index` (not `tx_position`)
- ✅ Use `block_date` (not `date` or `block_date_derived`)
- ✅ Lowercase all address columns in Bronze layer
- ✅ Use `artemis_chain_id` for chain identification (not `chain` or `chain_id` strings)
- ✅ Join to `dim_chains` to get chain metadata (name, symbol, legacy_chain_agnostic_id, etc.)

### Data Types
- ✅ `block_timestamp`: `TIMESTAMP_NTZ` (no timezone)
- ✅ `block_date`: `DATE` (computed from `block_timestamp::date`)
- ✅ `artemis_chain_id`: `VARCHAR` (immutable chain identifier, PK/FK to dim_chains)
- ✅ `vm_type`: `VARCHAR` (lowercase VM type)

---

## Clustering Recommendations

For optimal query performance, consider clustering on:
- **Primary:** `block_date` (enables date-range queries)
- **Secondary:** `artemis_chain_id` (enables chain-specific queries)
- **Tertiary:** Table-specific keys (e.g., `transaction_hash` for transactions/events/traces)

**Example:**
```sql
cluster_by=["artemis_chain_id", "block_date", "transaction_hash"]
```

---

## Migration Notes

When adding new chains or VM types:
1. ✅ Ensure all required columns are present
2. ✅ Follow standard column ordering
3. ✅ Use standardized naming conventions
4. ✅ Include `block_date` computation in unified EVM layer
5. ✅ Test schema compatibility with `SELECT *` unions

