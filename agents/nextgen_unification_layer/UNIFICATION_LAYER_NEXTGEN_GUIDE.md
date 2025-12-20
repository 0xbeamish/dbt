## Next‑Generation Unification Layer Design (Cross‑VM)

### 1. Purpose & Motivation

- **Goal**: Define what a *truly unified* data layer looks like across:
  - **Providers**: Flipside, Dune, Goldsky, Snowpipe, Goku, etc.
  - **VMs**: EVM, Hypercore / Hyperliquid, Solana, Cosmos, Aptos, etc.
- **Why now**:
  - The current “standardized” macros (`decode_artemis_events`, `token_transfer_events`, `evm_address_*`, `transfers`, etc.) are **standardized for EVM chains only**.
  - Hypercore / Hyperliquid work exposed that non‑EVM chains cannot plug into these macros without encoding their data as EVM logs and expanding events.
- **This document**:
  - Captures **what we have today** (EVM unification).
  - Articulates a **cross‑VM target design** using Raw, Bronze, Silver, Gold constructs.
  - Uses **Hypercore / Hyperliquid** as a first non‑EVM case study.

Reference docs:

- EVM‑only flow: `agents/EVM_UNIFICATION_LAYER_REFACTOR_GUIDE.md`
- Hypercore / Hyperliquid flow: `agents/HYPERCORE_UNIFICATION_LAYER_GUIDE.md`
- Hyperliquid lineage: `agents/HYPERLIQUID_DATA_FLOW_GUIDE.md`

---

## 2. What We Have Today (EVM Unification)

### 2.1 EVM event and decoding stack

For EVM chains the standardized flow is:

- `fact_<chain>_events`
  - Provider‑specific macros (e.g. `clean_flipside_evm_events`, `clean_dune_evm_events`, `clean_goldsky_evm_events`) normalize raw provider logs into a common EVM event schema:
    - `block_number`, `block_timestamp`, `transaction_hash`, `transaction_index`, `event_index`,
    - `contract_address`, `topic_zero`, `topics`, `data`, `topic_data`.
- `fact_<chain>_decoded_events` via `decode_artemis_events('<chain>')`:

```1:43:macros/standardization/decode_artemis_events.sql
{% macro decode_artemis_events(chain, realtime=False) %}
    with
    events as (
        select
            block_number
            , block_timestamp
            , transaction_hash
            , transaction_index
            , event_index
            , contract_address
            , topic_data
            , topic_zero
            , topics
            , data
            , array_size(topics) - 1 as indexed_topic_count
        from {{ ref("fact_" ~ chain ~ "_events") }}
        ...
    )
    select
        ...
        , b.event_name
        , pc_dbt_db.prod.decode_evm_event_log_v5(event_info, data, topics) AS decoded_log_with_status
        , decoded_log_with_status[0] as decoded_log
        , decoded_log_with_status[1]::boolean as decoded_log_status
        , b.topic_zero
        , b.event_info
    from events a
    inner join {{ ref("dim_events_silver") }} b
        on a.topic_zero = b.topic_zero and a.indexed_topic_count = b.indexed_topic_count
{% endmacro %}
```

Key properties:

- **EVM‑specific semantics**:
  - Requires `topic_zero`, `topics`, `data` and computes `indexed_topic_count`.
  - Uses `pc_dbt_db.prod.decode_evm_event_log_v5` which is explicitly an **EVM log decoder**.
- **Global EVM event dimension**:
  - `dim_events_silver` (from `models/dimensions/events/dim_events_silver.sql`) is built from `dim_contract_abis` + `DECODING.dim_all_abis`.
  - It maps ABI JSON → `topic_zero` + `indexed_topic_count`, giving a canonical mapping for **EVM events across all EVM chains**.

This is a **good pattern** (one global dimension, per‑chain fact tables), but it is **entirely EVM‑centric**.

### 2.2 EVM token transfers and balances

- `fact_<chain>_token_transfers` via `token_transfer_events('<chain>')`:

```1:30:macros/standardization/token_transfer_events.sql
{% macro token_transfer_events(chain, realtime=False) %}
with
    prices as ({{get_multiple_coingecko_price_with_latest(chain)}})
    , contract_addresses as (...)
    , token_transfers as (
        select
            block_timestamp,
            block_number,
            transaction_hash,
            transaction_index,
            event_index,
            contract_address,
            decoded_log:"from"::string as from_address,
            decoded_log:"to"::string as to_address,
            try_to_number(decoded_log:"value"::string) as amount_raw
        from {{ ref("fact_" ~ chain ~ "_decoded_events") }}
        where topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
          and data != '0x'
          and amount_raw is not null
        ...
    )
select
    ...
    , amount_raw / pow(10, contract_addresses.decimals) as amount_native
    , amount_native * prices.price as amount
    , prices.price
from token_transfers
left join prices ...
{% endmacro %}
```

Properties:

- Hard‑coded to **ERC20 `Transfer`** (`topic_zero` filter).
- Expects `decoded_log` with `"from"`, `"to"`, `"value"` – output of `decode_artemis_events`.
- Assumes EVM‑style `contract_address` and Coingecko pricing keyed by that address.

- Address flows/balances:
  - `evm_address_credits`, `evm_address_debits`, `evm_address_balances`, `transfers` macros all assume:
    - EVM `value_precise_raw` semantics,
    - EVM blocks/transactions ordering,
    - EVM‑style contract addresses and chain IDs.

**Conclusion**: we have a solid **EVM unification layer**, but every major macro is bound to EVM conventions. Non‑EVM chains cannot plug into this without pretending to be EVM.

---

## 3. Target State: Raw → Bronze → Silver → Gold → Output → Customers

Our operating premise is that *most blockchains can be described with the same conceptual fact tables (events, transactions, traces, flows) plus a handful of global dimensions*. The unification layer is the **Silver tier** in that stack; everything upstream exists to deliver standardized tables into Silver, and everything downstream assumes Silver is the canonical contract.

**Initial Implementation Scope:** EVM chains only (Ethereum, Base, Arbitrum, Optimism, Polygon, etc.). Non-EVM chains (Hypercore, Solana, Cosmos) will be integrated as their standardizations mature, following the same layering pattern.

**Project Structure:** All nextgen work lives in `nextgen_dbt/models/` organized by:
- `chains/<chain_name>/` – per-chain folders containing raw/bronze/silver/gold subfolders
- `dimensions/` – global dimensions (applications, assets, addresses, events) with their own raw/bronze/silver/gold layers
- `outputs/` – aggregations and metrics organized by output context (chains or cross-chain applications)
- `customers/` – customer-specific subselects and custom views
- `unified/` – cross-VM union tables in `GOLD.UNIFIED` (EVM-only to start)

### 3.1 Raw Layer (`RAW` database)
- **Purpose:** Expose source data without mutation; lightweight wrappers only.
- **Database:** `RAW`
- **Schema organization:** By chain (e.g., `RAW.ETHEREUM`, `RAW.HYPERLIQUID`) or dimension domain (e.g., `RAW.DIMENSIONS`)
- **Location:** `nextgen_dbt/models/chains/<chain>/raw/` or `nextgen_dbt/models/dimensions/<dimension>/raw/`
- **Materialization:** Views (no data duplication)
- **Sources:** Snowflake Landing DB schemas, external provider views, JSON/Parquet feeds, dbt seeds
- **Rules:**
  - No transformation beyond unpacking JSON, exposing columns, basic type casting
  - References to external warehouses (Snowpipe, Flipside) live here as source definitions
  - Serves as the audit trail for what arrived from providers
  - No filtering, no column renames, no business logic
- **Example:** `raw_applications_seed.sql` (view over seed CSV), `raw_ethereum_events.sql` (view over landing zone parquet)

### 3.2 Bronze Layer (`BRONZE` database)
- **Purpose:** Provider- and chain-specific wrangling, normalization, historical fixes.
- **Database:** `BRONZE`
- **Schema organization:** By chain (e.g., `BRONZE.ETHEREUM`, `BRONZE.HYPERLIQUID`) or dimension domain (e.g., `BRONZE.DIMENSIONS`)
- **Location:** `nextgen_dbt/models/chains/<chain>/bronze/` or `nextgen_dbt/models/dimensions/<dimension>/bronze/`
- **Materialization:** Incremental tables (preserve every snapshot)
- **Responsibilities:**
  - Column renames (`artemis_application_id` → `application_id`)
  - Type casting and nullability handling
  - Provider-specific quirks and historical fixes
  - Stitching multiple raw feeds (e.g., pre/post cutover data)
  - Filtering junk/test data
  - Adding metadata (`source_system`, `source_rank`, `ingested_at`)
  - Decoding bespoke payloads, parsing provider-specific formats
- **Output:** Chain-local, high-granularity tables with standardized column names, ready for Silver
- **Rules:**
  - NO SCD logic, NO change detection, NO effective dates
  - Bronze captures snapshots; Silver handles history
  - Unique keys typically `(natural_key, change_ts/observed_at)` to preserve all versions
- **Example:** `bronze_applications_seed.sql` (normalizes seed with renames/casts), `bronze_ethereum_events.sql` (unions Flipside + Dune + Goldsky feeds)

### 3.3 Silver Layer (`SILVER` database) – The Unification Layer
- **Purpose:** VM-agnostic, standardized fact tables and Type-2 SCD dimensions.
- **Database:** `SILVER`
- **Schema organization:** By chain (e.g., `SILVER.ETHEREUM`, `SILVER.HYPERLIQUID`) or dimension domain (e.g., `SILVER.DIMENSIONS`)
- **Location:** `nextgen_dbt/models/chains/<chain>/silver/` or `nextgen_dbt/models/dimensions/<dimension>/silver/`
- **Materialization:** Incremental tables or views
- **Contracts:** The canonical tables consumed by downstream macros and gold models:
  - `fact_<chain>_events`, `fact_<chain>_decoded_events`
  - `fact_<chain>_token_transfers`, `fact_<chain>_native_token_transfers`, `fact_<chain>_transfers`
  - `fact_<chain>_address_credits`, `fact_<chain>_address_debits`, `fact_<chain>_address_balances`
  - `fact_<chain>_transactions`, `fact_<chain>_traces`, `fact_<chain>_blocks`
  - Global dimensions with SCD2: `dim_applications`, `dim_assets`, `dim_addresses`, `dim_events`
- **Responsibilities:**
  - For dimensions: compute `attribute_hash`, generate `change_id`, detect changes via lag/lead windowing, assign `effective_start_ts`/`effective_end_ts`, emit `is_current` flag
  - For facts: apply VM-agnostic schema, reference global dimensions, perform simple unions/selects
  - All chain/provider nuance already handled in Bronze; Silver SQL should be straightforward
- **Rules:**
  - Schemas aligned across chains (same column names/types)
  - Global macros (stablecoin metrics, address balances, etc.) run ONLY on Silver tables
  - Silver references the Dimension Hub (global dimensions in `SILVER.DIMENSIONS`)
  - No chain-specific transformations beyond schema alignment
- **Example:** `silver_applications_manual.sql` (per-source SCD2 for manual feed), `fact_hyperliquid_events.sql` (Hypercore implementation of events contract)

### 3.4 Gold Layer (`GOLD` database) – Standardized Fact Tables
- **Purpose:** Final, production-ready fact tables and unified dimensions for analytics consumption.
- **Database:** `GOLD`
- **Schema organization:** 
  - By chain: `GOLD.ETHEREUM`, `GOLD.HYPERLIQUID`, etc.
  - Global dimensions: `GOLD.DIMENSIONS`
  - **Cross-chain unified tables: `GOLD.UNIFIED`** (see §3.4.1)
- **Location:** 
  - Per-chain: `nextgen_dbt/models/chains/<chain>/gold/`
  - Dimensions: `nextgen_dbt/models/dimensions/<dimension>/gold/`
  - Unified: `nextgen_dbt/models/unified/`
- **Materialization:** Incremental tables or views
- **Responsibilities:**
  - For dimensions: union per-source Silver SCD2 tables, apply priority deduplication (e.g., manual wins over seed)
  - For per-chain facts: apply shared macros to Silver tables, emit standardized fact tables
  - For unified facts: `UNION ALL` per-chain Gold tables across all chains of the same VM type
  - Every chain runs the same macro set → Gold schema mirrors across chains → enables clean unioning in `GOLD.UNIFIED`
- **Rules:**
  - No chain-specific transformations; Gold = "Silver + shared macros" or "Silver union + dedup"
  - This is the canonical landing place for fact tables
  - All tables follow identical contracts regardless of underlying VM
  - Per-chain Gold tables feed into `GOLD.UNIFIED` for cross-chain consumption
- **Output:** Standardized, VM-agnostic fact tables ready for Output layer aggregation
- **Example:** 
  - Per-chain: `fact_ethereum_stablecoin_transfers.sql`, `fact_base_dex_swaps.sql`
  - Dimensions: `dim_applications.sql` (unified SCD2 from manual + seed)
  - Unified: `fact_evm_stablecoin_transfers.sql` (union of all EVM chain stablecoin transfers)

#### 3.4.1 GOLD.UNIFIED Schema (EVM-First)
- **Purpose:** Provide single-table access to standardized datasets across all EVM chains
- **Implementation:** Each model is a `UNION ALL` of the corresponding `GOLD.<CHAIN>` table for all EVM chains
- **Initial scope:** EVM chains only (Ethereum, Base, Arbitrum, Optimism, Polygon, Avalanche, BNB Chain, etc.)
- **Tables in GOLD.UNIFIED:**
  - `fact_evm_events`, `fact_evm_decoded_events`
  - `fact_evm_token_transfers`, `fact_evm_native_token_transfers`, `fact_evm_transfers`
  - `fact_evm_address_credits`, `fact_evm_address_debits`, `fact_evm_address_balances`
  - `fact_evm_stablecoin_transfers`, `fact_evm_dex_swaps`, `fact_evm_bridge_flows`
- **Benefits:**
  - Simplifies cross-chain queries (single table vs. dynamic `UNION ALL` in every downstream model)
  - Enables global EVM metrics without per-chain duplication
  - Output layer reads from `GOLD.UNIFIED` for all-EVM analyses
- **Future expansion:** Will add `fact_hypercore_*`, `fact_solana_*`, etc. as non-EVM standardizations mature

### 3.5 Output Layer (`OUTPUT` database) – Aggregations & Metrics
- **Purpose:** Aggregated metrics, dashboards, API extracts, cross-chain summaries.
- **Database:** `OUTPUT`
- **Schema organization:** By output context—can be chain-specific (`OUTPUT.ETHEREUM`) OR application-specific (`OUTPUT.KAMINO`, `OUTPUT.UNISWAP`)
- **Location:** `nextgen_dbt/models/outputs/<context>/`
- **Materialization:** Tables, views, or incremental (depending on query patterns)
- **Responsibilities:**
  - Cross-chain aggregations (e.g., total stablecoin supply across all chains)
  - Application-specific metrics (e.g., Kamino TVL across Solana + Aptos)
  - Time-series metrics for dashboards (daily active addresses, protocol revenue)
  - Summary tables for APIs and exports
- **Rules:**
  - Reads ONLY from Gold layer (never Bronze/Silver directly)
  - Can reference multiple Gold schemas to create cross-chain views
  - Schema delineation by output purpose, not by data source
- **Example:** `OUTPUT.ETHEREUM.daily_dex_volume`, `OUTPUT.KAMINO.tvl_by_chain`, `OUTPUT.STABLECOINS.supply_by_issuer`

### 3.6 Customers Layer (`CUSTOMERS` database) – Client-Specific Views
- **Purpose:** Custom subselects, client-specific formatting, bespoke exports.
- **Database:** `CUSTOMERS`
- **Schema organization:** By customer/receiver (e.g., `CUSTOMERS.ACME_CORP`, `CUSTOMERS.PARTNER_XYZ`)
- **Location:** `nextgen_dbt/models/customers/<customer_name>/`
- **Materialization:** Views or tables (depending on SLA)
- **Responsibilities:**
  - Custom column selections from Output or Gold
  - Client-specific filtering, renaming, or formatting
  - Bespoke joins or calculations per contract
- **Rules:**
  - Reads from Output (preferred) or Gold (if client needs granular data)
  - Never reads from Bronze/Silver directly
  - Schema per customer keeps access control clean
- **Example:** `CUSTOMERS.HEDGE_FUND_A.ethereum_whale_transfers`, `CUSTOMERS.DATA_PARTNER_B.daily_protocol_metrics`

### 3.7 Dimension Hub (`SILVER.DIMENSIONS` and `GOLD.DIMENSIONS`)
Global dimensions live in dedicated schemas and follow the same layering:

- `dim_addresses` – consolidates all addresses/accounts with `chain`, `vm_type`, provider metadata, compliance tags
- `dim_events` – cross-VM event catalog (see §3.8)
- `dim_assets` – canonical asset IDs mapping provider symbols/contract addresses to standardized names, categories, linked applications
- `dim_applications` – cross-chain app registry (protocol names, categories, canonical IDs, developer contacts)
- All dimensions follow RAW → BRONZE → SILVER → GOLD layering with Type-2 SCD in Silver

**Example: `dim_applications` flow**
- `RAW.DIMENSIONS.raw_applications_seed` (view over CSV)
- `RAW.DIMENSIONS.raw_applications_manual` (view over landing parquet)
- `BRONZE.DIMENSIONS.bronze_applications_seed` (incremental, renames + transforms seed)
- `BRONZE.DIMENSIONS.bronze_applications_manual` (incremental, renames + transforms manual feed)
- `SILVER.DIMENSIONS.silver_applications_seed` (incremental SCD2 for seed)
- `SILVER.DIMENSIONS.silver_applications_manual` (incremental SCD2 for manual)
- `GOLD.DIMENSIONS.dim_applications` (incremental union + dedup, manual wins over seed)

**Application-Specific Reporting**
- Build app-specific wrangling in Bronze (within chain schema)
- Feed standardized portions into Silver/Gold
- Keep truly bespoke reporting in Output layer, clearly labeled as application-specific
- This keeps the core unification layer clean while allowing deep dives

---

### 3.8 Performance Optimizations

**See detailed review:** `agents/reviews/optimization_strategies_address_normalization_row_hashing.md`

#### 3.8.1 Address Normalization (BRONZE Layer)

**Implementation:** Normalize all address columns to lowercase in Bronze

```sql
-- In all Bronze models:
lower(contract_address) as contract_address,
lower(from_address) as from_address,
lower(to_address) as to_address
```

**Benefits:**
- 3-5x faster joins (direct equality enables index usage vs. function calls)
- Cleaner SQL downstream (no LOWER() in every join)
- Consistent address format across all layers

**Apply to:** All Bronze models with address columns + all dimension Bronze models

#### 3.8.2 Row Hashing for Incrementals (BRONZE required, SILVER optional)

**Implementation:** Add MD5 hash of row contents for efficient change detection

**BRONZE (Required - Apply to ALL incrementals):**
```sql
-- In all Bronze incremental models:
with_hash as (
    select
        *,
        md5(concat_ws('|',
            coalesce(key_col_1, ''),
            coalesce(attribute_col_1::varchar, ''),
            coalesce(attribute_col_2::varchar, '')
            -- Exclude metadata: ingested_at, source_system
        )) as row_hash
    from normalized
)
select * from with_hash
{% if is_incremental() %}
    where (natural_key_1, natural_key_2, row_hash) not in (
        select natural_key_1, natural_key_2, row_hash from {{ this }}
        where [recent data predicate]
    )
{% endif %}
```

**SILVER (Optional - Default: Just Use Bronze Hash):**

Most Silver tables should **carry forward Bronze row_hash**, not create a new one:
```sql
-- Default Silver pattern (90% of tables):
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
    -- processed columns
    *,
    bronze_data.row_hash as source_row_hash  -- ← carry forward, don't recreate
from processed
left join bronze_data using (transaction_hash, event_index)
```

**Create NEW Silver row_hash ONLY IF:**
- Table is derived/aggregated with no 1:1 Bronze mapping (e.g., `address_balances`)
- You need to detect enrichment changes independent of Bronze (e.g., pricing updates)

**Benefits:**
- 60-70% reduction in incremental run times
- Skip unchanged rows early in pipeline
- 2-4x faster merges (single hash comparison vs. many column comparisons)

**Apply to:** 
- **Bronze:** ALL incrementals (required)
- **Silver:** Only derived tables where structure fundamentally differs from Bronze (optional, ~10% of tables)

**Required Standards:**
- Lowercase addresses BEFORE hashing
- Cast all columns to VARCHAR in hash
- Coalesce NULLs to empty string
- Exclude metadata columns from hash

---

### 3.9 Global Event Dimension (`dim_events`)
- Lives in `SILVER.DIMENSIONS` (per-source SCD2) and `GOLD.DIMENSIONS` (unified)
- Superset of today's `dim_events_silver`, extended for cross-VM support
- Columns: `event_id`, `vm_type`, `chain`, `provider`, `event_family`, `event_name`, `event_schema`, plus VM-specific keys:
  - EVM: `topic_zero`, `indexed_topic_count`
  - Hypercore: market identifiers, event type codes
  - Solana: program ID + variant
  - Cosmos: message type
- Population strategy:
  - Bronze processes insert/update rows when new event families are encountered
  - Silver fact tables reference `event_id` (or `event_family` + key)
  - Gold unifies per-provider event catalogs into canonical event dimension

### 3.10 VM-Agnostic Fact Contracts (Silver & Gold)
For each chain we implement the same set of standardized tables, regardless of VM:

**Silver Layer** (VM-agnostic schema, chain-specific data):
1. `fact_<chain>_events` – block/timestamp/tx/address + VM-agnostic payload; references `dim_events`
2. `fact_<chain>_decoded_events` – view/table attaching normalized decoded payloads
3. `fact_<chain>_token_transfers`, `fact_<chain>_native_token_transfers`, `fact_<chain>_transfers`
4. `fact_<chain>_address_credits`, `fact_<chain>_address_debits`, `fact_<chain>_address_balances`
5. Optional: `fact_<chain>_transactions`, `fact_<chain>_traces`, `fact_<chain>_blocks`

**Gold Layer** (standardized, ready for aggregation):
1. Same table contracts as Silver, but with shared macros applied
2. Examples: `fact_<chain>_stablecoin_transfers`, `fact_<chain>_dex_swaps`, `fact_<chain>_bridge_flows`
3. Every chain runs identical macro set → Gold schemas mirror across chains

**Key principle:** VM-specific implementations live in Bronze; Silver applies shared schema; Gold applies shared macros.

---

## 4. Database & Schema Organization

### 4.1 Database Mapping
| Layer | Database | Purpose | Materialization |
|-------|----------|---------|-----------------|
| RAW | `RAW` | Landing zone, no transformation | Views |
| BRONZE | `BRONZE` | Provider/chain wrangling, normalization | Incremental tables |
| SILVER | `SILVER` | VM-agnostic contracts, SCD2 dimensions | Incremental tables/views |
| GOLD | `GOLD` | Standardized fact tables, unified dimensions | Incremental tables/views |
| OUTPUT | `OUTPUT` | Aggregations, metrics, cross-chain summaries | Tables/views |
| CUSTOMERS | `CUSTOMERS` | Client-specific views and exports | Views/tables |

### 4.2 Schema Delineation

**Within RAW, BRONZE, SILVER, GOLD:**
- Per-chain data: `<DATABASE>.<CHAIN>` (e.g., `SILVER.ETHEREUM`, `GOLD.HYPERLIQUID`)
- Global dimensions: `<DATABASE>.DIMENSIONS` (e.g., `SILVER.DIMENSIONS.dim_applications`, `GOLD.DIMENSIONS.dim_assets`)
- **Cross-chain unified tables: `GOLD.UNIFIED`** (see §4.2.1)

#### 4.2.1 GOLD.UNIFIED Schema
- **Purpose:** Cross-chain union tables that combine standardized datasets from all chains of the same VM type
- **Initial scope:** EVM chains only (Ethereum, Base, Arbitrum, Optimism, Polygon, etc.)
- **Future expansion:** Will extend to other VM types (Hypercore, Solana, Cosmos) as those standardizations mature
- **Tables:**
  - `fact_evm_events` – `UNION ALL` of `fact_<chain>_events` for all EVM chains
  - `fact_evm_decoded_events` – `UNION ALL` of `fact_<chain>_decoded_events` for all EVM chains
  - `fact_evm_token_transfers` – `UNION ALL` of `fact_<chain>_token_transfers` for all EVM chains
  - `fact_evm_transfers` – `UNION ALL` of `fact_<chain>_transfers` for all EVM chains
  - `fact_evm_address_balances` – `UNION ALL` of `fact_<chain>_address_balances` for all EVM chains
  - `fact_evm_stablecoin_transfers` – `UNION ALL` of `fact_<chain>_stablecoin_transfers` for all EVM chains
  - `fact_evm_dex_swaps` – `UNION ALL` of `fact_<chain>_dex_swaps` for all EVM chains
- **Rules:**
  - All source tables must adhere to identical schema contracts (enforced by shared macros)
  - Each union includes a `chain` column to preserve lineage
  - Materializes as views or incremental tables depending on query patterns
  - Output layer preferentially reads from `GOLD.UNIFIED` for cross-chain analyses
- **Rationale:** 
  - Simplifies cross-chain queries (one table vs. dynamic unions)
  - Enables global metrics without maintaining parallel logic per chain
  - Single source of truth for "all EVM data" once chains reach Gold

**Within OUTPUT:**
- By output context (chain OR cross-chain application):
  - Chain-specific: `OUTPUT.ETHEREUM`, `OUTPUT.SOLANA`
  - Application-specific: `OUTPUT.KAMINO`, `OUTPUT.UNISWAP`, `OUTPUT.STABLECOINS`
  - Cross-chain EVM: reads from `GOLD.UNIFIED` for all-EVM aggregations

**Within CUSTOMERS:**
- By customer/receiver: `CUSTOMERS.HEDGE_FUND_A`, `CUSTOMERS.DATA_PARTNER_B`

### 4.3 Project Folder Structure

```
nextgen_dbt/
  models/
    chains/
      ethereum/
        raw/
          raw_ethereum_events.sql
          ethereum_sources.yml
        bronze/
          bronze_ethereum_events.sql
          bronze_ethereum_transactions.sql
        silver/
          fact_ethereum_events.sql
          fact_ethereum_decoded_events.sql
          fact_ethereum_token_transfers.sql
          fact_ethereum_address_balances.sql
        gold/
          fact_ethereum_stablecoin_transfers.sql
          fact_ethereum_dex_swaps.sql
      hyperliquid/
        raw/
        bronze/
        silver/
        gold/
      solana/
        raw/
        bronze/
        silver/
        gold/
    
    dimensions/
      dim_applications/
        raw/
          raw_applications_seed.sql
          raw_applications_manual.sql
          dim_applications_sources.yml
        bronze/
          bronze_applications_seed.sql
          bronze_applications_manual.sql
        silver/
          silver_applications_seed.sql
          silver_applications_manual.sql
          tests.yml
        gold/
          dim_applications.sql
          tests.yml
        seeds/
          dim_applications_seed.csv
        README.md
      dim_assets/
        (similar structure)
      dim_events/
        (similar structure)
    
    unified/
      fact_evm_events.sql
      fact_evm_decoded_events.sql
      fact_evm_token_transfers.sql
      fact_evm_transfers.sql
      fact_evm_address_balances.sql
      fact_evm_stablecoin_transfers.sql
      fact_evm_dex_swaps.sql
      README.md
    
    outputs/
      ethereum/
        daily_dex_volume.sql
        weekly_gas_metrics.sql
      stablecoins/
        supply_by_issuer.sql
        cross_chain_flows.sql
      kamino/
        tvl_by_chain.sql
        revenue_summary.sql
    
    customers/
      hedge_fund_a/
        ethereum_whale_transfers.sql
      data_partner_b/
        daily_protocol_metrics.sql
  
  snapshots/
    dim_applications/
      silver_applications_manual_snapshot.sql
      silver_applications_seed_snapshot.sql
  
  macros/
    standardization/
      decode_artemis_events.sql
      token_transfer_events.sql
      standard_address_balances.sql
  
  seeds/
    (empty; seeds now live within dimension folders)
  
  dbt_project.yml
```

**Key organizational principles:**
- Chains are first-class citizens with their own folders
- Dimensions follow identical raw/bronze/silver/gold layering
- Outputs organized by consumption context, not data source
- Customers isolated by receiver for clean access control
- Each dimension is self-contained (models + seeds + tests + docs)

---

## 5. Cross‑VM Token & Native Transfers

### 4.1 VM‑agnostic transfer contract

Define a common shape independent of EVM:

- `chain`, `vm_type`.
- `block_timestamp`, `block_number`.
- `tx_hash`.
- `from_address`, `to_address`.
- `asset_id` (chain‑agnostic token identifier; can be a `(chain, contract_address)` pair for EVM, or Hypercore token id).
- `amount_native` (quantity in token units).
- Optional:
  - `direction` / `trade_type` / `side` for trading‑driven flows.
  - `fee_amount_native`, `fee_asset_id`.

Then define:

- `fact_<chain>_token_transfers` – non‑native token flows.
- `fact_<chain>_native_token_transfers` – native asset flows (gas, base currency).
- `fact_<chain>_transfers` – union.

### 4.2 VM‑specific implementations

- **EVM**:
  - `token_transfer_events('<chain>')` is the EVM implementation of `standard_token_transfers(chain, vm_type='evm')`:
    - Pulls ERC20 `Transfer` events from `fact_<chain>_decoded_events`.
    - Uses EVM `contract_address` + Coingecko pricing to derive `amount_native`, `amount`.
  - Native transfers via `clean_*_native_token_transfers` macros.

- **Hypercore / Hyperliquid**:
  - `fact_hyperliquid_token_transfers` in `hyperliquid_unified` already:
    - Reads from `fact_hyperliquid_decoded_events` (trade events).
    - Emits EVM‑like columns: `block_timestamp`, `block_number`, `tx_hash`, `from_address`, `to_address (null)`, `contract_address`/`symbol`, `transfer_volume`.
  - This is the **Hypercore implementation** of the token‑transfer contract, even though it is synthetic and not derived from ERC20 logs.

Key point: **downstream macros care about the contract, not the VM**. As long as `fact_<chain>_token_transfers` exposes the right columns and semantics, stablecoin metrics and address balances can operate without knowing whether the underlying VM is EVM or Hypercore.

---

## 5. Address Flows and Balances

### 5.1 VM‑agnostic flows

Given `fact_<chain>_transfers` (union of token + native transfers), define:

- `fact_<chain>_address_credits` – inflows per `(chain, vm_type, address, asset_id, block_timestamp)`.
- `fact_<chain>_address_debits` – outflows with the same contract.
- `fact_<chain>_address_balances` – windowed net balances over time.

For EVM:

- Current `evm_address_credits`, `evm_address_debits`, `evm_address_balances` macros implement this for `vm_type='evm'` using EVM‑specific assumptions.

For Hypercore:

- `fact_hyperliquid_address_balances` in `hyperliquid_unified` is currently:
  - Built directly from `PC_DBT_DB.fact_hyperliquid_perp_balances` + `fact_hyperliquid_spot_balances`.
  - Already shaped like `fact_<chain>_address_balances` (with `block_timestamp`, `block_number=null`, `contract_address`, `address`, `balance_native`, `segment`, `address_prefix`).
- Longer‑term:
  - Introduce a generic `standard_address_balances(chain, vm_type)` macro that:
    - For EVM → dispatches to `evm_address_balances`.
    - For Hypercore → uses balances or flows as appropriate.

---

## 6. Hypercore / Hyperliquid as First Non‑EVM Case Study

Hypercore work has already followed this philosophy:

- `models/staging/hyperliquid_unified/fact_hyperliquid_events.sql`
  - Built directly from `PC_DBT_DB.PROD.FACT_HYPERLIQUID_NODE_FILLS_HOURLY`.
  - Conforms to the **events contract** (block/time/tx_hash/address/payload).
- `fact_hyperliquid_decoded_events.sql`
  - Thin wrapper over events (no EVM decoding).
- `fact_hyperliquid_token_transfers.sql`
  - Synthetic transfers from decoded events, using `HYPERLIQUID_INFO.tokens` for `contract_address` & `symbol`.
- `fact_hyperliquid_address_balances.sql`
  - Unified perp + spot balances into an EVM‑style address balances table.

The Hypercore guide (`agents/HYPERCORE_UNIFICATION_LAYER_GUIDE.md`) describes these as the **non‑EVM implementation** of the same 8+3 table contract used for EVM chains.

---

## 7. Next Steps Toward a Real Unification Layer

1. **Make EVM nature explicit in macro names or docs**
   - Option A: Rename to `evm_decode_artemis_events`, `evm_token_transfer_events`, `evm_address_balances`, etc.
   - Option B: Keep names but document clearly (as we have started doing) that they are EVM‑only implementations of a conceptual interface.

2. **Introduce VM‑aware dispatch macros**
   - `standard_decode_events(chain, vm_type)` → calls EVM or Hypercore decoders.
   - `standard_token_transfers(chain, vm_type)` → EVM or Hypercore implementation.
   - `standard_address_balances(chain, vm_type)` → EVM or Hypercore implementation.

3. **Design `dim_events_global`**
   - Start with EVM (`dim_events_silver` + `dim_contract_abis`) and add Hypercore/other VM event catalogs.
   - Gradually migrate decoders to reference `dim_events_global` instead of VM‑specific dimensions.

4. **Refactor stablecoin & metrics macros**
   - Ensure they depend only on:
     - `fact_<chain>_token_transfers` / `fact_<chain>_stablecoin_transfers`.
     - `fact_<chain>_address_balances` / `fact_<chain>_stablecoin_balances`.
   - Remove any accidental assumptions that those inputs are EVM‑only.

This document should be treated as the **design north star** for cross‑VM unification.  
The EVM and Hypercore guides remain the concrete, VM‑specific playbooks until we have the generic `standard_*` interfaces in place.

---

## 8. Operational Playbook: Onboarding a New Chain

Onboarding a new chain (EVM or non-EVM) follows the RAW → BRONZE → SILVER → GOLD → OUTPUT pattern:

### Step 1: Set up project structure
```
nextgen_dbt/models/chains/<chain_name>/
  raw/
  bronze/
  silver/
  gold/
```

### Step 2: RAW layer – Expose provider data (Views only, no data duplication)
- Create views in `models/chains/<chain>/raw/` over landing zone tables
- Define sources in `<chain>_sources.yml` pointing to external providers (Flipside, Dune, Snowpipe, etc.)
- **ONLY unpacking allowed:** `parquet_raw` calls, JSON flattening to expose columns
- **NO transformations, renames, or filters** - keep source data as-is
- Materializes in `RAW.<CHAIN>` schema
- Example: `raw_ethereum_events.sql`:
  ```sql
  SELECT 
      parquet_raw:block_number::number as block_number,
      parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
      parquet_raw:tx_hash::string as tx_hash,
      -- ... just expose columns, no renames or logic
  FROM {{ source('LANDING', 'ethereum_logs_parquet') }}
  ```

### Step 3: BRONZE layer – Normalize and standardize (1:1 with inputs)
- Build incremental models in `models/chains/<chain>/bronze/`
- **Responsibilities:**
  - Column renames (`tx_hash` → `transaction_hash`, `from` → `from_address`)
  - Schema standardization (ensure all chains emit same column names)
  - Light transforms: CASE statements for categoricals, date processing, string parsing
  - Provider-specific quirks and fixes
  - Filter junk/test data
  - Add metadata (`source_system`, `source_rank`, `ingested_at`)
  - **Can include random file joins** if needed for enrichment at this layer
- **1:1 with inputs:** Each raw source gets one bronze model (no unions yet)
- Weird, idiosyncratic work happens here
- Materializes in `BRONZE.<CHAIN>` schema
- Example: `bronze_ethereum_events.sql`:
  ```sql
  {{ config(materialized="incremental", unique_key=["transaction_hash", "event_index"]) }}
  
  with raw_events as (
      select * from {{ ref("raw_ethereum_event_logs") }}
  ),
  normalized as (
      select
          block_number,
          block_timestamp,
          tx_hash as transaction_hash,  -- rename
          event_index,
          lower(contract_address) as contract_address,  -- standardize
          topic_0 as topic_zero,  -- rename
          case 
              when status = '1' then 'success'
              when status = '0' then 'failed'
          end as status,  -- categorical transform
          'flipside' as source_system,
          current_timestamp as ingested_at
      from raw_events
      where tx_hash is not null  -- filter junk
  )
  select * from normalized
  ```

### Step 4: SILVER layer – Joins, unions, and VM-agnostic standardization
- Build models in `models/chains/<chain>/silver/` that conform to standard contracts
- **Responsibilities:**
  - **Joins:** Combine bronze tables (e.g., events + transactions + traces)
  - **Unions:** Combine multiple bronze sources if needed (e.g., Flipside + Dune feeds)
  - **VM-agnostic standardization:** Apply macros that work across all VMs
  - **Enrichment:** Join to dimensions (`dim_events`, `dim_assets`, `dim_addresses`)
  - **Derived tables:** Address balances, transfer aggregations, decoded events
- **Standard fact tables at Silver:**
  - `fact_<chain>_events` (standardized logs)
  - `fact_<chain>_decoded_events` (via `decode_artemis_events`)
  - `fact_<chain>_token_transfers`, `fact_<chain>_native_token_transfers`, `fact_<chain>_transfers`
  - `fact_<chain>_address_credits`, `fact_<chain>_address_debits`, `fact_<chain>_address_balances`
  - `fact_<chain>_transactions`, `fact_<chain>_blocks`
- Materializes in `SILVER.<CHAIN>` schema
- Example: `fact_ethereum_events.sql`:
  ```sql
  select
      block_number,
      block_timestamp,
      transaction_hash,
      event_index,
      contract_address,
      topic_zero,
      'ethereum' as chain,
      'evm' as vm_type
  from {{ ref("bronze_ethereum_events") }}
  where status = 'success'  -- silver can apply business filters
  ```

### Step 5: GOLD layer – Production-grade standardized tables
- Build models in `models/chains/<chain>/gold/` that are **production-ready**
- **Responsibilities:**
  - Apply final business logic and validation
  - Ensure schema is **100% consistent across all chains** (same columns, types, names)
  - Add final enrichments (pricing, labels, categories)
  - Apply quality checks and constraints
  - **These are the canonical per-chain fact tables**
- **Standard tables at Gold:**
  - `fact_<chain>_events` (if silver needs more enrichment)
  - `fact_<chain>_token_transfers` (with final pricing, metadata)
  - `fact_<chain>_address_balances` (with final validations)
  - `fact_<chain>_transactions` (fully enriched)
  - `fact_<chain>_blocks` (fully enriched)
- Materializes in `GOLD.<CHAIN>` schema
- Every chain runs identical schema → enables stacking into UNIFIED
- Example: `fact_ethereum_token_transfers.sql`:
  ```sql
  select
      transaction_hash,
      from_address,
      to_address,
      contract_address,
      amount_raw,
      amount_native,
      amount_usd,  -- final pricing from dim_assets
      symbol,
      decimals,
      'ethereum' as chain
  from {{ ref("fact_ethereum_token_transfers") }}  -- from silver
  left join {{ ref("dim_assets") }} using (contract_address, chain)
  where amount_native > 0  -- final validation
  ```

### Step 6: GOLD.UNIFIED schema – Stack all chains (EVM only initially)
- **For EVM chains only:** Update `models/unified/` models to include the new chain
- Add the new chain's **GOLD** tables to existing `UNION ALL` queries:
  - `fact_evm_events.sql` – `UNION ALL` from all EVM chains' gold events
  - `fact_evm_token_transfers.sql` – `UNION ALL` from all EVM chains' gold transfers
  - Repeat for all core tables
- Verify schema compatibility (all columns, types, ordering must match)
- Materializes in `GOLD.UNIFIED` schema (NOT a separate database)
- Example: `fact_evm_token_transfers.sql`:
  ```sql
  select * from {{ ref("fact_ethereum_token_transfers") }}  -- from GOLD.ETHEREUM
  UNION ALL
  select * from {{ ref("fact_base_token_transfers") }}      -- from GOLD.BASE
  UNION ALL
  select * from {{ ref("fact_arbitrum_token_transfers") }}  -- from GOLD.ARBITRUM
  ```

### Step 7: OUTPUT layer – Business logic and aggregations
- Create models in `models/outputs/<chain>/` for chain-specific analysis
- Or in `models/outputs/<application>/` for cross-chain app-specific analysis
- **Responsibilities:**
  - **Filtering:** Stablecoin-specific transfers, DEX-specific swaps, bridge flows
  - **Aggregations:** Daily volumes, TVL, active addresses
  - **Complex joins:** Multi-table analysis, correlation studies
  - **Business metrics:** Revenue, fees, user cohorts
- **Examples of OUTPUT tables:**
  - `OUTPUT.ETHEREUM.stablecoin_transfers` (filter gold transfers to stablecoins only)
  - `OUTPUT.ETHEREUM.dex_swaps` (parse gold decoded events for DEX swaps)
  - `OUTPUT.ETHEREUM.daily_active_addresses` (aggregate gold transactions)
  - `OUTPUT.STABLECOINS.supply_by_issuer` (cross-chain aggregation from GOLD.UNIFIED)
  - `OUTPUT.UNISWAP.volume_by_chain` (app-specific metrics across chains)
- Materializes in `OUTPUT.<CONTEXT>` schemas (by chain OR by application)
- Reads from `GOLD.UNIFIED` for cross-chain or `GOLD.<CHAIN>` for single-chain
- Example: `OUTPUT.ETHEREUM.stablecoin_transfers`:
  ```sql
  select
      transaction_hash,
      from_address,
      to_address,
      contract_address,
      amount_usd,
      stablecoin_issuer,
      stablecoin_name
  from {{ ref("fact_ethereum_token_transfers") }}  -- from GOLD.ETHEREUM
  where contract_address in (
      select contract_address 
      from {{ ref("dim_stablecoin_contracts") }}
      where chain = 'ethereum'
  )
  ```

### Step 8: CUSTOMERS layer (optional)
- If specific clients need custom views, create in `models/customers/<customer>/`
- Read from OUTPUT (preferred) or GOLD (if granular data needed)
- Materializes in `CUSTOMERS.<CUSTOMER>` schema

### Step 9: Document + test
- Update chain-specific guide with VM nuances
- Add dbt tests: unique keys, not-null, referential integrity to dimensions
- Document any deviation from standard contracts
- Add to onboarding checklist

### Key Benefits of This Approach
- Most effort happens once (Bronze wrangling + Silver contract implementation)
- After Silver is built, expanding features = adding rows to dimensions or enhancing shared macros
- No per-chain SQL rewrites for new metrics
- Output and Customers layers enable flexible consumption without polluting core unification
- **EVM chains benefit from `GOLD.UNIFIED`:** Single-table access to all EVM data simplifies cross-chain queries and eliminates redundant `UNION ALL` logic in downstream models
- **Extensible to other VMs:** Same pattern will apply when Hypercore, Solana, Cosmos standardizations reach Gold (e.g., `GOLD.UNIFIED.fact_hypercore_*`)

### Phase 1 Implementation (Current)
- **In scope:** EVM chains only (Ethereum, Base, Arbitrum, Optimism, Polygon, Avalanche, BNB Chain)
- **Deliverables:** 
  - Per-chain Gold tables for all EVM chains following identical contracts
  - `GOLD.UNIFIED` schema with union tables across all EVM chains
  - Output layer models demonstrating cross-EVM aggregations
- **Timeline:** Establish pattern with 3-5 EVM chains, then scale to remaining EVM ecosystem

**✅ Reference Implementation: Ethereum (COMPLETE)**

Location: `nextgen_dbt/models/chains/ethereum/`

**Structure (39 files):**
```
ethereum/
├── raw/ (5 views in RAW.ETHEREUM)
│   ├── ethereum_sources.yml
│   ├── raw_ethereum_event_logs.sql
│   ├── raw_ethereum_transactions.sql
│   ├── raw_ethereum_traces.sql
│   ├── raw_ethereum_blocks.sql
│   └── raw_ethereum_genesis_transactions.sql (parquet unpack)
│
├── bronze/ (5 incrementals in BRONZE.ETHEREUM)
│   ├── bronze_ethereum_events.sql (+ address norm + row_hash)
│   ├── bronze_ethereum_transactions.sql (+ address norm + row_hash)
│   ├── bronze_ethereum_traces.sql (+ address norm + row_hash)
│   ├── bronze_ethereum_blocks.sql (+ address norm + row_hash)
│   └── bronze_ethereum_genesis_transactions.sql (view, genesis handling)
│
├── silver/ (10 incrementals in SILVER.ETHEREUM + tests.yml)
│   ├── fact_ethereum_events.sql
│   ├── fact_ethereum_decoded_events.sql
│   ├── fact_ethereum_token_transfers.sql
│   ├── fact_ethereum_native_token_transfers.sql (includes genesis)
│   ├── fact_ethereum_transfers.sql
│   ├── fact_ethereum_address_credits.sql
│   ├── fact_ethereum_address_debits.sql
│   ├── fact_ethereum_address_balances.sql (NEW row_hash)
│   ├── fact_ethereum_transactions.sql
│   ├── fact_ethereum_blocks.sql
│   └── tests.yml
│
├── gold/ (7 incrementals in GOLD.ETHEREUM + tests.yml)
│   ├── fact_ethereum_events.sql
│   ├── fact_ethereum_decoded_events.sql
│   ├── fact_ethereum_token_transfers.sql
│   ├── fact_ethereum_transfers.sql
│   ├── fact_ethereum_address_balances.sql
│   ├── fact_ethereum_transactions.sql
│   ├── fact_ethereum_blocks.sql
│   └── tests.yml
│
└── README.md (complete documentation)
```

**GOLD.UNIFIED Tables (7 views in GOLD.UNIFIED):**
```
unified/
├── fact_evm_events.sql
├── fact_evm_decoded_events.sql
├── fact_evm_token_transfers.sql
├── fact_evm_transfers.sql
├── fact_evm_address_balances.sql
├── fact_evm_transactions.sql
├── fact_evm_blocks.sql
└── README.md
```

**OUTPUT.ETHEREUM (staged for Phase 2):**
```
outputs/ethereum/
├── dim_ethereum_contract_addresses.sql (contract discovery)
└── dim_ethereum_builder_tags.sql (MEV builder tags)
```

**Key Achievements:**
- ✅ Complete isolation (no cross-project refs)
- ✅ Address normalization in Bronze (all addresses lowercase)
- ✅ Row hashing in Bronze + selective Silver (address_balances)
- ✅ Genesis transactions integrated into native token transfers
- ✅ Schema consistency across all Gold tables (ready for cross-chain union)
- ✅ Comprehensive tests for Silver and Gold layers
- ✅ Full documentation (README + inline comments)

**Reusable for:** Base, Arbitrum, Optimism, Polygon, Avalanche, BNB Chain, and all future EVM chains

### Phase 2 Implementation (Future)
- **In scope:** Non-EVM chains (Hypercore/Hyperliquid, Solana, Cosmos)
- **Approach:** Follow same RAW → BRONZE → SILVER → GOLD layering, create VM-specific unified schemas (e.g., `GOLD.UNIFIED.fact_solana_*`)
- **Cross-VM unification:** Consider higher-level union tables that combine EVM + Hypercore + Solana when use cases warrant (e.g., `fact_all_chains_stablecoin_transfers`)


