# Dim Chain Contract Addresses

## Overview

**Replaces:** `models/staging/coingecko/dim_coingecko_token_map.sql` (legacy single-view implementation)

**New Implementation:** Modular RAW → BRONZE → SILVER → GOLD layered architecture

This dimension maps contract addresses by chain for tokens/contracts. It answers: "Where is USDT deployed on Ethereum?" → `0xdac17f958d2ee523a2206206994597c13d831ec7`

**Note:** This is not a token-level dimension (which would be one row per token like USDT, USDC). This is a chain-specific contract address mapping, hence the name `dim_chain_contract_addresses`.

---

## Architecture

```
RAW Layer (Views)
├── raw_chain_contract_addresses_coingecko    # JSON parsing & flattening
└── raw_chain_contract_addresses_seed         # Seed passthrough

BRONZE Layer (Incremental)
├── bronze_chain_contract_addresses_coingecko # Chain mapping, Stellar normalization
└── bronze_chain_contract_addresses_seed       # Seed normalization

SILVER Layer (Incremental)
└── silver_chain_contract_addresses_map        # Union & deduplication

GOLD Layer (View)
└── dim_chain_contract_addresses              # Final unified mapping
```

**Database Routing:**
- RAW → `RAW.COINGECKO_TOKEN_CONTRACTS.*`
- BRONZE → `BRONZE.COINGECKO_TOKEN_CONTRACTS.*`
- SILVER → `SILVER.COINGECKO_TOKEN_CONTRACTS.*`
- GOLD → `GOLD.COINGECKO_TOKEN_CONTRACTS.dim_chain_contract_addresses`

## Model Configurations

### RAW Layer

**`raw_chain_contract_addresses_coingecko`**
- `materialized`: `incremental`
- `database`: `RAW`
- `schema`: `COINGECKO_TOKEN_CONTRACTS`
- `unique_key`: `["coingecko_token_id", "chain_raw", "contract_address", "extraction_date"]`
- `incremental_strategy`: `merge`
- `cluster_by`: `["extraction_date"]`
- `snowflake_warehouse`: `NEXT_GEN_XL`
- **Clustering rationale**: Optimizes for incremental filter (`extraction_date > max`) and bronze layer queries that filter to `extraction_date = max(extraction_date)`. Single-key clustering is optimal since bronze always processes the latest single extraction_date.

**`raw_chain_contract_addresses_seed`**
- `materialized`: `view`
- `database`: `RAW`
- `schema`: `COINGECKO_TOKEN_CONTRACTS`

### BRONZE Layer

**`bronze_chain_contract_addresses_coingecko`**
- `materialized`: `incremental`
- `database`: `BRONZE`
- `schema`: `COINGECKO_TOKEN_CONTRACTS`
- `unique_key`: `["coingecko_token_id", "chain", "contract_address"]`
- `incremental_strategy`: `merge`
- `snowflake_warehouse`: `NEXT_GEN_XL`

**`bronze_chain_contract_addresses_seed`**
- `materialized`: `incremental`
- `database`: `BRONZE`
- `schema`: `COINGECKO_TOKEN_CONTRACTS`
- `unique_key`: `["coingecko_token_id", "chain", "contract_address"]`
- `incremental_strategy`: `merge`
- `snowflake_warehouse`: `NEXT_GEN_XL`

### SILVER Layer

**`silver_chain_contract_addresses_map`**
- `materialized`: `incremental`
- `database`: `SILVER`
- `schema`: `COINGECKO_TOKEN_CONTRACTS`
- `unique_key`: `["coingecko_token_id", "chain", "contract_address"]`
- `incremental_strategy`: `merge`
- `snowflake_warehouse`: `NEXT_GEN_XL`

### GOLD Layer

**`dim_chain_contract_addresses`**
- `materialized`: `view`
- `database`: `GOLD`
- `schema`: `COINGECKO_TOKEN_CONTRACTS`

---

## Layer Responsibilities

### RAW Layer
**Purpose:** Lightweight data extraction, no business logic

- **`raw_chain_contract_addresses_coingecko`**
  - Parses JSON from `raw_coingecko_token_metadata`
  - Flattens `detail_platforms` into rows (one per token/chain combination)
  - Extracts: `coingecko_token_id`, `symbol`, `chain_raw`, `contract_address`, `decimals`
  - Filters invalid rows (missing chain, address, or decimals)
  - No transformations - just JSON parsing and flattening
  - **⚠️ Protected from full refresh**: Uses `full_refresh=var("allow_full_refresh_dimensions", false)` in config to prevent accidental full refresh during testing. The CoinGecko upstream would be the rate-limiting step. To allow full refresh, use `--vars '{"allow_full_refresh_dimensions": true}'` or exclude with `--exclude "tag:protect_from_full_refresh"`.

- **`raw_chain_contract_addresses_seed`**
  - Pass-through view over `dim_chain_contract_addresses_seed` CSV
  - Explicitly lists columns to prevent schema drift
  - No transformations

### BRONZE Layer
**Purpose:** Provider-specific business logic and normalization

- **`bronze_chain_contract_addresses_coingecko`**
  - **Chain name mapping:** CoinGecko chain names → internal names (e.g., `binance-smart-chain` → `bsc`)
  - **Stellar address normalization:** Handles 3 format variants → `symbol-issuer`
  - **Stellar decimals adjustment:** Forces Stellar tokens to 7 decimals
  - **Address lowercasing:** All addresses lowercased for join optimization
  - Incremental table keyed on `(coingecko_token_id, chain, contract_address)`
  - Preserves all historical mappings

- **`bronze_chain_contract_addresses_seed`**
  - Normalizes seed data (same schema as coingecko bronze)
  - Applies same Stellar normalization and address lowercasing
  - Incremental table keyed on `(coingecko_token_id, chain, contract_address)`

### SILVER Layer
**Purpose:** Unification and deduplication

- **`silver_chain_contract_addresses_map`**
  - Combines metadata and seed sources via `UNION ALL`
  - Deduplicates: When multiple rows exist for same `(chain, contract_address)`, keeps the one with lower priority
    - Priority 1: CoinGecko metadata (higher priority)
    - Priority 2: Seed file (lower priority, can override metadata)
  - Incremental table keyed on `(coingecko_token_id, chain, contract_address)`
  - Adds `source_system` and `ingested_at` metadata

### GOLD Layer
**Purpose:** Final presentation layer

- **`dim_chain_contract_addresses`**
  - Lightweight view over silver layer
  - Always current (no materialization delay)
  - Used by `dim_coingecko_prices` to join prices to `(chain, contract_address)`
  - Final schema: `coingecko_token_id`, `chain`, `contract_address`, `json`, `symbol`, `decimals`, `source_system`, `ingested_at`

---

## Legacy vs NextGen Comparison

### What We Replaced

**Legacy:** `models/staging/coingecko/dim_coingecko_token_map.sql`
- Single view (~78 lines)
- All logic in one place: JSON parsing, chain mapping, Stellar normalization, union, deduplication
- No history preservation (view only)
- No incremental processing

**NextGen:** Modular layered flow
- Separated concerns across 4 layers
- Incremental processing in Bronze and Silver (preserves history)
- Explicit database/schema routing
- Added metadata columns (`source_system`, `ingested_at`)

### Conceptual Steps Mapping

| Legacy Step | NextGen Location | Status |
|------------|------------------|--------|
| JSON parsing & flattening | `raw_chain_contract_addresses_coingecko` | ✅ Extracted to RAW |
| Chain name mapping | `bronze_chain_contract_addresses_coingecko` | ✅ Moved to BRONZE |
| Stellar normalization | `bronze_chain_contract_addresses_*` | ✅ Moved to BRONZE |
| Seed union | `silver_chain_contract_addresses_map` | ✅ Clean UNION ALL in SILVER |
| Deduplication | `silver_chain_contract_addresses_map` | ✅ Same logic, in SILVER |

### Output Schema Comparison

**Legacy:**
```sql
coingecko_token_id
chain
contract_address  -- lowercased
json
symbol
decimals
```

**NextGen:**
```sql
coingecko_token_id
chain
contract_address  -- lowercased, Stellar normalized
json              -- VARIANT (explicit type)
symbol
decimals          -- Stellar = 7 (adjusted)
source_system     -- NEW: 'raw_coingecko_token_metadata' or 'dim_chain_contract_addresses_seed'
ingested_at       -- NEW: timestamp for lineage
```

**Key Differences:**
- ✅ Same core columns and logic
- ✅ Added `source_system` and `ingested_at` for data lineage
- ✅ Explicit VARIANT type for `json` column (prevents UNION ALL type mismatches)
- ✅ Same normalization logic (Stellar, address lowercasing)

---

## Key Improvements

1. **Separation of Concerns**
   - RAW: Data extraction only (JSON parsing, flattening)
   - BRONZE: Provider-specific business logic (chain mapping, Stellar normalization)
   - SILVER: Unification and deduplication
   - GOLD: Final presentation

2. **Incremental Processing**
   - Bronze and Silver are incremental tables (preserve all historical changes)
   - Gold is a view (always current, no materialization delay)
   - Enables point-in-time queries and change tracking

3. **Address Normalization**
   - All addresses lowercased in Bronze (optimizes joins downstream)
   - Stellar normalization in Bronze (provider-specific logic stays in Bronze)

4. **Type Safety**
   - Explicit VARIANT casting for `json` column in seed bronze model
   - Prevents UNION ALL type mismatches between metadata and seed sources

5. **Database/Schema Routing**
   - Explicit routing to `RAW.COINGECKO_TOKEN_CONTRACTS`, `BRONZE.COINGECKO_TOKEN_CONTRACTS`, `SILVER.COINGECKO_TOKEN_CONTRACTS`, `GOLD.COINGECKO_TOKEN_CONTRACTS`
   - Prevents fallback to default profile schema

---

## Workflow

### Daily Operations

1. CoinGecko metadata arrives in landing zone (`LANDING_DATABASE.PROD_LANDING.raw_coingecko_token_metadata`)
2. Update `seeds/dim_chain_contract_addresses_seed.csv` if needed (manually added contract addresses)
3. Run `dbt seed --select dim_chain_contract_addresses_seed` (if seed changed)
4. Run `dbt run --select dim_chain_contract_addresses` (builds raw → bronze → silver → gold)

### Initial Setup / Full Rebuild

```bash
cd nextgen_dbt
source ../venv/bin/activate
DBT_PROFILES_DIR=.. dbt seed --select dim_chain_contract_addresses_seed
# Note: RAW layer is protected from full refresh - use allow_full_refresh_dimensions variable
DBT_PROFILES_DIR=.. dbt run --full-refresh --select dim_chain_contract_addresses --vars '{"allow_full_refresh_dimensions": true}'
DBT_PROFILES_DIR=.. dbt test --select dim_chain_contract_addresses
```

**⚠️ RAW Layer Protection:**
The RAW layer model (`raw_chain_contract_addresses_coingecko`) is protected from accidental full refresh to prevent expensive JSON parsing operations (14GB of JSON). The CoinGecko upstream would be the rate-limiting step.

**How Protection Works:**
The protected RAW model uses `full_refresh=var("allow_full_refresh_dimensions", false)` in its config. This prevents dbt from dropping the table when `--full-refresh` is used, unless you explicitly set the variable to `true`. The `incremental_strategy="merge"` and `unique_key` handle data deduplication correctly.

**To allow full refresh of RAW model (explicit override):**
```bash
# Explicitly allow full refresh with variable
dbt run --select "dimensions.coingecko_token_contracts.raw.*" --full-refresh --vars '{"allow_full_refresh_dimensions": true}'
```

**To exclude RAW model from full refresh (recommended for testing):**
```bash
# Full refresh core.* but exclude protected RAW models
dbt run --select "core.*+" --exclude "tag:protect_from_full_refresh" --full-refresh
```

**Normal incremental runs (no protection needed):**
```bash
# Incremental runs work normally - no variable needed
dbt run --select "dimensions.coingecko_token_contracts.*"
```

**Note:** When `--full-refresh` is used without `allow_full_refresh_dimensions=true`, the protected model will run incrementally (table is not dropped). This prevents expensive JSON parsing while still allowing the pipeline to run successfully.

### Selecting Specific Layers

dbt uses **dot notation** (not slashes) for selectors. Use the following patterns:

```bash
# Run all layers (raw → bronze → silver → gold)
dbt run --select "dimensions.coingecko_token_contracts.*"

# Run only RAW layer
dbt run --select "dimensions.coingecko_token_contracts.raw.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_contracts/raw"

# Run only BRONZE layer
dbt run --select "dimensions.coingecko_token_contracts.bronze.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_contracts/bronze"

# Run only SILVER layer
dbt run --select "dimensions.coingecko_token_contracts.silver.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_contracts/silver"

# Run only GOLD layer
dbt run --select "dimensions.coingecko_token_contracts.gold.*"
# Alternative: dbt run --select "path:dimensions/coingecko_token_contracts/gold"

# Run specific model by name
dbt run --select "raw_chain_contract_addresses_coingecko"
dbt run --select "dim_chain_contract_addresses"

# Run with dependencies (upstream models)
dbt run --select "dimensions.coingecko_token_contracts.gold.*+"  # + includes dependencies

# Run with dependents (downstream models)
dbt run --select "dimensions.coingecko_token_contracts.raw.*+"  # + includes dependents
```

**Common patterns:**
- `"dimensions.coingecko_token_contracts.*"` - All layers (dot notation)
- `"path:dimensions/coingecko_token_contracts/raw"` - RAW layer only (path selector)
- `"dim_chain_contract_addresses"` - Final Gold table (model name)

### Key Points

- Bronze captures all contract address mappings from both sources
- Applies Stellar normalization, address lowercasing, and decimals adjustment
- Incremental merges on `(coingecko_token_id, chain, contract_address)`
- Silver combines metadata and seed sources, then deduplicates (priority-based)
- Gold is a lightweight view for maximum freshness
- Seed file takes priority 2 (lower than metadata priority 1) for deduplication

---

## Chain Name Mapping

**Current Implementation:** Hardcoded CASE statement in Bronze layer

CoinGecko uses different chain names than our internal naming. Bronze layer maps:
- `binance-smart-chain` → `bsc`
- `arbitrum-one` → `arbitrum`
- `optimistic-ethereum` → `optimism`
- `polygon-pos` → `polygon`
- `sei-v2` → `sei`
- `world-chain` → `worldchain`
- `plume-network` → `plume`
- Others: pass through as-is

**Future Roadmap:** Replace hardcoded CASE with `dim_chains` dimension lookup (see Roadmap section below)

---

## Stellar Address Normalization

**Handled in Bronze layer** (provider-specific business logic)

Stellar tokens have 3 address format variants that are normalized to `symbol-issuer`:

1. **`symbol:issuer`** → `symbol-issuer` (replace `:` with `-`)
2. **`symbol-issuer`** → `symbol-issuer` (already correct)
3. **`issuer`** (no symbol) → `symbol-issuer` (prepend symbol)

**Decimals:** Stellar tokens always use 7 decimals (regardless of what CoinGecko reports). This adjustment is applied in Bronze for CoinGecko metadata. The seed file already has correct decimals (7 for Stellar).

**Address Lowercasing:** All contract addresses are lowercased in Bronze for join optimization.

---

## Future Roadmap

### Chain Name Mapping via `dim_chains`

**Current Problem:**
- Hardcoded CASE statement requires code changes to add new chains
- Chain mapping logic is scattered across models
- No single source of truth for chain metadata

**Proposed Solution:**
Create a `dim_chains` dimension table with:
- `chain_id` (internal unique ID)
- `chain_name` (internal name: 'ethereum', 'bsc', 'arbitrum')
- `chain_symbol` ('ETH', 'BNB', 'ARB')
- `coingecko_chain_name` (CoinGecko's name: 'binance-smart-chain', 'arbitrum-one')
- `defillama_chain_name` (DefiLlama's name)
- `vm_type` ('evm', 'movevm', 'hypercore', etc.)

**Benefits:**
- Centralized mapping: All chain name mappings in one place
- Easy to extend: Add new chains by inserting rows, not code changes
- Single source of truth: Chain metadata in one dimension
- Reusable: Other models can join to `dim_chains` for chain standardization

**Implementation Plan:**
1. Create `dim_chains` dimension (RAW → BRONZE → SILVER → GOLD)
2. Update `bronze_chain_contract_addresses_coingecko.sql` to join to `dim_chains`:
   ```sql
   left join {{ ref("gold_chains_metadata") }} dc
       on dc.coingecko_chain_name = r.chain_raw
   select coalesce(dc.chain_name, r.chain_raw) as chain  -- Fallback to raw if not found
   ```
3. Update other models that do chain mapping to use `dim_chains`

**Status:** TODO - Awaiting `dim_chains` dimension creation

---

## Usage

### Downstream Dependencies

- **`dim_coingecko_prices`**: Joins to `dim_chain_contract_addresses` to add `(chain, contract_address)` metadata to pricing data
- **Processed layer models**: Use `dim_chain_contract_addresses` for contract address lookups

### Query Examples

**Find all contract addresses for a token:**
```sql
select chain, contract_address, symbol, decimals
from GOLD.COINGECKO_TOKEN_CONTRACTS.dim_chain_contract_addresses
where coingecko_token_id = 'tether'
order by chain
```

**Find contract address for specific chain:**
```sql
select contract_address, symbol, decimals
from GOLD.COINGECKO_TOKEN_CONTRACTS.dim_chain_contract_addresses
where coingecko_token_id = 'tether'
  and chain = 'ethereum'
```

---

## Dependencies & Migration

### Legacy Dependencies

The following components currently reference `dim_coingecko_token_map` and should be migrated to `dim_chain_contract_addresses`:

#### **Pricing Macros** (High Priority)

These are the most critical dependencies as they power pricing lookups across the system:

1. **`get_multiple_coingecko_price_with_latest(chain)`**
   - **Location:** `macros/coingecko/get_coingecko_price_with_latest.sql`
   - **Usage:** Joins `fact_coingecko_token_date_adjusted_gold` and `fact_coingecko_token_realtime_data` to `dim_coingecko_token_map` to get `(contract_address, decimals, symbol)` for a specific chain
   - **Migration:** Replace `{{ ref('dim_coingecko_token_map')}}` with `{{ ref('coingecko_contract_metadata')}}`
   - **Join condition:** `on coingecko_id = coingecko_token_id` (same in new table)

2. **`get_coingecko_prices_on_chains(chains)`**
   - **Location:** `macros/coingecko/get_coingecko_price_with_latest.sql`
   - **Usage:** Similar to above but for multiple chains
   - **Migration:** Same as above

3. **`get_daily_token_prices_for_chain(chain)`**
   - **Location:** `macros/pricing/get_daily_token_prices_for_chain.sql`
   - **Usage:** Aggregates CoinGecko and Dune prices, uses `dim_coingecko_token_map` for CoinGecko portion
   - **Migration:** Replace `{{ ref('dim_coingecko_token_map')}}` with `{{ ref('coingecko_contract_metadata')}}`

4. **`get_daily_token_prices_for_multiple_chains(chains)`**
   - **Location:** `macros/pricing/get_daily_token_prices_for_multiple_chains.sql`
   - **Usage:** Same as above but for multiple chains
   - **Migration:** Replace `{{ ref('dim_coingecko_token_map')}}` with `{{ ref('coingecko_contract_metadata')}}`

**Note:** `get_coingecko_price_with_latest(coingecko_id)` does NOT use `dim_coingecko_token_map` - it works directly with `coingecko_id`, so no migration needed.

#### **Bridge & Transfer Models**

- `models/staging/standard_8d737a18/fact_*_transfers_standard_8d737a18.sql` (plasma, kaia, hyperevm, celo)
- `macros/bridge/stargate_asset_map.sql`
- `macros/bridge/get_decoded_l1_superchain_bridge_events.sql`
- `models/staging/stargate/fact_stargate_v2_*_treasury_balance.sql` (multiple chains)

#### **Protocol-Specific Models**

- **Morpho:** Multiple event macros (`morpho_event_*.sql`) join to `dim_coingecko_token_map` for token metadata
- **Aave:** `models/projects/aave/core/ez_aave_metrics_by_token.sql`
- **Stargate:** `models/projects/stargate/core/ez_stargate_metrics_by_token.sql`
- **Pendle:** `models/staging/pendle/boros/fact_pendle_boros_arbitrum_market_hub_balance.sql`

#### **Address Balance Macros**

- `macros/address_balances/forward_filled_token_balances.sql`
- `macros/address_balances/forward_filled_balances_for_contract.sql`
- `macros/address_balances/forward_filled_balance_for_address.sql`
- `macros/address_balances/forward_filled_address_balances.sql`

### Migration Pattern

**Before:**
```sql
inner join {{ ref('dim_coingecko_token_map')}}
    on coingecko_id = coingecko_token_id
```

**After:**
```sql
inner join {{ ref('coingecko_contract_metadata')}}
    on coingecko_id = coingecko_token_id
```

**Note:** The join condition remains the same (`coingecko_id = coingecko_token_id`), and the schema is compatible (same core columns). The new table is in `GOLD.COINGECKO_TOKEN_CONTRACTS` instead of `pc_dbt_db.prod`, but dbt's `ref()` handles this automatically.

### Migration Status

- ✅ New implementation complete and tested
- ✅ `dim_coingecko_prices` (nextgen) already uses `dim_chain_contract_addresses`
- ⏳ Legacy pricing macros need migration (high priority)
- ⏳ Bridge/transfer models need migration
- ⏳ Protocol-specific models need migration
- ⏳ Address balance macros need migration
- ⏳ Legacy table `pc_dbt_db.prod.dim_coingecko_token_map` still exists (for backward compatibility)
- ⏳ Legacy table can be deprecated once all references migrated

### Breaking Changes

- **Table name:** `dim_coingecko_token_map` → `dim_chain_contract_addresses`
- **Database/schema:** `pc_dbt_db.prod.*` → `GOLD.COINGECKO_TOKEN_CONTRACTS.*` (handled by dbt `ref()`)
- **Added columns:** `source_system`, `ingested_at` (can be ignored in SELECT if not needed)
- **Schema compatibility:** Same core columns (`coingecko_token_id`, `chain`, `contract_address`, `json`, `symbol`, `decimals`)

---

## Files Structure

```
dim_chain_contract_addresses/
├── raw/
│   ├── dim_chain_contract_addresses_sources.yml
│   ├── raw_chain_contract_addresses_coingecko.sql
│   └── raw_chain_contract_addresses_seed.sql
├── bronze/
│   ├── bronze_chain_contract_addresses_coingecko.sql
│   └── bronze_chain_contract_addresses_seed.sql
├── silver/
│   └── silver_chain_contract_addresses_map.sql
├── gold/
│   └── dim_chain_contract_addresses.sql
├── seeds/
│   └── dim_chain_contract_addresses_seed.csv
└── README.md (this file)
```
