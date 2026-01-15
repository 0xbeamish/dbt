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

    subgraph GOLD["GOLD LAYER: Schema Contract Views"]
        G_ETH_TXN[gold_ethereum_transactions<br/>VIEW]
        G_ETH_EVT[gold_ethereum_events<br/>VIEW]
        G_KAIA_TXN[gold_kaia_transactions<br/>VIEW]
        G_KAIA_EVT[gold_kaia_events<br/>VIEW]
        G_ABS_TXN[gold_abstract_transactions<br/>VIEW]
        G_ABS_EVT[gold_abstract_events<br/>VIEW]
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
| **GOLD** | Schema contract | Views | None (pure passthrough) |

---

## Key Rules

1. **Schema enforcement:** RAW layer explicitly lists all columns to catch upstream schema drift
2. **Provider isolation:** All provider-specific logic stops at Bronze
3. **Incremental processing:** RAW, Bronze and Silver handle incremental loads (RAW: date-based, Bronze/Silver: hash-based)
4. **Gold as views:** No materialization at Gold, just schema enforcement (**likely rethinking this**)
5. **Hash propagation:** Bronze computes hash, Silver recomputes including upstream
6. **Address lowercasing:** Done once at Bronze for fast downstream joins
7. **Horizontal scalability:** Adding new chains requires only new medallion pipeline (no changes to existing chains)

---

## Related Documentation

- **Cross-Chain Unified Layer:** See `CROSS_CHAIN_UNIFIED_ARCHITECTURE.md`
- **Token Transfer Pipeline:** See `../analyses/transfers/EVM_TRANSFER_PIPELINE_ARCHITECTURE_ANALYSIS.md`
- **Design Decisions:** See `DESIGN_DECISIONS.md`

---

**Last Updated:** 2026-01-12
