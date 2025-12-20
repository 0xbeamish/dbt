# Ethereum NextGen Migration Plan

**Status:** Planning  
**Started:** 2025-12-05  
**Target Completion:** TBD

---

## Overview

Migrate Ethereum from legacy `models/staging/ethereum/` to the nextgen RAW → BRONZE → SILVER → GOLD structure documented in `agents/nextgen_unification_layer/UNIFICATION_LAYER_NEXTGEN_GUIDE.md`.

**Database/Schema Organization:**
- **RAW.ETHEREUM** – Views over Flipside sources
- **BRONZE.ETHEREUM** – Normalized, provider-specific transformations
- **SILVER.ETHEREUM** – VM-agnostic standardized fact tables
- **GOLD.ETHEREUM** – Business logic applied (stablecoin filters, DEX parsing, etc.)
- **GOLD.UNIFIED** – Cross-chain EVM union tables (reads from GOLD.ETHEREUM, GOLD.BASE, etc.)
- **GOLD.DIMENSIONS** – Global dimensions (applications, assets, addresses, events)
- **OUTPUT** – Separate database for aggregations/metrics (not in Phase 1 scope)
- **CUSTOMERS** – Separate database for client-specific views (not in Phase 1 scope)

**Key Principles:**
- All work is **additive** - no changes to legacy models
- Follow the layering pattern established in `dim_applications`
- Ethereum is the first EVM chain; establish reusable patterns for Base, Arbitrum, Optimism, etc.
- Focus on core unification layer tables only (not all 65+ models in staging/ethereum)
- **GOLD.UNIFIED is the primary consumption layer** for cross-chain queries
- **Complete isolation:** NO references to legacy project macros or models

**Macro Migration (Critical First Step):**
- ✅ **Copy all required macros** from main project to `nextgen_dbt/macros/`
- ✅ Macros to migrate: `clean_flipside_evm_events`, `decode_artemis_events`, `token_transfer_events`, `evm_address_balances`, `evm_address_credits`, `evm_address_debits`, `transfers`, and all dependencies
- ✅ Organize by layer: `macros/bronze/`, `macros/silver/`, `macros/gold/`, `macros/utils/`
- ✅ Can refactor/improve during migration (no backward compatibility constraints)
- ❌ **DO NOT reference macros from main project** (maintains isolation)

**Performance Optimizations (Built-in from Day 1):**
- **Address normalization in Bronze:** All address columns lowercased to enable fast joins
- **Row hashing in Bronze:** MD5 hash of row contents for efficient incremental processing (carry forward to Silver)
- See detailed review: `agents/reviews/optimization_strategies_address_normalization_row_hashing.md`

---

## Scope: Core Unification Tables

### Phase 1: Core Unification Layer (In Scope)

**Primary Goal:** Establish RAW → BRONZE → SILVER → GOLD → UNIFIED pattern for core blockchain data

#### Fact Tables (REQUIRED for unification layer)
1. `fact_ethereum_events` – standardized logs from Flipside (SILVER)
2. `fact_ethereum_decoded_events` – enriched with `dim_events_silver` (SILVER)
3. `fact_ethereum_token_transfers` – ERC20 transfers with pricing (SILVER)
4. `fact_ethereum_native_token_transfers` – ETH transfers from traces (SILVER)
5. `fact_ethereum_transfers` – union of token + native (SILVER)
6. `fact_ethereum_address_credits` – inflows per address (SILVER)
7. `fact_ethereum_address_debits` – outflows per address (SILVER)
8. `fact_ethereum_address_balances` – windowed balances over time (SILVER)
9. `fact_ethereum_transactions` – enriched transaction data (SILVER)
10. `fact_ethereum_blocks` – block metadata (SILVER)

#### Supporting Tables (REQUIRED as dependencies)
- `dim_ethereum_contract_addresses` – contract discovery (BRONZE or SILVER)
  - **Rationale:** Needed for `token_transfers` macro (contract metadata lookup)
- `dim_coingecko_tokens` – pricing metadata (if not already migrated in dimensions)
  - **Rationale:** Needed for `token_transfers` pricing
- `dim_builder_contracts_tagged` – block builder labels (if not already migrated)
  - **Rationale:** Needed for `fact_ethereum_blocks` enrichment

**Note:** Supporting dimension tables should be kept at **BRONZE or early SILVER** (no need for full SCD2 unless they change frequently). If they're static reference data, BRONZE is sufficient.

#### Gold Layer (Production-Grade Standardized Tables)
- `fact_ethereum_events` – final production-ready events (if silver needs more enrichment)
- `fact_ethereum_token_transfers` – fully enriched with final pricing/metadata
- `fact_ethereum_address_balances` – production-ready with final validations
- `fact_ethereum_transactions` – fully enriched transactions
- `fact_ethereum_blocks` – fully enriched blocks

**Note:** Gold tables are production-grade standardized tables with consistent schemas across all chains. Business logic (stablecoin filtering, DEX parsing, etc.) belongs in OUTPUT layer.

---

### ROADMAP: Future Migrations (Out of Scope for Phase 1)

**Phase 2: Ethereum-Specific Analytics**
- ETF flows (`fact_ethereum_etf_flows`, `fact_ethereum_etf_addresses`)
- Staking metrics (`fact_ethereum_amount_staked_silver`, `fact_ethereum_beacon_chain_*`)
- DA metrics (`fact_ethereum_da_metrics`)
- P2P transfer analysis (`fact_ethereum_p2p_*`)
- Rolling active addresses (`fact_ethereum_rolling_active_addresses`)
- NFT trading volume (`fact_ethereum_nft_trading_volume`)

**Placement:** These belong in **OUTPUT layer** (aggregations/metrics) or as **Ethereum-specific GOLD tables** (not part of standard unification contract)

**Phase 3: Advanced Dimensions**
- Wallet analysis (`dim_ethereum_wallet_v2`, `dim_ethereum_wallets_*`)
- Sybil detection (`dim_ethereum_sybil_address`)
- Bot identification (`dim_ethereum_bots`)
- Contract labeling (beyond basic addresses)

**Placement:** These are **OUTPUT or CUSTOMERS layer** (analytics-specific, not core unification)

**Phase 4: Specialized Models**
- Foundation balances (`fact_ethereum_foundation_balance`)
- Genesis transactions (`fact_ethereum_genesis_transactions`)
- First funding analysis (`fact_ethereum_first_funding`)
- Wallet funding chains (`fact_ethereum_wallet_seeder_funding_recipients`)

**Placement:** These are **OUTPUT layer** (specific use cases, not general-purpose)

**Key Principle:** If a model is needed for **targeted reporting** (not consumed by other chains' standard flows), it belongs in **OUTPUT or as chain-specific GOLD**, not in the core unification layer.

---

## Project Structure

```
nextgen_dbt/
  models/
    chains/
      ethereum/
        raw/                                    # → RAW.ETHEREUM (views)
          ethereum_sources.yml
          raw_ethereum_event_logs.sql
          raw_ethereum_transactions.sql
          raw_ethereum_traces.sql
          raw_ethereum_blocks.sql
        bronze/                                 # → BRONZE.ETHEREUM (incremental tables)
          bronze_ethereum_events.sql
          bronze_ethereum_transactions.sql
          bronze_ethereum_traces.sql
          bronze_ethereum_blocks.sql
          # Supporting dimensions (static reference data)
          dim_ethereum_contract_addresses.sql
          dim_ethereum_builder_tags.sql
        silver/                                 # → SILVER.ETHEREUM (incremental tables)
          fact_ethereum_events.sql
          fact_ethereum_decoded_events.sql
          fact_ethereum_token_transfers.sql
          fact_ethereum_native_token_transfers.sql
          fact_ethereum_transfers.sql
          fact_ethereum_address_credits.sql
          fact_ethereum_address_debits.sql
          fact_ethereum_address_balances.sql
          fact_ethereum_transactions.sql
          fact_ethereum_blocks.sql
          tests.yml
        gold/                                   # → GOLD.ETHEREUM (incremental tables)
          fact_ethereum_events.sql
          fact_ethereum_token_transfers.sql
          fact_ethereum_address_balances.sql
          fact_ethereum_transactions.sql
          fact_ethereum_blocks.sql
          tests.yml
    
    unified/                                    # → GOLD.UNIFIED (incremental recommended)
      fact_evm_events.sql
      fact_evm_decoded_events.sql
      fact_evm_token_transfers.sql
      fact_evm_transfers.sql
      fact_evm_address_balances.sql
      fact_evm_transactions.sql
      fact_evm_blocks.sql
      README.md
    
    outputs/                                    # → OUTPUT.* (ROADMAP: Phase 2+)
      ethereum/
        stablecoin_transfers.sql            # Filter gold transfers to stablecoins
        dex_swaps.sql                       # Parse gold decoded events for DEX
        bridge_flows.sql                    # Parse gold decoded events for bridges
        daily_active_addresses.sql          # Aggregate gold transactions
        # ... other Ethereum-specific metrics (ETF, staking, P2P, etc.)
      stablecoins/
        supply_by_issuer.sql                # Cross-chain from GOLD.UNIFIED
        flows_by_chain.sql                  # Cross-chain stablecoin analysis
```

**Notes:** 
- `models/unified/` creates tables in `GOLD.UNIFIED` schema, NOT a separate UNIFIED database
- Supporting dimensions (contracts, builders) stay in BRONZE if they're static reference data
- **Business logic (stablecoin, DEX, bridge)** belongs in OUTPUT layer, NOT Gold
- **Gold contains only production-grade standardized tables** with schemas consistent across all chains
- Ethereum-specific analytics (ETF, staking, etc.) belong in OUTPUT layer (Phase 2+)

---

## Phase 0: Macro Migration (PREREQUISITE)

**Goal:** Copy all required macros to nextgen_dbt project (complete isolation)

### Required Macros

**Bronze layer macros:**
- `clean_flipside_evm_events` – normalizes Flipside event logs
- `clean_flipside_evm_native_token_transfers` – normalizes Flipside traces/transactions for native transfers
- `clean_dune_evm_events` (if needed for multi-provider)
- `clean_goldsky_evm_events` (if needed for multi-provider)

**Silver layer macros:**
- `decode_artemis_events` – enriches events with `dim_events` and decoding UDFs
- `token_transfer_events` – filters/enriches ERC20 transfers from decoded events
- `evm_address_credits` – converts transfers to credit records
- `evm_address_debits` – converts transfers to debit records
- `evm_address_balances` – windows credits/debits into balances
- `transfers` – unions token + native transfers

**Utility macros:**
- `get_coingecko_price_with_latest` – pricing lookups
- `get_multiple_coingecko_price_with_latest` – batch pricing
- `distinct_contract_addresses` – contract discovery
- `dbt_utils.generate_surrogate_key` – surrogate key generation
- Any other helpers referenced by above macros

### Tasks

1. **Create macro folder structure**
   ```
   nextgen_dbt/macros/
     bronze/
       clean_flipside_evm_events.sql
       clean_flipside_evm_native_token_transfers.sql
     silver/
       decode_artemis_events.sql
       token_transfer_events.sql
       evm_address_balances.sql
       evm_address_credits.sql
       evm_address_debits.sql
       transfers.sql
     utils/
       pricing.sql
       contract_discovery.sql
   ```

2. **Copy macros from main project**
   - Source: `/Users/chris/Projects/dbt/macros/`
   - Destination: `nextgen_dbt/macros/`
   - Preserve logic, can refactor structure

3. **Update macro references**
   - Ensure macros reference nextgen models (not legacy)
   - Update any hardcoded database/schema references
   - Test macro compilation

4. **Document macro dependencies**
   - Create `nextgen_dbt/macros/README.md`
   - List all macros with purpose and dependencies
   - Document which layer each macro belongs to

**Validation:**
- Run `dbt compile` to verify macros compile without errors
- Check for any references to legacy project
- Verify all macro dependencies are present

**Estimated Time:** 4-6 hours

---

## Phase 1: RAW Layer Setup

**Goal:** Expose sources without transformation (views only, avoid data proliferation)

### Layer Responsibilities

RAW is the **pass-through exposure layer**:
- **ONLY unpacking allowed:** `parquet_raw` calls, JSON flattening
- **NO transformations:** No renames, no CASE statements, no filters
- **NO data duplication:** Views only (not tables)
- **Preserve source as-is:** Audit trail of what arrived from providers

### Tasks

1. **Create folder structure**
   - `nextgen_dbt/models/chains/ethereum/raw/`
   - `nextgen_dbt/models/chains/ethereum/bronze/`
   - `nextgen_dbt/models/chains/ethereum/silver/`
   - `nextgen_dbt/models/chains/ethereum/gold/`

2. **Define sources** (`ethereum_sources.yml`)
   ```yaml
   version: 2
   sources:
     - name: ETHEREUM_FLIPSIDE
       database: ethereum_flipside
       schema: core
       tables:
         - name: fact_event_logs
         - name: fact_transactions
         - name: fact_traces
         - name: fact_blocks
   ```

3. **Create RAW views** (pass-through only)
   - `raw_ethereum_event_logs.sql`:
     ```sql
     {{ config(materialized="view") }}
     SELECT * FROM {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
     -- If parquet: SELECT parquet_raw:field::type, ... FROM source
     ```
   - `raw_ethereum_transactions.sql` – pass-through view
   - `raw_ethereum_traces.sql` – pass-through view
   - `raw_ethereum_blocks.sql` – pass-through view
   
   **Note:** If sources are already normalized tables (Flipside Core tables), just SELECT *. If sources are parquet/JSON, unpack columns but don't rename or transform.

4. **Update `dbt_project.yml`**
   ```yaml
   models:
     artemis_nextgen:
       chains:
         ethereum:
           raw:
             +database: RAW
             +schema: ETHEREUM
             +materialized: view
           bronze:
             +database: BRONZE
             +schema: ETHEREUM
             +materialized: incremental
           silver:
             +database: SILVER
             +schema: ETHEREUM
             +materialized: incremental
           gold:
             +database: GOLD
             +schema: ETHEREUM
             +materialized: incremental
   ```

**Validation:**
- Run `dbt run --select path:models/chains/ethereum/raw`
- Verify views exist in `RAW.ETHEREUM`
- Spot-check row counts match source

---

## Phase 2: BRONZE Layer

**Goal:** Normalize and standardize (1:1 with inputs)

### Layer Responsibilities

Bronze is the **normalization and standardization layer**:
- **Column renames:** `tx_hash` → `transaction_hash`, `from` → `from_address`
- **Schema standardization:** Ensure all chains emit same column names
- **Light transforms:** CASE statements for categoricals, date processing, string parsing
- **Provider-specific quirks:** Handle Flipside vs. Dune vs. Goldsky differences
- **Filter junk:** Remove test data, null records
- **Add metadata:** `source_system`, `source_rank`, `ingested_at`
- **1:1 with inputs:** Each raw source gets ONE bronze model (no unions yet)
- **Can include random file joins** if needed for enrichment

**What Bronze does NOT do:**
- ❌ Unions (that's Silver)
- ❌ Complex joins across multiple tables (that's Silver)
- ❌ Business logic like stablecoin filtering (that's Output)
- ❌ VM-agnostic standardization (that's Silver)

### Tasks

#### Core Bronze Tables

1. **`bronze_ethereum_events.sql`**
   ```sql
   {{ config(
       alias="bronze_ethereum_events",
       materialized="incremental",
       unique_key=["transaction_hash", "event_index"],
       incremental_strategy="merge",
       tags=["realtime"]
   ) }}

   with raw_events as (
       select * from {{ ref("raw_ethereum_event_logs") }}
   ),
   normalized as (
       select
           block_number,
           block_timestamp,
           tx_hash as transaction_hash,
           event_index,
           -- OPTIMIZATION: Normalize addresses to lowercase
           lower(contract_address) as contract_address,
           topic_0 as topic_zero,
           topics,
           data,
           topic_data,
           'flipside' as source_system,
           current_timestamp::timestamp_ntz as ingested_at
       from raw_events
       where tx_hash is not null
   ),
   with_hash as (
       select
           *,
           -- OPTIMIZATION: Add row hash for incremental efficiency
           md5(concat_ws('|',
               coalesce(block_number::varchar, ''),
               coalesce(transaction_hash, ''),
               coalesce(event_index::varchar, ''),
               coalesce(contract_address, ''),
               coalesce(topic_zero, ''),
               coalesce(topics::varchar, ''),
               coalesce(data, '')
               -- Exclude: ingested_at, source_system (metadata)
           )) as row_hash
       from normalized
   )
   
   select * from with_hash
   {% if is_incremental() %}
       where (transaction_hash, event_index, row_hash) not in (
           select transaction_hash, event_index, row_hash
           from {{ this }}
           where block_timestamp >= dateadd(day, -3, current_timestamp)
       )
   {% endif %}
   ```

2. **`bronze_ethereum_transactions.sql`**
   - Wrap `raw_ethereum_transactions` with basic filters
   - No enrichment (that's SILVER/GOLD)
   - Add `source_system`, `ingested_at`

3. **`bronze_ethereum_traces.sql`**
   - Similar pattern to transactions
   - Filter out failed traces if needed

4. **`bronze_ethereum_blocks.sql`**
   - Wrap raw blocks
   - Add metadata

#### Supporting Dimension Tables (BRONZE)

5. **`dim_ethereum_contract_addresses.sql`**
   - Call `distinct_contract_addresses('ethereum')` macro
   - **Why BRONZE?** Static reference data derived from events; no SCD2 needed
   - **Required by:** `token_transfer_events` macro (contract metadata lookup)

6. **`dim_ethereum_builder_tags.sql`**
   - Reference legacy `dim_builder_contracts_tagged` OR migrate simple version
   - **Why BRONZE?** Static mapping of builder addresses to names; infrequently updated
   - **Required by:** `fact_ethereum_blocks` (builder name enrichment)

**Note on Dimensions:** These supporting dimensions are **static reference data** (not changing frequently), so they don't need full SCD2 tracking. Keeping them in BRONZE is appropriate. If they start changing frequently, promote to SILVER with SCD2.

**Validation:**
- Run `dbt run --select path:models/chains/ethereum/bronze`
- Verify incremental behavior (add `--full-refresh` first run)
- Check row counts match RAW (minus any filtered junk)
- Verify dimensions are populated before SILVER runs
- Verify all addresses are lowercase (no mixed case)
- Verify row_hash is populated for all rows

---

## Developer Standards & Optimizations

### Required Optimizations (Apply to All Models)

#### 1. Address Normalization
**Rule:** ALL address columns MUST be lowercased in Bronze layer

**Columns to normalize:**
- `contract_address`
- `from_address`, `to_address`
- `miner`, `validator`, `builder`, `proposer`
- Any column used in joins with address dimensions

**Implementation:**
```sql
lower(contract_address) as contract_address,
lower(from_address) as from_address,
lower(to_address) as to_address
```

**Why:** Eliminates LOWER() in downstream joins, enabling 3-5x faster query performance through index usage.

#### 2. Row Hashing for Incrementals
**Rule:** ALL BRONZE incremental tables MUST include row_hash. Most SILVER tables just carry forward Bronze hash.

**Bronze hash formula (REQUIRED):**
```sql
-- In all Bronze incremental models:
md5(concat_ws('|',
    coalesce(key_column_1, ''),
    coalesce(attribute_column_1::varchar, ''),
    coalesce(attribute_column_2::varchar, '')
    -- Include: All content columns
    -- Exclude: Metadata (ingested_at, source_system, row_hash itself)
)) as row_hash
```

**Bronze incremental usage:**
```sql
{% if is_incremental() %}
    where (natural_key_1, natural_key_2, row_hash) not in (
        select natural_key_1, natural_key_2, row_hash 
        from {{ this }}
        where [recent data predicate]
    )
{% endif %}
```

**Silver pattern (DEFAULT - carry forward Bronze hash):**
```sql
-- Most Silver tables (90%):
with bronze_data as (
    select * from {{ ref("bronze_ethereum_events") }}
    {% if is_incremental() %}
        where row_hash not in (
            select source_row_hash from {{ this }}
            where block_timestamp >= dateadd(day, -3, current_timestamp)
        )
    {% endif %}
)
select
    *,
    bronze_data.row_hash as source_row_hash  -- ← carry forward, don't create new
from processed_data
left join bronze_data using (transaction_hash, event_index)
```

**Silver NEW hash (OPTIONAL - only for derived tables):**
- Only create new Silver row_hash for derived/aggregated tables (address_balances, daily summaries)
- Or when you need to detect enrichment changes (pricing, labels) independent of Bronze

**Why:** Skips unchanged rows in merges, reducing incremental run times 60-70%.

#### 3. Hash Standards (Critical for Consistency)
- ✅ Cast all columns to VARCHAR before concat_ws
- ✅ Coalesce NULLs to empty string (not 0 or other defaults)
- ✅ **Normalize addresses BEFORE hashing** (ensure lowercase in hash input)
- ✅ Exclude metadata columns (ingested_at, source_system, source_rank)
- ✅ Use consistent column ordering (same hash for same content)

**Bad example:**
```sql
-- ❌ DON'T DO THIS
md5(concat_ws('|', block_number, tx_hash, lower(address)))
-- Issues: 
-- - block_number not cast to varchar
-- - tx_hash might be NULL (not coalesced)
-- - address lowered in hash but not in table (inconsistent)
```

**Good example:**
```sql
-- ✅ DO THIS
select
    lower(address) as address,  -- normalize in table
    md5(concat_ws('|',
        coalesce(block_number::varchar, ''),
        coalesce(tx_hash, ''),
        coalesce(address, '')  -- already lowercased above
    )) as row_hash
```

### Quick Reference Table

| Optimization | Layer | Apply To | When | Estimated Impact |
|--------------|-------|----------|------|------------------|
| Address LOWER() | BRONZE | All address columns | REQUIRED | 3-5x join speedup |
| Row hash (create) | BRONZE | All incremental tables | REQUIRED | 60-70% incremental time reduction |
| Row hash (carry forward) | SILVER | Most tables (90%) | DEFAULT | Same benefit, no extra work |
| Row hash (create new) | SILVER | Derived/aggregated tables only | OPTIONAL (~10%) | 30-50% for derived table incrementals |
| Row hash | GOLD | Rarely needed | SKIP | Usually unnecessary |

**See full analysis:** `agents/reviews/optimization_strategies_address_normalization_row_hashing.md`

---

## Phase 3: SILVER Layer

**Goal:** Joins, unions, and VM-agnostic standardization

### Layer Responsibilities

Silver is the **unification and enrichment layer**:
- **Joins:** Combine bronze tables (events + transactions + traces)
- **Unions:** Combine multiple bronze sources if applicable (e.g., Flipside + Dune feeds)
- **VM-agnostic standardization:** Apply macros that work across all VMs (`decode_artemis_events`, `token_transfer_events`)
- **Enrichment:** Join to dimensions (`dim_events`, `dim_assets`, `dim_addresses`)
- **Derived tables:** Calculate address balances, aggregate transfers, decode events
- **Emit standardized schemas:** All chains follow same column names/types

**What Silver does NOT do:**
- ❌ Provider-specific quirks (that's Bronze)
- ❌ Final production enrichments (that's Gold)
- ❌ Business logic like filtering to stablecoins (that's Output)

**Decision:** Silver models:
- Reference BRONZE instead of raw sources
- Use standardized macros (`decode_artemis_events`, `token_transfer_events`, `evm_address_balances`)
- Ensure schema matches VM-agnostic contracts
- Update config for new database/schema routing

### Tasks

1. **`fact_ethereum_events.sql`**
   ```sql
   {{ config(
       alias="fact_ethereum_events",
       materialized="incremental",
       unique_key=["transaction_hash", "event_index"],
       tags=["realtime"],
       incremental_predicates = [
           "DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())"
       ]
   ) }}

   select
       block_number,
       block_timestamp,
       transaction_hash,
       transaction_index,
       event_index,
       contract_address,
       topic_zero,
       topics,
       data,
       topic_data,
       'ethereum' as chain,
       'evm' as vm_type
   from {{ ref("bronze_ethereum_events") }}
   ```

2. **`fact_ethereum_decoded_events.sql`**
   - Call `decode_artemis_events('ethereum')` on silver events (not bronze)
   - Reference `dim_events_silver` from main project (cross-project ref)
   - Add `chain`, `vm_type` columns

3. **`fact_ethereum_token_transfers.sql`**
   - Call `token_transfer_events('ethereum')` on decoded events
   - Ensure output matches transfer contract (from_address, to_address, asset_id, amount_native)

4. **`fact_ethereum_native_token_transfers.sql`**
   - Call `clean_flipside_evm_native_token_transfers('ethereum', 'ethereum')`
   - Reads from bronze traces/transactions/blocks

5. **`fact_ethereum_transfers.sql`**
   - Call `transfers('ethereum', '1')` (chain_agnostic_id from seed)
   - Union of token + native

6. **`fact_ethereum_address_credits.sql`**
   - Call `evm_address_credits('ethereum')`

7. **`fact_ethereum_address_debits.sql`**
   - Call `evm_address_debits('ethereum')`

8. **`fact_ethereum_address_balances.sql`**
   - Call `evm_address_balances('ethereum')`
   - Incremental with address_prefix predicate

9. **`fact_ethereum_transactions.sql`**
   - Read from bronze_ethereum_transactions
   - Join to dimensions (contracts, prices, balances)
   - Emit standardized transaction schema

10. **`fact_ethereum_blocks.sql`**
    - Read from bronze_ethereum_blocks
    - Join to builder tags
    - Emit standardized block schema

**Validation:**
- Run `dbt run --select path:models/chains/ethereum/silver`
- Compare row counts to legacy tables
- Spot-check key metrics (total transfer volume, address balance sums)

---

## Phase 4: GOLD Layer

**Goal:** Production-grade standardized tables ready for stacking into UNIFIED

### Layer Responsibilities

Gold is the **production-ready canonical layer**:
- **Final enrichments:** Add pricing, labels, categories from dimensions
- **Quality validation:** Apply constraints, check nulls, validate ranges
- **Schema consistency:** Ensure 100% identical schemas across all chains
- **Production-ready:** These are the canonical per-chain fact tables

**Key principle:** If Silver tables need more enrichment or validation to be production-ready, promote them to Gold. Otherwise, Gold can be thin selects from Silver.

### Tasks

1. **`fact_ethereum_events.sql`**
   - If silver events are production-ready, this can be a simple select
   - Otherwise, add final validations or enrichments
   - Ensure schema matches `fact_base_events`, `fact_arbitrum_events`, etc.

2. **`fact_ethereum_token_transfers.sql`**
   - Read from silver `fact_ethereum_token_transfers`
   - Join to `dim_assets` for final pricing/metadata
   - Validate: `amount_native > 0`, `contract_address is not null`
   - Ensure schema matches all other EVM chains

3. **`fact_ethereum_address_balances.sql`**
   - Read from silver `fact_ethereum_address_balances`
   - Apply final validations
   - Ensure schema matches all other EVM chains

4. **`fact_ethereum_transactions.sql`**
   - Read from silver `fact_ethereum_transactions`
   - Add final enrichments (pricing, labels)
   - Ensure schema matches all other EVM chains

5. **`fact_ethereum_blocks.sql`**
   - Read from silver `fact_ethereum_blocks`
   - Add final validations
   - Ensure schema matches all other EVM chains

**Note on Business Logic (Stablecoin/DEX/Bridge):**
- These do NOT belong in Gold layer
- They belong in OUTPUT layer (Phase 2)
- Gold is for **standardized core tables**, not **filtered/parsed subsets**
- Example: `OUTPUT.ETHEREUM.stablecoin_transfers` reads from `GOLD.ETHEREUM.fact_ethereum_token_transfers` and filters to stablecoins

**Validation:**
- Run `dbt run --select path:models/chains/ethereum/gold`
- Verify schemas match expected contracts
- Compare row counts to Silver (should be similar unless filtering applied)
- Verify all columns have proper types, nullability

---

## Phase 5: GOLD.UNIFIED Schema (Cross-Chain EVM Tables)

**Goal:** Create union tables in `GOLD.UNIFIED` schema that combine all EVM chains

**Location:** `nextgen_dbt/models/unified/` → materializes in `GOLD.UNIFIED` schema

### Tasks

1. **Update `dbt_project.yml`**
   ```yaml
   models:
     artemis_nextgen:
       unified:
         +database: GOLD
         +schema: UNIFIED
         +materialized: view  # Can switch to incremental later
   ```

2. **`fact_evm_events.sql`** (placeholder for now)
   ```sql
   {{ config(
       alias="fact_evm_events",
       materialized="view"
   ) }}

   -- Will union all EVM chains once we have 2+ migrated
   select 
       *,
       'ethereum' as chain
   from {{ ref("fact_ethereum_events") }}
   -- UNION ALL
   -- select *, 'base' as chain from {{ ref("fact_base_events") }}
   -- UNION ALL
   -- select *, 'arbitrum' as chain from {{ ref("fact_arbitrum_events") }}
   ```

3. **Repeat for other unified tables**
   - `fact_evm_decoded_events`
   - `fact_evm_token_transfers`
   - `fact_evm_transfers`
   - `fact_evm_address_balances`
   - `fact_evm_stablecoin_transfers`
   - `fact_evm_dex_swaps`

4. **Create README.md in `models/unified/`**
   - Document purpose: cross-chain queries without repeated UNION ALL
   - List all EVM chains included
   - Note: this is the primary consumption layer for cross-chain analytics

**Validation:**
- Run `dbt run --select path:models/unified`
- Verify tables exist in `GOLD.UNIFIED` schema
- Verify schema compatibility (all columns match across chains)
- Plan for adding Base/Arbitrum next

**Key Point:** GOLD.UNIFIED is where downstream consumers (Output, Customers) should read from for cross-chain EVM queries.

---

## Phase 6: Tests Migration

**Goal:** Port existing tests to new models

### Tasks

1. **Create `silver/tests.yml`**
   - Port unique combination tests from legacy
   - Add not_null, recency checks
   - Example:
     ```yaml
     models:
       - name: fact_ethereum_events
         tests:
           - dbt_utils.unique_combination_of_columns:
               combination_of_columns:
                 - transaction_hash
                 - event_index
         columns:
           - name: block_timestamp
             tests:
               - not_null
               - dbt_expectations.expect_row_values_to_have_recent_data:
                   datepart: day
                   interval: 3
     ```

2. **Create `gold/tests.yml`**
   - Add tests for stablecoin transfers
   - Add tests for dex swaps

**Validation:**
- Run `dbt test --select path:models/chains/ethereum`
- All tests should pass

---

## Phase 7: Documentation

**Goal:** Document the new flow

### Tasks

1. **Create `README.md` in `models/chains/ethereum/`**
   - Document RAW → BRONZE → SILVER → GOLD flow
   - Call out provider (Flipside)
   - List key macros used
   - Include workflow commands

2. **Update `UNIFICATION_LAYER_NEXTGEN_GUIDE.md`**
   - Add Ethereum as reference implementation
   - Document any deviations or learnings

3. **Create runbook**
   - How to run full refresh
   - How to run incremental
   - How to add new chains

---

## Phase 8: OUTPUT & CUSTOMERS Layers (Out of Scope for Phase 1)

**Goal:** Document how these layers would consume from GOLD (for future reference)

### OUTPUT Database
- **Purpose:** Aggregations, metrics, cross-chain summaries
- **Schema organization:** By output context (chain or application)
  - `OUTPUT.ETHEREUM` – Ethereum-specific daily metrics
  - `OUTPUT.STABLECOINS` – Cross-chain stablecoin metrics
  - `OUTPUT.UNISWAP` – Uniswap metrics across all chains
- **Reads from:** `GOLD.UNIFIED.fact_evm_*` for cross-chain queries, or `GOLD.<CHAIN>` for single-chain queries
- **Examples:**
  ```sql
  -- OUTPUT.STABLECOINS.daily_supply_by_issuer
  SELECT 
      date_trunc('day', block_timestamp) as date,
      stablecoin_issuer,
      SUM(amount_usd) as daily_supply
  FROM {{ ref('fact_evm_stablecoin_transfers') }}  -- reads from GOLD.UNIFIED
  GROUP BY 1, 2
  ```

### CUSTOMERS Database
- **Purpose:** Client-specific views, custom exports
- **Schema organization:** By customer
  - `CUSTOMERS.HEDGE_FUND_A` – Custom views for client A
  - `CUSTOMERS.DATA_PARTNER_B` – Custom exports for partner B
- **Reads from:** OUTPUT (preferred) or GOLD.UNIFIED
- **Examples:**
  ```sql
  -- CUSTOMERS.HEDGE_FUND_A.ethereum_whale_transfers
  SELECT *
  FROM {{ ref('fact_ethereum_transfers') }}
  WHERE amount_usd > 1000000
  ```

**Note:** These layers are not part of the Ethereum migration scope. They will be built once we have multiple chains in GOLD and need cross-chain aggregations.

---

## Phase 9: Validation & Cutover

**Goal:** Verify parity with legacy, plan deprecation

### Tasks

1. **Data validation queries**
   ```sql
   -- Compare row counts
   SELECT 'legacy' as source, COUNT(*) FROM PC_DBT_DB.PROD.FACT_ETHEREUM_EVENTS
   UNION ALL
   SELECT 'nextgen', COUNT(*) FROM SILVER.ETHEREUM.FACT_ETHEREUM_EVENTS;

   -- Compare key metrics
   SELECT 'legacy', SUM(amount) FROM PC_DBT_DB.PROD.FACT_ETHEREUM_TOKEN_TRANSFERS
   UNION ALL
   SELECT 'nextgen', SUM(amount_native) FROM SILVER.ETHEREUM.FACT_ETHEREUM_TOKEN_TRANSFERS;
   ```

2. **Performance comparison**
   - Run time for full refresh
   - Run time for incremental
   - Query performance for downstream consumers

3. **Create compatibility views** (in legacy project)
   ```sql
   -- models/staging/ethereum/fact_ethereum_events_nextgen_compat.sql
   {{ config(materialized="view") }}
   SELECT * FROM SILVER.ETHEREUM.FACT_ETHEREUM_EVENTS
   ```

4. **Gradual migration plan**
   - Switch downstream models one by one
   - Monitor for regressions
   - Deprecate legacy after 2-week bake period

---

## Open Questions / Decisions Needed

1. ~~**Cross-project references:**~~ **RESOLVED** - Complete isolation, no cross-project deps
   - Building in isolation with eventual legacy deprecation
   - Can migrate/refactor macros as needed

2. **Warehouse sizing:** Should nextgen use same warehouses as legacy?
   - Legacy uses `ETHEREUM_LG`, `BALANCES_LG`, `BAM_TRANSACTION_XLG`
   - **Recommendation:** Start with same sizing, optimize later
   - **Decision:** ✅ Use legacy warehouse names for Phase 1

3. **Incremental strategy:** Keep same predicates as legacy?
   - Legacy uses 3-day lookback on block_timestamp
   - **Recommendation:** Keep same for parity, refine after validation
   - **Decision:** ✅ Match legacy predicates for validation comparison

4. **Realtime flag:** Legacy uses `realtime=True` for some models
   - **Recommendation:** Preserve in nextgen, investigate usage later
   - **Decision:** ✅ Keep realtime flag where it exists

5. **Supporting dimensions:** Bronze or Silver?
   - `dim_ethereum_contract_addresses`, `dim_ethereum_builder_tags`
   - **Decision:** ✅ **BRONZE** - Static reference data, no SCD2 needed
   - If dimensions start changing frequently, promote to SILVER later

6. **GOLD.UNIFIED materialization:** View or incremental?
   - **Recommendation:** Incremental from day 1 (per Architecture Review)
   - **Decision:** ⏳ Start with view for Phase 1, switch to incremental in Phase 2

---

## ROADMAP Migration Strategy

### Phase 1: Core Unification Layer (This Plan)
- Establish RAW → BRONZE → SILVER → GOLD → UNIFIED pattern
- Migrate 10 core fact tables + 2 supporting dimensions
- Validate parity with legacy
- **Timeline:** ~4 days

### Phase 2: OUTPUT Layer - Business Logic & Analytics (Future)
- Create OUTPUT layer models with business logic
- **Core OUTPUT models (demonstrate pattern):**
  - `OUTPUT.ETHEREUM.stablecoin_transfers` – filter gold transfers to stablecoins
  - `OUTPUT.ETHEREUM.dex_swaps` – parse gold decoded events for DEX swaps
  - `OUTPUT.ETHEREUM.bridge_flows` – parse gold decoded events for bridges
  - `OUTPUT.STABLECOINS.supply_by_issuer` – cross-chain aggregation from GOLD.UNIFIED
- **Ethereum-specific analytics:**
  - ETF flows, staking metrics, DA metrics, P2P analysis
  - NFT trading volume, rolling active addresses
- **Location:** `OUTPUT.ETHEREUM` or `OUTPUT.<APPLICATION>` schemas
- **Timeline:** ~2-3 days (after Phase 1 complete)

### Phase 3: Advanced Dimensions (Future)
- Migrate wallet analysis, sybil detection, bot identification
- These are OUTPUT/CUSTOMERS layer (analytics-specific)
- **Location:** `OUTPUT.ETHEREUM` or `CUSTOMERS.*`
- **Timeline:** ~2 days

### Phase 4: Specialized Models (Future)
- Foundation balances, genesis transactions, wallet funding chains
- Very specific use cases, not general-purpose
- **Location:** `OUTPUT.ETHEREUM` schema
- **Timeline:** ~1 day

**Key Principle for ROADMAP Items:**
- If a model is **not consumed by other chains** → OUTPUT or CUSTOMERS layer
- If a model is **targeted reporting only** → OUTPUT layer
- If a model is **chain-specific analysis** → OUTPUT.ETHEREUM schema
- **Do not pollute core unification layer** (SILVER/GOLD) with chain-specific logic

---

## Success Criteria

### Technical Validation
- [ ] All 10 core fact tables exist in SILVER.ETHEREUM with correct schemas
- [ ] Supporting dimensions (contracts, builders) exist in BRONZE.ETHEREUM
- [ ] GOLD.ETHEREUM has production-ready standardized tables (events, transfers, balances, transactions, blocks)
- [ ] GOLD.UNIFIED schema created with cross-chain union tables
- [ ] Row counts match legacy within 1% for all core tables
- [ ] Key metric totals match legacy (transfer volumes, balance sums)
- [ ] Tests pass (unique keys, not nulls, recency) for all tables
- [ ] Incremental runs complete successfully (no full refresh needed)
- [ ] Gold schemas are identical across chains (ready for stacking into UNIFIED)

### Pattern Validation
- [ ] RAW → BRONZE → SILVER → GOLD layering is clear and documented
- [ ] Each layer has distinct responsibility (no bleed-over)
- [ ] Supporting dimensions correctly placed in BRONZE (not SILVER)
- [ ] Chain-specific logic NOT in core tables (saved for OUTPUT/ROADMAP)
- [ ] Pattern is reusable for Base, Arbitrum, etc. (validated with 1 additional chain)

### Documentation Complete
- [ ] README.md in `models/chains/ethereum/` folder
- [ ] Each model has description and column documentation
- [ ] Workflow commands documented (how to run RAW → GOLD)
- [ ] ROADMAP items clearly documented (Phase 2+ migrations)
- [ ] Supporting dimension dependencies documented

---

## Timeline Estimate

- **Phase 0 (MACROS): 4-6 hours** ← CRITICAL FIRST STEP
- Phase 1 (RAW): 2 hours
- Phase 2 (BRONZE): 4 hours
- Phase 3 (SILVER): 8 hours
- Phase 4 (GOLD.ETHEREUM): 4 hours
- Phase 5 (GOLD.UNIFIED): 2 hours
- Phase 6 (TESTS): 3 hours
- Phase 7 (DOCS): 2 hours
- Phase 8 (OUTPUT/CUSTOMERS): 0 hours (out of scope)
- Phase 9 (VALIDATION): 4 hours

**Total:** ~33-35 hours (~4-5 days)

**Note:** 
- OUTPUT and CUSTOMERS layers will be built in a separate effort once we have multiple EVM chains migrated
- **Phase 0 must complete first** - all other phases depend on macros being available in nextgen_dbt

---

## Scope Clarification Summary

### What We're Building (Phase 1)
✅ **Core Unification Layer** - 10 standardized fact tables that work across all EVM chains  
✅ **Supporting Dimensions** - 2 reference tables needed by core macros (in BRONZE)  
✅ **Production-Grade Gold Tables** - Standardized per-chain fact tables ready for stacking  
✅ **GOLD.UNIFIED Schema** - Cross-chain union tables for EVM  
✅ **Pattern Documentation** - Reusable for Base, Arbitrum, Optimism, etc.

**Note:** Business logic (stablecoin filtering, DEX parsing, bridge flows) belongs in OUTPUT layer, NOT Gold. Gold is for standardized core tables only.

### What We're NOT Building (Phase 1)
❌ **Ethereum-Specific Analytics** - ETF flows, staking, beacon chain, DA metrics  
❌ **P2P Analysis** - Peer-to-peer transfer patterns, rolling active addresses  
❌ **Advanced Dimensions** - Wallets, sybil detection, bot identification  
❌ **Specialized Models** - Foundation balances, genesis transactions, funding chains  
❌ **OUTPUT Layer** - Aggregations and metrics (comes after core is established)

### Where ROADMAP Items Go
- **Ethereum-specific models** → `OUTPUT.ETHEREUM` schema (Phase 2)
- **Cross-chain metrics** → `OUTPUT.STABLECOINS`, `OUTPUT.DEXES` (Phase 2)
- **Analytics dimensions** → `OUTPUT.ETHEREUM` or `CUSTOMERS.*` (Phase 3)
- **Specialized use cases** → `OUTPUT.ETHEREUM` (Phase 4)

**Key Insight:** Focus Phase 1 on **horizontal scaling** (reusable patterns for all chains), not **vertical depth** (Ethereum-specific analytics). Once the core pattern is proven, we can rapidly onboard new chains and build chain-specific analytics in parallel.

---

## Next Steps

1. ✅ Review this plan with team
2. ✅ Get approval on open decisions
3. ⏳ **START WITH PHASE 0: Macro Migration** (CRITICAL - must complete before any model work)
4. ⏳ Phase 1: RAW layer setup
5. ⏳ Phase 2-9: Continue through phases sequentially
6. ⏳ Iterate and adjust plan as we learn
7. ⏳ Document ROADMAP items for Phase 2+ as we discover them

**Ready to Begin:** TODOs have been loaded from this migration guide. Start with `eth_macro_*` tasks.

