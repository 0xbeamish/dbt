# NextGen EVM Chain Fact Table Directory

> Generated: 2026-03-06 | Source row counts from Snowflake INFORMATION_SCHEMA (Flipside/Goldsky) + COUNT(*) (Dune views)
>
> One row per chain:fact_type. Sorted by source row count (descending) to surface the largest jobs first.
>
> **Note on Dune sources**: Dune tables (kaia, monad, sei, sonic) are views in `zksync_dune` — INFORMATION_SCHEMA shows no row counts.
> Counts were obtained via `SELECT COUNT(*)` queries and reflect the full view scan at query time.

## Column Reference

| Column | Description |
|---|---|
| **Chain** | Chain name |
| **Fact Type** | blocks, events, transactions, or traces |
| **Provider** | Upstream data vendor (Flipside, Goldsky, Dune) |
| **Source Rows** | Row count of the upstream source table |
| **WH (incr)** | Warehouse for daily incremental runs |
| **WH (burst)** | Warehouse for `--full-refresh` runs |
| **Cluster** | `cluster_by` at Gold layer |
| **Status** | Production deployment status |

All warehouse names follow `NEXTGEN_{CHAIN}_{SIZE}`.

---

## Full Inventory (sorted by source rows descending)

| Chain | Fact Type | Provider | Source Table | Source Rows | WH (incr) | WH (burst) | Cluster | Status |
|-------|-----------|----------|-------------|-------------|-----------|------------|---------|--------|
| base | traces | Flipside | `BASE_FLIPSIDE.CORE.FACT_TRACES` | 134.0B | MEDIUM | 3XL | block_date | Active |
| bsc | traces | Flipside | `BSC_FLIPSIDE.CORE.FACT_TRACES` | 113.6B | MEDIUM | 3XL | **NONE** | Active |
| polygon | traces | Flipside | `POLYGON_FLIPSIDE.CORE.FACT_TRACES` | 78.9B | LARGE | 3XL | block_date | Active |
| optimism | traces | Flipside | `OPTIMISM_FLIPSIDE.CORE.FACT_TRACES` | 51.8B | LARGE | 3XL | **NONE** | Active |
| bsc | events | Flipside | `BSC_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 44.5B | MEDIUM | 2XL | block_date | Active |
| polygon | events | Flipside | `POLYGON_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 39.0B | MEDIUM | 2XL | block_date | Active |
| arbitrum | traces | Flipside | `ARBITRUM_FLIPSIDE.CORE.FACT_TRACES` | 38.8B | MEDIUM | 2XL | **NONE** | Active |
| worldchain | traces | Goldsky | `LANDING_DB...RAW_WORLDCHAIN_TRACES_PARQUET` | 31.0B | LARGE | 3XL | **NONE** | Active |
| kaia | traces | Dune | `ZKSYNC_DUNE.KAIA.TRACES` | 25.5B | SMALL | XL | block_date | Active |
| celo | traces | Goldsky | `LANDING_DB...RAW_CELO_TRACES_PARQUET` | 23.0B | LARGE | 3XL | block_date | Active |
| base | events | Flipside | `BASE_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 21.7B | MEDIUM | 2XL | block_date | Active |
| ethereum | traces | Flipside | `ETHEREUM_FLIPSIDE.CORE.FACT_TRACES` | 16.1B | SMALL | XL | block_date | Active |
| plasma | traces | Goldsky | `LANDING_DB...RAW_PLASMA_TRACES_PARQUET` | 14.7B | MEDIUM | 2XL | block_date | Active |
| tron | transactions | SonarX | `SONARX_TRON.TRON_SHARE.TRANSACTIONS` | 13.0B | MEDIUM | 2XL | block_date | Disabled |
| bsc | transactions | Flipside | `BSC_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 11.7B | SMALL | XL | block_date | Active |
| ink | traces | Goldsky | `LANDING_DB...RAW_INK_TRACES_PARQUET` | 10.9B | SMALL | XL | block_date | Active |
| avalanche | traces | Flipside | `AVALANCHE_FLIPSIDE.CORE.FACT_TRACES` | 10.4B | SMALL | XL | block_date | Active |
| unichain | traces | Goldsky | `LANDING_DB...RAW_UNICHAIN_TRACES_PARQUET` | 8.6B | MEDIUM | 2XL | block_date | Active |
| sonic | traces | Dune | `ZKSYNC_DUNE.SONIC.TRACES` | 7.4B | SMALL | XL | block_date | Active |
| worldchain | events | Goldsky | `LANDING_DB...RAW_WORLDCHAIN_LOGS_PARQUET` | 7.0B | MEDIUM | XL | block_date | Active |
| arbitrum | events | Flipside | `ARBITRUM_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 6.9B | MEDIUM | 2XL | block_date | Active |
| berachain | events | Goldsky | `LANDING_DB...RAW_BERACHAIN_LOGS_PARQUET` | 6.8B | SMALL | XL | block_date | Active |
| optimism | events | Flipside | `OPTIMISM_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 6.8B | SMALL | XL | block_date | Active |
| polygon | transactions | Flipside | `POLYGON_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 6.6B | SMALL | XL | block_date | Active |
| ethereum | events | Flipside | `ETHEREUM_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 6.4B | SMALL | XL | block_date | Active |
| celo | events | Goldsky | `LANDING_DB...RAW_CELO_LOGS_PARQUET` | 6.0B | SMALL | XL | block_date | Active |
| base | transactions | Flipside | `BASE_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 5.8B | SMALL | XL | block_date | Active |
| sei | traces | Dune | `ZKSYNC_DUNE.SEI.TRACES` | 5.3B | SMALL | XL | block_date | Active |
| tron | events | SonarX | `SONARX_TRON.TRON_SHARE.TOKEN_TRANSFERS` | 4.8B | MEDIUM | XL | block_date | Disabled |
| kaia | events | Dune | `ZKSYNC_DUNE.KAIA.LOGS` | 4.0B | SMALL | XL | block_date | Active |
| ethereum | transactions | Flipside | `ETHEREUM_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 3.3B | SMALL | XL | block_date | Active |
| monad | traces | Dune | `ZKSYNC_DUNE.MONAD.TRACES` | 3.1B | SMALL | XL | block_date | Active |
| avalanche | events | Flipside | `AVALANCHE_FLIPSIDE.CORE.FACT_EVENT_LOGS` | 2.8B | SMALL | XL | block_date | Active |
| kaia | transactions | Dune | `ZKSYNC_DUNE.KAIA.TRANSACTIONS` | 2.8B | SMALL | XL | block_date | Active |
| arbitrum | transactions | Flipside | `ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 2.4B | SMALL | XL | block_date | Active |
| plasma | events | Goldsky | `LANDING_DB...RAW_PLASMA_LOGS_PARQUET` | 2.3B | SMALL | XL | block_date | Active |
| hyperevm | traces | Goldsky | `LANDING_DB...RAW_HYPEREVM_TRACES_PARQUET` | 2.1B | SMALL | XL | block_date | Active |
| sei | events | Dune | `ZKSYNC_DUNE.SEI.LOGS` | 1.6B | SMALL | XL | block_date | Active |
| linea | events | Goldsky | `LANDING_DB...RAW_LINEA_LOGS_PARQUET` | 1.5B | SMALL | XL | block_date | Active |
| abstract | events | Goldsky | `LANDING_DB...RAW_ABSTRACT_LOGS_PARQUET` | 1.2B | SMALL | XL | block_date | Active |
| sonic | events | Dune | `ZKSYNC_DUNE.SONIC.LOGS` | 1.2B | SMALL | XL | block_date | Active |
| berachain | transactions | Goldsky | `LANDING_DB...RAW_BERACHAIN_TRANSACTIONS_PARQUET` | 1.2B | SMALL | XL | block_date | Active |
| celo | transactions | Goldsky | `LANDING_DB...RAW_CELO_TRANSACTIONS_PARQUET` | 1.2B | SMALL | XL | block_date | Active |
| soneium | events | Goldsky | `LANDING_DB...RAW_SONEIUM_LOGS_PARQUET` | 1.1B | SMALL | XL | block_date | Active |
| avalanche | transactions | Flipside | `AVALANCHE_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 1.1B | SMALL | XL | block_date | Active |
| optimism | transactions | Flipside | `OPTIMISM_FLIPSIDE.CORE.FACT_TRANSACTIONS` | 1.0B | SMALL | XL | block_date | Active |
| sei | transactions | Dune | `ZKSYNC_DUNE.SEI.TRANSACTIONS` | 748.2M | SMALL | XL | block_date | Active |
| worldchain | transactions | Goldsky | `LANDING_DB...RAW_WORLDCHAIN_TRANSACTIONS_PARQUET` | 649.6M | SMALL | XL | block_date | Active |
| monad | events | Dune | `ZKSYNC_DUNE.MONAD.LOGS` | 623.8M | SMALL | XL | block_date | Active |
| soneium | transactions | Goldsky | `LANDING_DB...RAW_SONEIUM_TRANSACTIONS_PARQUET` | 577.7M | SMALL | XL | block_date | Active |
| tempo | transactions | Goldsky | `LANDING_DB...RAW_TEMPO_ANDANTINO_TRANSACTIONS_PARQUET` | 576.1M | SMALL | XL | block_date | Active |
| plasma | transactions | Goldsky | `LANDING_DB...RAW_PLASMA_TRANSACTIONS_PARQUET` | 551.6M | SMALL | XL | block_date | Active |
| hyperevm | events | Goldsky | `LANDING_DB...RAW_HYPEREVM_LOGS_PARQUET` | 476.6M | SMALL | XL | block_date | Active |
| arbitrum | blocks | Flipside | `ARBITRUM_FLIPSIDE.CORE.FACT_BLOCKS` | 437.6M | SMALL | XL | block_date | Active |
| unichain | events | Goldsky | `LANDING_DB...RAW_UNICHAIN_LOGS_PARQUET` | 405.4M | MEDIUM | 2XL | block_date | Active |
| unichain | transactions | Goldsky | `LANDING_DB...RAW_UNICHAIN_TRANSACTIONS_PARQUET` | 396.2M | MEDIUM | 2XL | block_date | Active |
| linea | traces | Goldsky | `LANDING_DB...RAW_LINEA_TRACES_PARQUET` | 292.9M | SMALL | XL | block_date | Active |
| ink | events | Goldsky | `LANDING_DB...RAW_INK_LOGS_PARQUET` | 230.1M | SMALL | XL | block_date | Active |
| ink | transactions | Goldsky | `LANDING_DB...RAW_INK_TRANSACTIONS_PARQUET` | 230.9M | SMALL | XL | block_date | Active |
| kaia | blocks | Dune | `ZKSYNC_DUNE.KAIA.BLOCKS` | 210.3M | SMALL | XL | block_date | Active |
| plume | events | Goldsky | `LANDING_DB...RAW_PLUME_MAINNET_LOGS_PARQUET` | 206.5M | SMALL | XL | block_date | Active |
| abstract | transactions | Goldsky | `LANDING_DB...RAW_ABSTRACT_TRANSACTIONS_PARQUET` | 194.1M | SMALL | XL | block_date | Active |
| monad | transactions | Dune | `ZKSYNC_DUNE.MONAD.TRANSACTIONS` | 186.4M | SMALL | XL | block_date | Active |
| sonic | transactions | Dune | `ZKSYNC_DUNE.SONIC.TRANSACTIONS` | 185.7M | SMALL | XL | block_date | Active |
| story | events | Goldsky | `LANDING_DB...RAW_STORY_LOGS_PARQUET` | 158.2M | SMALL | XL | block_date | Active |
| optimism | blocks | Flipside | `OPTIMISM_FLIPSIDE.CORE.FACT_BLOCKS` | 148.4M | SMALL | XL | block_date | Active |
| plume | transactions | Goldsky | `LANDING_DB...RAW_PLUME_MAINNET_TRANSACTIONS_PARQUET` | 147.9M | SMALL | XL | block_date | Active |
| story | transactions | Goldsky | `LANDING_DB...RAW_STORY_TRANSACTIONS_PARQUET` | 130.4M | SMALL | XL | block_date | Active |
| hyperevm | transactions | Goldsky | `LANDING_DB...RAW_HYPEREVM_TRANSACTIONS_PARQUET` | 124.8M | SMALL | XL | block_date | Active |
| sei | blocks | Dune | `ZKSYNC_DUNE.SEI.BLOCKS` | 117.0M | SMALL | XL | block_date | Active |
| bsc | blocks | Flipside | `BSC_FLIPSIDE.CORE.FACT_BLOCKS` | 84.3M | SMALL | XL | block_date | Active |
| polygon | blocks | Flipside | `POLYGON_FLIPSIDE.CORE.FACT_BLOCKS` | 83.7M | SMALL | XL | block_date | Active |
| tron | blocks | SonarX | `SONARX_TRON.TRON_SHARE.BLOCKS` | 80.7M | MEDIUM | XL | block_date | Disabled |
| avalanche | blocks | Flipside | `AVALANCHE_FLIPSIDE.CORE.FACT_BLOCKS` | 79.4M | SMALL | XL | block_date | Active |
| berachain | blocks | Goldsky | `LANDING_DB...RAW_BERACHAIN_BLOCKS_PARQUET` | 78.4M | SMALL | XL | block_date | Active |
| celo | blocks | Goldsky | `LANDING_DB...RAW_CELO_BLOCKS_PARQUET` | 66.6M | SMALL | XL | block_date | Active |
| sonic | blocks | Dune | `ZKSYNC_DUNE.SONIC.BLOCKS` | 64.2M | SMALL | XL | block_date | Active |
| monad | blocks | Dune | `ZKSYNC_DUNE.MONAD.BLOCKS` | 58.7M | SMALL | XL | block_date | Active |
| linea | blocks | Goldsky | `LANDING_DB...RAW_LINEA_BLOCKS_PARQUET` | 54.2M | SMALL | XL | block_date | Active |
| plume | blocks | Goldsky | `LANDING_DB...RAW_PLUME_MAINNET_BLOCKS_PARQUET` | 52.6M | SMALL | XL | block_date | Active |
| abstract | blocks | Goldsky | `LANDING_DB...RAW_ABSTRACT_BLOCKS_PARQUET` | 49.1M | SMALL | XL | block_date | Active |
| plasma | blocks | Goldsky | `LANDING_DB...RAW_PLASMA_BLOCKS_PARQUET` | 44.5M | SMALL | XL | block_date | Active |
| base | blocks | Flipside | `BASE_FLIPSIDE.CORE.FACT_BLOCKS` | 42.9M | SMALL | XL | block_date | Active |
| unichain | blocks | Goldsky | `LANDING_DB...RAW_UNICHAIN_BLOCKS_PARQUET` | 41.7M | MEDIUM | 2XL | block_date | Active |
| ink | blocks | Goldsky | `LANDING_DB...RAW_INK_BLOCKS_PARQUET` | 39.0M | SMALL | XL | block_date | Active |
| hyperevm | blocks | Goldsky | `LANDING_DB...RAW_HYPEREVM_BLOCKS_PARQUET` | 28.7M | SMALL | XL | block_date | Active |
| codex | traces | Goldsky | `LANDING_DB...RAW_CODEX_TRACES_PARQUET` | 28.9M | SMALL | XL | block_date | Active |
| worldchain | blocks | Goldsky | `LANDING_DB...RAW_WORLDCHAIN_BLOCKS_PARQUET` | 25.2M | SMALL | XL | block_date | Active |
| ethereum | blocks | Flipside | `ETHEREUM_FLIPSIDE.CORE.FACT_BLOCKS` | 24.6M | SMALL | XL | block_date | Active |
| codex | blocks | Goldsky | `LANDING_DB...RAW_CODEX_BLOCKS_PARQUET` | 18.8M | SMALL | XL | block_date | Active |
| story | blocks | Goldsky | `LANDING_DB...RAW_STORY_BLOCKS_PARQUET` | 14.7M | SMALL | XL | block_date | Active |
| codex | transactions | Goldsky | `LANDING_DB...RAW_CODEX_TRANSACTIONS_PARQUET` | 14.4M | SMALL | XL | block_date | Active |
| tempo | transactions | Goldsky | `LANDING_DB...RAW_TEMPO_TRANSACTIONS_PARQUET` | 7.8M | SMALL | XL | block_date | Active |
| tempo | blocks | Goldsky | `LANDING_DB...RAW_TEMPO_BLOCKS_PARQUET` | 7.7M | SMALL | XL | block_date | Active |

| linea | transactions | Goldsky | `LANDING_DB...RAW_LINEA_TRANSACTIONS_PARQUET` | 1.0M | SMALL | XL | block_date | Active (backfill pending) |
| tempo | events | Goldsky | `LANDING_DB...RAW_TEMPO_LOGS_PARQUET` | 153.8K | SMALL | XL | block_date | Active |

| codex | events | Goldsky | `LANDING_DB...RAW_CODEX_LOGS_PARQUET` | 50.1K | SMALL | XL | block_date | Active |

---

## Key Chains — Active Status

| Chain | In dbt_project.yml? | Enabled? | Running in Prod? |
|-------|---------------------|----------|------------------|
| **abstract** | Yes | Yes | Active |
| **arbitrum** | Yes | Yes | Active |
| **avalanche** | Yes | Yes | Active |
| **base** | Yes | Yes | Active |
| **berachain** | Yes | Yes | Active |
| **bsc** | Yes | Yes | Active |
| **celo** | Yes | Yes | Active |
| **codex** | Yes | Yes | Active |
| **ethereum** | Yes | Yes | Active |
| **hyperevm** | Yes | Yes | Active |
| **ink** | Yes | Yes | Active |
| **kaia** | Yes | Yes | Active |
| **monad** | Yes | Yes | Active |
| **polygon** | Yes | Yes | Active |
| **sei** | Yes | Yes | Active |
| **sonic** | Yes | Yes | Active |
| **story** | Yes | Yes | Active |

---

## Sizing Guidance

### Jobs That Likely Need Upsized Warehouses

Source rows > 10B are candidates for MEDIUM/2XL+ (currently arbitrum, bsc, polygon events+traces use this tier):

| Chain | Fact Type | Source Rows | Current WH | Flag |
|-------|-----------|-------------|-----------|------|
| base | traces | 134.0B | MEDIUM/3XL | Already upsized |
| bsc | traces | 113.6B | MEDIUM/3XL | Already upsized |
| polygon | traces | 78.9B | LARGE/3XL | Already upsized |
| optimism | traces | 51.8B | LARGE/3XL | Upsized (was MEDIUM/2XL), cluster_by removed |
| bsc | events | 44.5B | MEDIUM/2XL | Already upsized |
| polygon | events | 39.0B | MEDIUM/2XL | Already upsized |
| arbitrum | traces | 38.8B | MEDIUM/2XL | Already upsized |
| worldchain | traces | 31.0B | LARGE/3XL | Upsized: MEDIUM failed incremental MERGE (PR #3258) |
| base | events | 21.7B | MEDIUM/2XL | Already upsized |
| kaia | traces | 25.5B | SMALL/XL | **Consider upsizing** |
| celo | traces | 23.0B | LARGE/3XL | Upsized from MEDIUM/2XL due to 15-17 TB spillage on full-refresh |
| ethereum | traces | 16.1B | SMALL/XL | **Consider upsizing** |
| plasma | traces | 14.7B | MEDIUM/2XL | Already upsized |
| bsc | transactions | 11.7B | SMALL/XL | **Consider upsizing** |
| ink | traces | 10.9B | SMALL/XL | **Consider upsizing** |
| avalanche | traces | 10.4B | SMALL/XL | **Consider upsizing** |

### Warehouse Sizing Reference

All gold models use `dynamic_warehouse_prehook(small, large)` as a `pre_hook`:

- **Incremental runs**: Uses the `small` warehouse (SMALL or MEDIUM)
- **Full refresh** (`--full-refresh`): Scales up to the `large` warehouse (XL, 2XL, or 3XL)
- **Test mode** (`--vars '{"test_mode": true}'`): Forces SMALL regardless
- **Override** (`--vars '{"override_warehouse": "WH_NAME"}'`): Bypasses all logic

---

## Provider Summary

### Flipside (8 chains)

- **Source pattern**: `{CHAIN}_FLIPSIDE.CORE.FACT_{BLOCKS,EVENT_LOGS,TRANSACTIONS,TRACES}`
- **Chains**: ethereum, arbitrum, optimism, polygon, avalanche, base, bsc, gnosis
- **Notes**: Dedicated Snowflake database per chain. Gnosis disabled (Flipside dropped data source).

### Goldsky (14 chains)

- **Source pattern**: `LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{TYPE}_PARQUET`
- **Chains**: abstract, berachain, celo, codex, hyperevm, ink, linea, plasma, plume, soneium, story, tempo, unichain, worldchain
- **Notes**: Shared landing database. RAW layer extracts from `parquet_raw` JSON column.

### Dune (4 chains)

- **Source pattern**: `ZKSYNC_DUNE.{CHAIN}.{BLOCKS,TRANSACTIONS,LOGS,TRACES}`
- **Chains**: kaia, monad, sei, sonic
- **Notes**: Shared `zksync_dune` database with chain-specific schemas.

### SonarX (1 chain)

- **Source pattern**: `SONARX_TRON.TRON_SHARE.{BLOCKS,TRANSACTIONS,TOKEN_TRANSFERS}`
- **Chains**: tron
- **Notes**: Imported Sonarverse data share. No events/logs table — TOKEN_TRANSFERS serves as events source via Silver mapping. No traces.

---

## Anomalies

1. **BSC traces** — gold model has `cluster_by` intentionally removed (commit `3b3a76efb`); Gold uses 2XL while RAW/Bronze use 3XL
2. **Arbitrum traces** — gold model also has no `cluster_by` (same pattern as BSC)
3. **Monad** — only chain with no Silver layer (Bronze feeds directly to Gold)
4. **Soneium** — missing blocks and traces source parquets (only events + transactions)
5. **Plume** — no traces (only blocks, events, transactions at Gold)
6. **Linea transactions** — only 903K source rows (anomalously low vs 1.5B events); likely a data issue
7. **Tron** — first SonarX provider chain; no traces, no base events table (token transfers serve as events via Silver mapping)
7. **All chains now have `dbt_project.yml` entries** — bsc, polygon, avalanche, worldchain, plume, plasma were added in PR #3198
