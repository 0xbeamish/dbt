# Cross-Chain Unified Architecture

**Date:** 2026-01-12

**Note:** This document uses 3 chains (Ethereum, Kaia, Abstract) as examples. The architecture scales horizontally—new chains are added by creating their medallion pipeline and adding a `UNION ALL` block to the unified layer.

---

## Overview

After individual chains are processed through their medallion pipelines (Sources → Raw → Bronze → Silver → Gold), they are combined at the **Unified EVM Layer** for cross-chain analytics and bulk processing.

Each chain processes **independently** through its medallion pipeline, then combines via `UNION ALL` at the unified layer. Adding new chains requires no changes to existing chain processing.

---

## Data Flow Diagram

```mermaid
graph TD
    subgraph GOLD_LAYERS["GOLD LAYER: Per-Chain Incremental Tables (Example: 3 chains)"]
        G_ETH_EVT[gold_ethereum_events]
        G_ETH_TXN[gold_ethereum_transactions]
        G_ETH_TRC[gold_ethereum_traces]
        G_KAIA_EVT[gold_kaia_events]
        G_KAIA_TXN[gold_kaia_transactions]
        G_KAIA_TRC[gold_kaia_traces]
        G_ABS_EVT[gold_abstract_events]
        G_ABS_TXN[gold_abstract_transactions]
        G_ABS_TRC[gold_abstract_traces]
        G_MORE[... additional chains]
    end

    subgraph UNIFIED["UNIFIED EVM LAYER: Cross-Chain Combination"]
        U_EVT[fact_evm_events<br/>UNION ALL chains]
        U_TXN[fact_evm_transactions<br/>UNION ALL chains]
        U_TRC[fact_evm_traces<br/>UNION ALL chains]
    end

    subgraph DECODED["DECODED LAYER: UDF Processing"]
        D_EVT[fact_evm_decoded_events<br/>UDF + dimension join]
    end

    subgraph TRANSFERS["TRANSFER PIPELINE"]
        T_TOK[fact_evm_token_transfers<br/>ERC-20 transfers with pricing]
        T_NAT[fact_evm_native_transfers<br/>Native token transfers]
    end

    subgraph COMBINED["COMBINED TRANSFERS"]
        C_ALL[fact_evm_transfers<br/>UNION token + native]
    end

    subgraph BALANCES["BALANCE TRACKING"]
        B_CR[fact_evm_address_credits]
        B_DB[fact_evm_address_debits]
        B_BAL[agg_evm_address_balances<br/>Running balance calculation]
    end

    G_ETH_EVT --> U_EVT
    G_KAIA_EVT --> U_EVT
    G_ABS_EVT --> U_EVT

    G_ETH_TXN --> U_TXN
    G_KAIA_TXN --> U_TXN
    G_ABS_TXN --> U_TXN

    G_ETH_TRC --> U_TRC
    G_KAIA_TRC --> U_TRC
    G_ABS_TRC --> U_TRC

    U_EVT --> D_EVT
    D_EVT --> T_TOK
    T_TOK --> C_ALL
    U_TRC --> T_NAT
    T_NAT --> C_ALL

    C_ALL --> B_CR
    C_ALL --> B_DB
    B_CR --> B_BAL
    B_DB --> B_BAL

    style GOLD_LAYERS fill:#e3f2fd,stroke:#1565c0,stroke-width:2px
    style UNIFIED fill:#f3e5f5,stroke:#6a1b9a,stroke-width:2px
    style DECODED fill:#e1f5fe,stroke:#0277bd,stroke-width:2px
    style TRANSFERS fill:#e8f5e9,stroke:#2e7d32,stroke-width:2px
    style COMBINED fill:#fff9c4,stroke:#f57f17,stroke-width:2px
    style BALANCES fill:#fce4ec,stroke:#c2185b,stroke-width:2px
```

---

## Layer Responsibilities

| Layer | Purpose | Materialization | Key Pattern |
|-------|---------|----------------|-------------|
| **Gold (Per-Chain)** | Chain-specific tables | Incremental (merge) | Schema contract enforcement via `gold_columns()` / `gold_schema()` |
| **Unified EVM** | Cross-chain combination | Incremental tables | `UNION ALL` with chain-aware filtering |
| **Decoded** | Event log interpretation | Incremental table | UDF + dimension join |
| **Transfer Pipeline** | Progressive enrichment | Incremental tables | Standardize → Classify → Enrich |
| **Combined Transfers** | Token + native union | Incremental table | Unified transfer interface |
| **Balances** | Running balance tracking | Aggregate tables | Credits/debits → cumulative sum |

---

## Key Patterns

### 1. Chain-Aware Incremental Strategy

Unified layer uses `build_chain_date_cte_filter` macro:
- **New chains:** Full load automatically
- **Existing chains:** Hash-based incremental with lookback window
- **Independent processing:** Each chain filtered separately

### 2. UNION ALL Pattern (via build_evm_union_all_sql macro)

```sql
-- fact_evm_events.sql
select * from {{ ref("gold_ethereum_events") }}
where {{ build_chain_date_cte_filter(...) }}

UNION ALL

select * from {{ ref("gold_kaia_events") }}
where {{ build_chain_date_cte_filter(...) }}

UNION ALL

select * from {{ ref("gold_abstract_events") }}
where {{ build_chain_date_cte_filter(...) }}

-- To add a new chain (e.g., Base):
-- UNION ALL
-- select * from {{ ref("gold_base_events") }}
-- where {{ build_chain_date_cte_filter(...) }}
```

**Adding New Chains:**
1. Create medallion pipeline for new chain (Raw → Bronze → Silver → Gold)
2. Add single `UNION ALL` block to unified layer
3. Chain auto-detected by `build_chain_date_cte_filter` (full load on first run)
4. No changes to existing chains required

### 3. Transfer Pipeline

**Token Transfers** (`fact_evm_token_transfers`):
- Extract Transfer events from decoded events
- Join to pricing dimension for USD values
- Token metadata enrichment (symbol, decimals)
- **Hash:** Upstream + pricing enrichment
- **Volatility:** HIGH (daily price updates)

**Native Transfers** (`fact_evm_native_transfers`):
- Extract native value transfers from traces
- Include gas fee transfers
- Native token pricing via chain metadata
- **Volatility:** HIGH (daily price updates)

### 4. Bulk Processing Benefits

All chains processed together enables:
- **Single classification pass:** Protocol contracts dimension joined once
- **Unified pricing:** Token prices by chain applied in bulk
- **Consistent categorization:** Same logic across all chains
- **Efficient aggregation:** Cross-chain balances, reserves, supply metrics

---

## Change Isolation

### Pricing Update (Daily)
```
Pricing dimension updated
  ↓
fact_evm_token_transfers reprocessed (pricing enrichment)
  ↓
fact_evm_transfers reprocessed
  ↓
credits/debits/balances reprocessed
```

### Protocol Contracts Update (Monthly)
```
Protocol contracts dimension updated
  ↓
fact_evm_token_transfers reprocessed (classification)
  ↓
fact_evm_transfers → balances reprocessed
```

### New Chain Added (Horizontal Scaling)
```
1. Create medallion pipeline for new chain
   (sources → raw → bronze → silver → gold)
  ↓
2. Add UNION ALL block to fact_evm_events
   (single line: select * from gold_base_events)
  ↓
3. New chain auto-detected by build_chain_date_cte_filter
  ↓
4. Full load for new chain, incremental for existing chains
  ↓
5. No changes to existing ethereum/kaia/abstract processing
```

**Current chains:** 29 EVM chains across 4 providers (Goldsky, Flipside, Dune, SonarX)
**Cost per new chain:** Medallion pipeline + 1 UNION ALL line per unified model

> **Note:** The unified EVM layer (`models/chains/evm/_all/`) is `+enabled: true` in `dbt_project.yml`. The Core layer (`models/core/evm/`) is currently `+enabled: false`.

---

## Clustering Strategy

| Model | Clustering Keys | Rationale |
|-------|----------------|-----------|
| `fact_evm_events` | `[artemis_chain_id, block_date]` | Cross-chain queries filtered by chain + date |
| `fact_evm_decoded_events` | `[artemis_chain_id, block_date, contract_address]` | Event queries by chain/date/contract |
| `fact_evm_*_token_transfers` | `[artemis_chain_id, block_date]` | Transfer queries by chain + date |
| `agg_evm_address_balances` | `[artemis_chain_id, contract_address, address]` | Balance lookups by chain/token/address |

---

## Downstream Consumption

### Application-Specific Selections
```
agg_evm_address_balances (all chains, all tokens)
  ↓
  ├─→ Stablecoin metrics (filter: contract_address IN stablecoin_list)
  ├─→ DeFi protocol reserves (filter: is_reserve_address = true)
  ├─→ Bridge holdings (filter: address_type = 'bridge')
  └─→ Circulating supply (filter: NOT is_reserve_address)
```

### Example: Stablecoin Pipeline
```sql
-- Stablecoin-specific view
select *
from {{ ref("agg_evm_address_balances") }}
where contract_address in (
    select distinct contract_address
    from {{ ref("gold_protocol_contracts") }}
    where protocol_type = 'stablecoin'
)
```

---

## Related Documentation

- **Medallion Architecture:** See `MEDALLION_ARCHITECTURE.md`
- **Transfer Pipeline Details:** See `SCHEMA_REFERENCE.md` for Core layer table schemas
- **Design Decisions:** See `DESIGN_DECISIONS.md` for architectural rationale

---

**Last Updated:** 2026-03-16
