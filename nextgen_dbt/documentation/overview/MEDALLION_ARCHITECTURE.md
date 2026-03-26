# Medallion Architecture: Raw → Bronze → Silver → Gold

**Date:** 2026-01-12

**Note:** This document uses 3 chains (Ethereum, Kaia, Abstract) as examples. The architecture scales horizontally to support any number of EVM chains.

---

## Data Flow Diagram

```mermaid
graph TD
    subgraph SOURCES["EXTERNAL SOURCES"]
        SRC_ETH[Flipside Ethereum<br/>source definition]
        SRC_KAIA[Dune Kaia<br/>source definition]
        SRC_ABS[Goldsky Abstract<br/>source definition]
        SRC_MORE[... additional chains]
    end

    subgraph RAW["RAW LAYER: Type Enforcement & Schema Drift Prevention"]
        R_ETH_TXN[raw_ethereum_transactions]
        R_ETH_EVT[raw_ethereum_events]
        R_KAIA_TXN[raw_kaia_transactions]
        R_KAIA_EVT[raw_kaia_events]
        R_ABS_TXN[raw_abstract_transactions]
        R_ABS_EVT[raw_abstract_events]
        R_MORE[... additional chains]
    end

    subgraph BRONZE["BRONZE LAYER: Provider Normalization"]
        B_ETH_TXN[bronze_ethereum_transactions]
        B_ETH_EVT[bronze_ethereum_events]
        B_KAIA_TXN[bronze_kaia_transactions]
        B_KAIA_EVT[bronze_kaia_events]
        B_ABS_TXN[bronze_abstract_transactions]
        B_ABS_EVT[bronze_abstract_events]
        B_MORE[... additional chains]
    end

    subgraph SILVER["SILVER LAYER: Chain Standardization"]
        S_ETH_TXN[silver_ethereum_transactions]
        S_ETH_EVT[silver_ethereum_events]
        S_KAIA_TXN[silver_kaia_transactions]
        S_KAIA_EVT[silver_kaia_events]
        S_ABS_TXN[silver_abstract_transactions]
        S_ABS_EVT[silver_abstract_events]
        S_MORE[... additional chains]
    end

    subgraph GOLD["GOLD LAYER: Schema Contract (Incremental Merge)"]
        G_ETH_TXN[gold_ethereum_transactions<br/>INCREMENTAL]
        G_ETH_EVT[gold_ethereum_events<br/>INCREMENTAL]
        G_KAIA_TXN[gold_kaia_transactions<br/>INCREMENTAL]
        G_KAIA_EVT[gold_kaia_events<br/>INCREMENTAL]
        G_ABS_TXN[gold_abstract_transactions<br/>INCREMENTAL]
        G_ABS_EVT[gold_abstract_events<br/>INCREMENTAL]
        G_MORE[... additional chains]
    end

    SRC_ETH --> R_ETH_TXN
    SRC_ETH --> R_ETH_EVT
    SRC_KAIA --> R_KAIA_TXN
    SRC_KAIA --> R_KAIA_EVT
    SRC_ABS --> R_ABS_TXN
    SRC_ABS --> R_ABS_EVT

    R_ETH_TXN --> B_ETH_TXN
    R_ETH_EVT --> B_ETH_EVT
    R_KAIA_TXN --> B_KAIA_TXN
    R_KAIA_EVT --> B_KAIA_EVT
    R_ABS_TXN --> B_ABS_TXN
    R_ABS_EVT --> B_ABS_EVT

    B_ETH_TXN --> S_ETH_TXN
    B_ETH_EVT --> S_ETH_EVT
    B_KAIA_TXN --> S_KAIA_TXN
    B_KAIA_EVT --> S_KAIA_EVT
    B_ABS_TXN --> S_ABS_TXN
    B_ABS_EVT --> S_ABS_EVT

    S_ETH_TXN --> G_ETH_TXN
    S_ETH_EVT --> G_ETH_EVT
    S_KAIA_TXN --> G_KAIA_TXN
    S_KAIA_EVT --> G_KAIA_EVT
    S_ABS_TXN --> G_ABS_TXN
    S_ABS_EVT --> G_ABS_EVT

    style SOURCES fill:#fce4ec,stroke:#880e4f,stroke-width:2px
    style RAW fill:#ffebee,stroke:#c62828,stroke-width:2px
    style BRONZE fill:#fff3e0,stroke:#e65100,stroke-width:2px
    style SILVER fill:#e8f5e9,stroke:#2e7d32,stroke-width:2px
    style GOLD fill:#e3f2fd,stroke:#1565c0,stroke-width:2px
```

---

## Layer Responsibilities

| Layer | Purpose | Materialization | Key Transformations |
|-------|---------|----------------|---------------------|
| **SOURCES** | External data providers | External tables (source definitions) | None (provider-managed) |
| **RAW** | Schema drift prevention | Incremental tables | Explicit type casting, column listing |
| **BRONZE** | Provider normalization | Incremental tables | Type conversion, address lowercasing, hash computation |
| **SILVER** | Chain standardization | Incremental tables | Chain logic, clustering, provider unification |
| **GOLD** | Schema contract | Incremental (merge) | Hash-based change detection via `build_hash_based_filter()`, column definitions via `gold_columns()` / `gold_schema()` |

---

## Key Rules

1. **Schema enforcement:** RAW layer explicitly lists all columns to catch upstream schema drift
2. **Provider isolation:** All provider-specific logic stops at Bronze
3. **Incremental processing:** RAW, Bronze and Silver handle incremental loads (RAW: date-based, Bronze/Silver: hash-based)
4. **Gold as incremental:** Gold uses `materialized="incremental"` with `incremental_strategy="merge"` and hash-based change detection
5. **Hash propagation:** Bronze computes hash, Silver recomputes including upstream
6. **Address lowercasing:** Done once at Bronze for fast downstream joins
7. **Horizontal scalability:** Adding new chains requires only new medallion pipeline (no changes to existing chains)

---

## Layer-Specific Rules (CRITICAL)

### RAW Layer Rules

**Purpose:** Extract source data AS-IS with type enforcement. RAW is a mirror of the source with explicit types.

**ALLOWED:**
- Explicit type casting (e.g., `column::number(38,0)`)
- Column listing (every source column must be listed)
- Incremental filtering (`build_date_cte_filter` / `build_date_pred_filter`)
- Adding audit timestamps (`ingested_at`, `updated_at`)

**FORBIDDEN:**
- ❌ **NULL padding** - If source lacks a column, do NOT add `null::type as column_name` in RAW
- ❌ Column renames (e.g., `tx_hash as transaction_hash`)
- ❌ Address normalization (`LOWER()`)
- ❌ Unit conversions (e.g., Gwei to Wei)
- ❌ Computed columns (e.g., `block_timestamp::date as block_date`)
- ❌ Hash computations
- ❌ Joins to other tables

**REQUIRED:**
- ✅ Extract ALL columns from source (use `DESCRIBE TABLE` to verify)
- ✅ Include source audit columns if available (`inserted_timestamp`, `modified_timestamp`)
- ✅ Use explicit type casting on every column
- ✅ Document any columns that differ from reference chain

**Validation Query:**
```sql
-- Before writing RAW, run this to get actual source columns
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_transactions;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_event_logs;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_traces;
```

### Bronze Layer Rules

**Purpose:** Transform and normalize data. This is where provider-specific logic lives.

**ALLOWED:**
- All transformations
- Address normalization (`LOWER()`)
- Unit conversions (e.g., `gas_price * 1e9` for Flipside Gwei→Wei)
- Column renames (e.g., `tx_hash as transaction_hash`)
- Computed columns (e.g., `block_timestamp::date as block_date`)
- Hash computation (`md5(concat_ws(...))`)
- Cross join to `gold_chains_metadata` for chain identifiers
- **NULL padding for missing columns** (columns that exist in reference but not in source)

**FORBIDDEN:**
- Joins to fact/dimension tables (except `gold_chains_metadata`)
- Heavy business logic (belongs in Silver/Gold)

**NULL Padding Pattern:**
```sql
-- If source lacks EIP-4844 columns, NULL-pad them in Bronze:
null::variant as blob_versioned_hashes,
null::float as max_fee_per_blob_gas,
null::varchar(16777216) as blob_gas_used,
null::float as blob_gas_price,
```

**Documentation Requirement:** When NULL-padding columns, add a comment explaining why:
```sql
-- EIP-4844 blob columns - NULL for Optimism (not supported on OP-Stack)
null::variant as blob_versioned_hashes,
```

### Silver Layer Rules

**Purpose:** Chain standardization and enrichment. Combine multiple sources if needed.

**ALLOWED:**
- UNION ALL of Bronze tables (e.g., regular events + genesis events)
- Joins for enrichment (e.g., events to transactions for addresses)
- Minimal transformations

**FORBIDDEN:**
- Heavy transformations (should be done in Bronze)
- Provider-specific logic (should be done in Bronze)

### Gold Layer Rules

**Purpose:** Production-ready incremental tables with schema enforcement.

**ALLOWED:**
- Thin SELECT from Silver with hash-based change detection
- Column definitions via `gold_columns()` / `gold_schema()` macros
- Schema enforcement (identical columns across all chains for a given fact type)

**FORBIDDEN:**
- Heavy transformations
- Joins to other tables (except dimension lookups if needed)

---

## Related Documentation

- **Cross-Chain Unified Layer:** See `CROSS_CHAIN_UNIFIED_ARCHITECTURE.md`
- **Token Transfer Pipeline:** See `../archive/analyses/transfers/EVM_TRANSFER_PIPELINE_ARCHITECTURE_ANALYSIS.md`
- **Design Decisions:** See `DESIGN_DECISIONS.md`

---

**Last Updated:** 2026-03-25
