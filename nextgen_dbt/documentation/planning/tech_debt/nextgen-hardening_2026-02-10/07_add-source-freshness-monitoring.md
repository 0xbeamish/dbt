# Phase 7: Add Source Freshness Monitoring

**PR Title:** `feat: add source freshness checks to all external data sources`
**Risk Level:** Low
**Estimated Effort:** 1-2 hours
**Files Modified:** ~10 source YAML files

## Items Addressed
- TD-13: Zero source freshness checks across 71 YAML files

## Dependencies
- **Depends on:** Nothing (parallel-safe)
- **Blocks:** Nothing

---

## Background: dbt Source Freshness

dbt source freshness is a built-in feature that monitors whether upstream data is arriving on schedule. It works by querying a timestamp column in each source table and comparing the most recent value against configurable thresholds.

**How it works:**

1. You add a `freshness` block and `loaded_at_field` to a source definition in YAML.
2. When you run `dbt source freshness`, dbt executes a `SELECT max(<loaded_at_field>)` query against each configured source table.
3. It compares the result to the current time and reports:
   - **Pass** -- the most recent row is within the `warn_after` threshold.
   - **Warn** -- the most recent row is older than `warn_after` but within `error_after`.
   - **Error** -- the most recent row is older than `error_after`.

**Key YAML syntax:**
```yaml
sources:
  - name: MY_SOURCE
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "block_timestamp"  # column dbt will MAX() on
    tables:
      - name: my_table
```

The `freshness` and `loaded_at_field` can be set at the source level (applies to all tables) or overridden per table. A table can opt out by setting `freshness: null`.

---

## Freshness Strategy

### Choosing `loaded_at_field`

The `loaded_at_field` must be a column that exists **on the source table itself** (not on a downstream model). dbt runs a raw `SELECT max(<loaded_at_field>)` query directly against the source. The column names differ by data provider:

| Provider | Source Type | `loaded_at_field` | Notes |
|----------|-----------|-------------------|-------|
| Flipside | `fact_blocks`, `fact_event_logs`, `fact_transactions`, `fact_traces` | `block_timestamp` | Timestamp column on all Flipside core tables |
| Dune | `blocks` | `TIME` | Dune blocks use `TIME` (timestamp) |
| Dune | `transactions`, `logs`, `traces` | `BLOCK_TIME` | Dune non-block tables use `BLOCK_TIME` |
| Goldsky (PROD_LANDING) | `raw_*_parquet` | `_load_timestamp_utc` | Snowpipe metadata column on all landing parquet tables |
| CoinGecko (PROD_LANDING) | `raw_coingecko_token_data`, `raw_coingecko_token_metadata`, etc. | `extraction_date` | Date column from the extraction pipeline |
| Artemis (DLT) | `financial_metrics` | `extraction_timestamp` | Timestamp written by DLT extraction pipeline |
| S&P CapIQ | `CIQ*` tables | N/A | Third-party Snowflake share -- no reliable timestamp column; skip |
| Cybersyn | `SEC_CORPORATE_REPORT_ITEM_ATTRIBUTES` | N/A | Third-party Snowflake share -- no reliable timestamp column; skip |
| Legacy (PC_DBT_DB.PROD) | `fact_*` tables | N/A | Internal validation tables -- freshness not meaningful; skip |

### Choosing Thresholds

Blockchain data pipelines have natural latency depending on the provider and extraction method. The thresholds below are intentionally generous to avoid false alarms while still catching genuine outages:

| Data Category | `warn_after` | `error_after` | Rationale |
|--------------|-------------|--------------|-----------|
| Flipside chain data | 24 hours | 72 hours | Flipside typically delivers within hours, but occasional multi-day delays happen during reprocessing |
| Dune chain data | 24 hours | 72 hours | Same reasoning as Flipside |
| Goldsky chain data (parquet) | 24 hours | 72 hours | Goldsky streams data via Snowpipe; delays are rare but possible |
| CoinGecko price data | 48 hours | 120 hours (5 days) | Daily extraction cadence; weekends can cause gaps |
| CoinGecko token metadata | 48 hours | 120 hours (5 days) | Same as price data |
| Artemis financial extraction | 7 days (168 hours) | 30 days (720 hours) | Financial data extracted on irregular schedule (tied to earnings releases) |

### Sources to Skip (No Freshness)

These sources should NOT get freshness checks:

1. **`capiq_sources.yml`** (`SPGLOBAL_XPRESSFEED`, `SPG_CLONE_XPRESSFEED`) -- Third-party Snowflake data share with no reliable timestamp column on the raw tables. These are reference/financial tables without a consistent "when was this row loaded" field.
2. **`cybersyn_sources.yml`** (`CYBERSYN_SEC`) -- Third-party Snowflake Marketplace share; same issue.
3. **`legacy_sources.yml`** (`LEGACY_PROD`) -- These are internal validation references pointing at `PC_DBT_DB.PROD`. They are outputs of our own pipeline, not external ingestion sources. Freshness monitoring on these would be circular.
4. **Genesis/static landing tables** (e.g., `raw_ethereum_genesis_transactions_parquet`, Optimism genesis stablecoin balances) -- These are one-time historical loads that will never update. Adding freshness would cause permanent errors.

---

## Changes

### File 1: `ethereum_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/ethereum/flipside/raw/ethereum_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: ETHEREUM_FLIPSIDE
    database: ethereum_flipside
    schema: core
    description: "Flipside Ethereum core tables"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from Ethereum"
      - name: fact_transactions
        description: "Raw transaction data from Ethereum"
      - name: fact_traces
        description: "Raw internal transaction traces from Ethereum"
      - name: fact_blocks
        description: "Raw block data from Ethereum"

  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_ethereum_genesis_transactions_parquet
        description: "Parquet source for Ethereum genesis transactions (used in native token transfers)"
```

#### After:
```yaml
version: 2

sources:
  - name: ETHEREUM_FLIPSIDE
    database: ethereum_flipside
    schema: core
    description: "Flipside Ethereum core tables"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "block_timestamp"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from Ethereum"
      - name: fact_transactions
        description: "Raw transaction data from Ethereum"
      - name: fact_traces
        description: "Raw internal transaction traces from Ethereum"
      - name: fact_blocks
        description: "Raw block data from Ethereum"

  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_ethereum_genesis_transactions_parquet
        description: "Parquet source for Ethereum genesis transactions (used in native token transfers)"
        freshness: null
```

**What changed:**
- Added `freshness` and `loaded_at_field: "block_timestamp"` to the `ETHEREUM_FLIPSIDE` source. All four Flipside tables (`fact_event_logs`, `fact_transactions`, `fact_traces`, `fact_blocks`) share the `block_timestamp` column, so the source-level config applies to all.
- Added `freshness: null` to `raw_ethereum_genesis_transactions_parquet` to explicitly opt out (it is a one-time historical load that will never update).

---

### File 2: `bsc_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/bsc/flipside/raw/bsc_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: BSC_FLIPSIDE
    database: bsc_flipside
    schema: core
    description: "Flipside BSC (BNB Smart Chain) core tables"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from BSC"
      - name: fact_transactions
        description: "Raw transaction data from BSC"
      - name: fact_traces
        description: "Raw internal transaction traces from BSC"
      - name: fact_blocks
        description: "Raw block data from BSC"
```

#### After:
```yaml
version: 2

sources:
  - name: BSC_FLIPSIDE
    database: bsc_flipside
    schema: core
    description: "Flipside BSC (BNB Smart Chain) core tables"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "block_timestamp"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from BSC"
      - name: fact_transactions
        description: "Raw transaction data from BSC"
      - name: fact_traces
        description: "Raw internal transaction traces from BSC"
      - name: fact_blocks
        description: "Raw block data from BSC"
```

**What changed:** Added `freshness` and `loaded_at_field: "block_timestamp"` at source level.

---

### File 3: `avalanche_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/avalanche/flipside/raw/avalanche_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: AVALANCHE_FLIPSIDE
    database: avalanche_flipside
    schema: core
    description: "Flipside Avalanche C-Chain core tables"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from Avalanche"
      - name: fact_transactions
        description: "Raw transaction data from Avalanche"
      - name: fact_traces
        description: "Raw internal transaction traces from Avalanche"
      - name: fact_blocks
        description: "Raw block data from Avalanche"
```

#### After:
```yaml
version: 2

sources:
  - name: AVALANCHE_FLIPSIDE
    database: avalanche_flipside
    schema: core
    description: "Flipside Avalanche C-Chain core tables"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "block_timestamp"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from Avalanche"
      - name: fact_transactions
        description: "Raw transaction data from Avalanche"
      - name: fact_traces
        description: "Raw internal transaction traces from Avalanche"
      - name: fact_blocks
        description: "Raw block data from Avalanche"
```

**What changed:** Added `freshness` and `loaded_at_field: "block_timestamp"` at source level.

---

### File 4: `optimism_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/optimism/flipside/raw/optimism_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: OPTIMISM_FLIPSIDE
    database: optimism_flipside
    schema: core
    description: "Flipside Optimism core tables"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from Optimism"
      - name: fact_transactions
        description: "Raw transaction data from Optimism"
      - name: fact_traces
        description: "Raw internal transaction traces from Optimism"
      - name: fact_blocks
        description: "Raw block data from Optimism"

  - name: OPTIMISM_GENESIS_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Genesis stablecoin balances from Optimism regenesis event (2021-11-11)"
    tables:
      - name: raw_optimism_genesis_dai_stablecoin_balances
        description: "Genesis DAI balances at Optimism mainnet launch"
      - name: raw_optimism_genesis_usdce_stablecoin_balances
        description: "Genesis USDC.e (bridged) balances at Optimism mainnet launch"
      - name: raw_optimism_genesis_usdt_stablecoin_balances
        description: "Genesis USDT balances at Optimism mainnet launch"
      - name: raw_optimism_genesis_s_usd_stablecoin_balances
        description: "Genesis sUSD balances at Optimism mainnet launch"
```

#### After:
```yaml
version: 2

sources:
  - name: OPTIMISM_FLIPSIDE
    database: optimism_flipside
    schema: core
    description: "Flipside Optimism core tables"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "block_timestamp"
    tables:
      - name: fact_event_logs
        description: "Raw EVM event logs from Optimism"
      - name: fact_transactions
        description: "Raw transaction data from Optimism"
      - name: fact_traces
        description: "Raw internal transaction traces from Optimism"
      - name: fact_blocks
        description: "Raw block data from Optimism"

  - name: OPTIMISM_GENESIS_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Genesis stablecoin balances from Optimism regenesis event (2021-11-11)"
    tables:
      - name: raw_optimism_genesis_dai_stablecoin_balances
        description: "Genesis DAI balances at Optimism mainnet launch"
        freshness: null
      - name: raw_optimism_genesis_usdce_stablecoin_balances
        description: "Genesis USDC.e (bridged) balances at Optimism mainnet launch"
        freshness: null
      - name: raw_optimism_genesis_usdt_stablecoin_balances
        description: "Genesis USDT balances at Optimism mainnet launch"
        freshness: null
      - name: raw_optimism_genesis_s_usd_stablecoin_balances
        description: "Genesis sUSD balances at Optimism mainnet launch"
        freshness: null
```

**What changed:**
- Added `freshness` and `loaded_at_field: "block_timestamp"` to `OPTIMISM_FLIPSIDE`.
- Added `freshness: null` to each genesis stablecoin balance table (one-time historical loads that will never update).

---

### File 5: `kaia_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/kaia/dune/raw/kaia_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: KAIA_DUNE
    database: zksync_dune
    schema: kaia
    description: "Dune Analytics Kaia blockchain tables"
    tables:
      - name: blocks
        description: "Raw block data from Kaia blockchain"
      - name: transactions
        description: "Raw transaction data from Kaia blockchain"
      - name: logs
        description: "Raw event logs from Kaia blockchain (equivalent to events)"
      - name: traces
        description: "Raw internal transaction traces from Kaia blockchain"
```

#### After:
```yaml
version: 2

sources:
  - name: KAIA_DUNE
    database: zksync_dune
    schema: kaia
    description: "Dune Analytics Kaia blockchain tables"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "BLOCK_TIME"
    tables:
      - name: blocks
        description: "Raw block data from Kaia blockchain"
        loaded_at_field: "TIME"
      - name: transactions
        description: "Raw transaction data from Kaia blockchain"
      - name: logs
        description: "Raw event logs from Kaia blockchain (equivalent to events)"
      - name: traces
        description: "Raw internal transaction traces from Kaia blockchain"
```

**What changed:**
- Added `freshness` and `loaded_at_field: "BLOCK_TIME"` at source level (applies to transactions, logs, traces which all have `BLOCK_TIME`).
- Overrode `loaded_at_field: "TIME"` on the `blocks` table specifically, because Dune's blocks table uses `TIME` instead of `BLOCK_TIME`.

---

### File 6: `plasma_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/plasma/goldsky/raw/plasma_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_plasma_transactions_parquet
        description: "Raw parquet source for Plasma transactions (Goldsky)"
      - name: raw_plasma_logs_parquet
        description: "Raw parquet source for Plasma event logs (Goldsky)"
      - name: raw_plasma_blocks_parquet
        description: "Raw parquet source for Plasma blocks (Goldsky)"
      - name: raw_plasma_traces_parquet
        description: "Raw parquet source for Plasma traces (Goldsky)"
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "_load_timestamp_utc"
    tables:
      - name: raw_plasma_transactions_parquet
        description: "Raw parquet source for Plasma transactions (Goldsky)"
      - name: raw_plasma_logs_parquet
        description: "Raw parquet source for Plasma event logs (Goldsky)"
      - name: raw_plasma_blocks_parquet
        description: "Raw parquet source for Plasma blocks (Goldsky)"
      - name: raw_plasma_traces_parquet
        description: "Raw parquet source for Plasma traces (Goldsky)"
```

**What changed:** Added `freshness` and `loaded_at_field: "_load_timestamp_utc"` at source level. The `_load_timestamp_utc` column is a Snowpipe metadata column present on all PROD_LANDING parquet tables.

---

### File 7: `abstract_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/abstract/goldsky/raw/abstract_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_abstract_transactions_parquet
        description: "Raw parquet source for Abstract transactions (Goldsky)"
      - name: raw_abstract_logs_parquet
        description: "Raw parquet source for Abstract event logs (Goldsky)"
      - name: raw_abstract_blocks_parquet
        description: "Raw parquet source for Abstract blocks (Goldsky)"
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "_load_timestamp_utc"
    tables:
      - name: raw_abstract_transactions_parquet
        description: "Raw parquet source for Abstract transactions (Goldsky)"
      - name: raw_abstract_logs_parquet
        description: "Raw parquet source for Abstract event logs (Goldsky)"
      - name: raw_abstract_blocks_parquet
        description: "Raw parquet source for Abstract blocks (Goldsky)"
```

**What changed:** Added `freshness` and `loaded_at_field: "_load_timestamp_utc"` at source level.

---

### File 8: `hyperevm_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/hyperevm/goldsky/raw/hyperevm_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_hyperevm_transactions_parquet
        description: "Raw parquet source for HyperEVM transactions (Goldsky)"
      - name: raw_hyperevm_logs_parquet
        description: "Raw parquet source for HyperEVM event logs (Goldsky)"
      - name: raw_hyperevm_blocks_parquet
        description: "Raw parquet source for HyperEVM blocks (Goldsky)"
      - name: raw_hyperevm_traces_parquet
        description: "Raw parquet source for HyperEVM traces (Goldsky)"
      - name: raw_hyperevm_backfill_logs_parquet
        description: "Backfill parquet source for HyperEVM event logs (Goldsky) - historical gap-fill"
      - name: missing_hyperevm_logs
        description: "JSON source for missing HyperEVM logs - manual gap-fill for known missing events"
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "_load_timestamp_utc"
    tables:
      - name: raw_hyperevm_transactions_parquet
        description: "Raw parquet source for HyperEVM transactions (Goldsky)"
      - name: raw_hyperevm_logs_parquet
        description: "Raw parquet source for HyperEVM event logs (Goldsky)"
      - name: raw_hyperevm_blocks_parquet
        description: "Raw parquet source for HyperEVM blocks (Goldsky)"
      - name: raw_hyperevm_traces_parquet
        description: "Raw parquet source for HyperEVM traces (Goldsky)"
      - name: raw_hyperevm_backfill_logs_parquet
        description: "Backfill parquet source for HyperEVM event logs (Goldsky) - historical gap-fill"
        freshness: null
      - name: missing_hyperevm_logs
        description: "JSON source for missing HyperEVM logs - manual gap-fill for known missing events"
        freshness: null
```

**What changed:**
- Added `freshness` and `loaded_at_field: "_load_timestamp_utc"` at source level.
- Added `freshness: null` to `raw_hyperevm_backfill_logs_parquet` (one-time historical backfill) and `missing_hyperevm_logs` (manual gap-fill JSON that may not have `_load_timestamp_utc`).

---

### File 9: `worldchain_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/worldchain/goldsky/raw/worldchain_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_worldchain_transactions_parquet
        description: "Raw parquet source for World Chain transactions (Goldsky)"
      - name: raw_worldchain_logs_parquet
        description: "Raw parquet source for World Chain event logs (Goldsky)"
      - name: raw_worldchain_traces_parquet
        description: "Raw parquet source for World Chain traces (Goldsky)"
      - name: raw_worldchain_blocks_parquet
        description: "Raw parquet source for World Chain blocks (Goldsky)"
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "_load_timestamp_utc"
    tables:
      - name: raw_worldchain_transactions_parquet
        description: "Raw parquet source for World Chain transactions (Goldsky)"
      - name: raw_worldchain_logs_parquet
        description: "Raw parquet source for World Chain event logs (Goldsky)"
      - name: raw_worldchain_traces_parquet
        description: "Raw parquet source for World Chain traces (Goldsky)"
      - name: raw_worldchain_blocks_parquet
        description: "Raw parquet source for World Chain blocks (Goldsky)"
```

**What changed:** Added `freshness` and `loaded_at_field: "_load_timestamp_utc"` at source level.

---

### File 10: `tempo_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/chains/evm/tempo/goldsky/raw/tempo_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_tempo_transactions_parquet
        description: "Raw parquet source for Tempo transactions (Goldsky)"
      - name: raw_tempo_logs_parquet
        description: "Raw parquet source for Tempo event logs (Goldsky)"
      - name: raw_tempo_blocks_parquet
        description: "Raw parquet source for Tempo blocks (Goldsky)"
      - name: raw_tempo_tip20_transfers_parquet
        description: "Raw parquet source for Tempo TIP-20 token transfers (Goldsky)"
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 24, period: hour}
      error_after: {count: 72, period: hour}
    loaded_at_field: "_load_timestamp_utc"
    tables:
      - name: raw_tempo_transactions_parquet
        description: "Raw parquet source for Tempo transactions (Goldsky)"
      - name: raw_tempo_logs_parquet
        description: "Raw parquet source for Tempo event logs (Goldsky)"
      - name: raw_tempo_blocks_parquet
        description: "Raw parquet source for Tempo blocks (Goldsky)"
      - name: raw_tempo_tip20_transfers_parquet
        description: "Raw parquet source for Tempo TIP-20 token transfers (Goldsky)"
```

**What changed:** Added `freshness` and `loaded_at_field: "_load_timestamp_utc"` at source level.

---

### File 11: `dim_token_prices_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/dimensions/coingecko_token_prices/raw/dim_token_prices_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_coingecko_token_data
        description: "Raw CoinGecko token historical price/market cap/volume data (JSON)"
      - name: raw_coingecko_token_historical_circulating_supply
        description: "Raw CoinGecko token historical circulating supply data (JSON)"
      - name: raw_coingecko_token_realtime_data
        description: "Raw CoinGecko token latest snapshot price/market cap/volume data (JSON). This is a point-in-time snapshot table where each extraction represents the current state of all tokens at the time of extraction."
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 48, period: hour}
      error_after: {count: 120, period: hour}
    loaded_at_field: "extraction_date"
    tables:
      - name: raw_coingecko_token_data
        description: "Raw CoinGecko token historical price/market cap/volume data (JSON)"
      - name: raw_coingecko_token_historical_circulating_supply
        description: "Raw CoinGecko token historical circulating supply data (JSON)"
      - name: raw_coingecko_token_realtime_data
        description: "Raw CoinGecko token latest snapshot price/market cap/volume data (JSON). This is a point-in-time snapshot table where each extraction represents the current state of all tokens at the time of extraction."
```

**What changed:** Added `freshness` with wider thresholds (48h warn / 120h error) and `loaded_at_field: "extraction_date"`. CoinGecko data is extracted daily, so wider thresholds account for weekend gaps without false positives.

---

### File 12: `dim_tokens_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/dimensions/coingecko_token_contracts/raw/dim_tokens_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    tables:
      - name: raw_coingecko_token_metadata
        description: "Raw CoinGecko token metadata including chain/contract_address mappings (JSON)"
```

#### After:
```yaml
version: 2

sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    description: "Landing zone for parquet and JSON sources"
    freshness:
      warn_after: {count: 48, period: hour}
      error_after: {count: 120, period: hour}
    loaded_at_field: "extraction_date"
    tables:
      - name: raw_coingecko_token_metadata
        description: "Raw CoinGecko token metadata including chain/contract_address mappings (JSON)"
```

**What changed:** Added `freshness` with wider thresholds (48h warn / 120h error) and `loaded_at_field: "extraction_date"`.

---

### File 13: `artemis_extraction_sources.yml`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/equities/artemis_extraction_sources.yml`

#### Before:
```yaml
version: 2

sources:
  - name: DLT_FINANCIAL_EXTRACTION
    description: "Artemis extracted financial metrics from investor presentations and SEC filings"
    database: DLT_LANDING
    schema: raw_financial_extraction

    tables:
      - name: financial_metrics
        description: |
          Financial metrics extracted from investor presentations and SEC filings
          ...
        columns:
          ...
```

#### After:
```yaml
version: 2

sources:
  - name: DLT_FINANCIAL_EXTRACTION
    description: "Artemis extracted financial metrics from investor presentations and SEC filings"
    database: DLT_LANDING
    schema: raw_financial_extraction
    freshness:
      warn_after: {count: 168, period: hour}
      error_after: {count: 720, period: hour}
    loaded_at_field: "extraction_timestamp"

    tables:
      - name: financial_metrics
        description: |
          Financial metrics extracted from investor presentations and SEC filings
          ...
        columns:
          ...
```

**What changed:** Added `freshness` with generous thresholds (7 day warn / 30 day error) and `loaded_at_field: "extraction_timestamp"`. Financial extraction runs on an irregular schedule tied to earnings releases, so thresholds are intentionally wide.

**Note:** The columns list is unchanged -- only the two lines for `freshness` and `loaded_at_field` are added at the source level. The full columns block is omitted from the diff above for brevity.

---

### Files NOT Modified (Intentionally Skipped)

| File | Reason |
|------|--------|
| `capiq_sources.yml` | Third-party Snowflake share (`SPGLOBAL_XPRESSFEED`) with no reliable timestamp column |
| `cybersyn_sources.yml` | Third-party Snowflake Marketplace share with no reliable timestamp column |
| `legacy_sources.yml` | Internal validation tables (`PC_DBT_DB.PROD`); freshness is not meaningful |

---

## Complete File List

| # | File | Source Name | `loaded_at_field` | Thresholds |
|---|------|------------|-------------------|-----------|
| 1 | `models/chains/evm/ethereum/flipside/raw/ethereum_sources.yml` | `ETHEREUM_FLIPSIDE` | `block_timestamp` | 24h / 72h |
| 2 | `models/chains/evm/bsc/flipside/raw/bsc_sources.yml` | `BSC_FLIPSIDE` | `block_timestamp` | 24h / 72h |
| 3 | `models/chains/evm/avalanche/flipside/raw/avalanche_sources.yml` | `AVALANCHE_FLIPSIDE` | `block_timestamp` | 24h / 72h |
| 4 | `models/chains/evm/optimism/flipside/raw/optimism_sources.yml` | `OPTIMISM_FLIPSIDE` | `block_timestamp` | 24h / 72h |
| 5 | `models/chains/evm/kaia/dune/raw/kaia_sources.yml` | `KAIA_DUNE` | `BLOCK_TIME` (source) / `TIME` (blocks override) | 24h / 72h |
| 6 | `models/chains/evm/plasma/goldsky/raw/plasma_sources.yml` | `PROD_LANDING` | `_load_timestamp_utc` | 24h / 72h |
| 7 | `models/chains/evm/abstract/goldsky/raw/abstract_sources.yml` | `PROD_LANDING` | `_load_timestamp_utc` | 24h / 72h |
| 8 | `models/chains/evm/hyperevm/goldsky/raw/hyperevm_sources.yml` | `PROD_LANDING` | `_load_timestamp_utc` | 24h / 72h |
| 9 | `models/chains/evm/worldchain/goldsky/raw/worldchain_sources.yml` | `PROD_LANDING` | `_load_timestamp_utc` | 24h / 72h |
| 10 | `models/chains/evm/tempo/goldsky/raw/tempo_sources.yml` | `PROD_LANDING` | `_load_timestamp_utc` | 24h / 72h |
| 11 | `models/dimensions/coingecko_token_prices/raw/dim_token_prices_sources.yml` | `PROD_LANDING` | `extraction_date` | 48h / 120h |
| 12 | `models/dimensions/coingecko_token_contracts/raw/dim_tokens_sources.yml` | `PROD_LANDING` | `extraction_date` | 48h / 120h |
| 13 | `models/equities/artemis_extraction_sources.yml` | `DLT_FINANCIAL_EXTRACTION` | `extraction_timestamp` | 168h / 720h |

**Tables explicitly opted out with `freshness: null`:**
- `ethereum_sources.yml` > `raw_ethereum_genesis_transactions_parquet` (one-time historical load)
- `optimism_sources.yml` > `raw_optimism_genesis_dai_stablecoin_balances` (one-time historical load)
- `optimism_sources.yml` > `raw_optimism_genesis_usdce_stablecoin_balances` (one-time historical load)
- `optimism_sources.yml` > `raw_optimism_genesis_usdt_stablecoin_balances` (one-time historical load)
- `optimism_sources.yml` > `raw_optimism_genesis_s_usd_stablecoin_balances` (one-time historical load)
- `hyperevm_sources.yml` > `raw_hyperevm_backfill_logs_parquet` (one-time backfill)
- `hyperevm_sources.yml` > `missing_hyperevm_logs` (manual gap-fill JSON)

---

## How to Run Freshness Checks

```bash
# From the nextgen_dbt directory
cd ~/dbt/nextgen_dbt && source syncenv

# Run freshness for ALL sources
dbt source freshness

# Run freshness for a specific source
dbt source freshness -s source:ETHEREUM_FLIPSIDE
dbt source freshness -s source:KAIA_DUNE
dbt source freshness -s source:PROD_LANDING

# Run freshness for all sources in a specific path
dbt source freshness -s path:models/chains/evm/ethereum
dbt source freshness -s path:models/dimensions

# Output freshness results to JSON (for CI integration)
dbt source freshness --output sources.json
```

**Expected output** (example):
```
Running with dbt=1.x.x
Found 16 sources, 13 with freshness checks

22:05:01 | 1 of 13 WARN freshness of ETHEREUM_FLIPSIDE.fact_blocks ........... [WARN in 0.42s]
22:05:02 | 2 of 13 PASS freshness of ETHEREUM_FLIPSIDE.fact_event_logs ....... [PASS in 0.38s]
...
```

---

## Verification Checklist

After making the changes:

- [ ] `dbt parse` succeeds with no errors (validates YAML syntax)
- [ ] `dbt source freshness` runs without errors on all 13 configured files
- [ ] All blockchain sources (Flipside, Dune, Goldsky) report `PASS` or `WARN` (not `ERROR` -- if they error, the `loaded_at_field` column name may be wrong)
- [ ] CoinGecko sources report `PASS` or `WARN`
- [ ] Artemis extraction source reports `PASS` or `WARN`
- [ ] Tables with `freshness: null` are skipped (not queried at all)
- [ ] Skipped files (`capiq_sources.yml`, `cybersyn_sources.yml`, `legacy_sources.yml`) are not affected
- [ ] No new dbt warnings about "source X has a freshness block but no loaded_at_field"

**Debugging a failing freshness check:**

If a source returns an ERROR, it likely means the `loaded_at_field` column name does not exist on the source table. To debug:

```sql
-- Check available columns on a Flipside source table
SELECT column_name, data_type
FROM ETHEREUM_FLIPSIDE.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'CORE' AND table_name = 'FACT_BLOCKS'
ORDER BY ordinal_position
LIMIT 50;

-- Check available columns on a Goldsky landing table
SELECT column_name, data_type
FROM LANDING_DATABASE.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'PROD_LANDING' AND table_name = 'RAW_PLASMA_BLOCKS_PARQUET'
ORDER BY ordinal_position
LIMIT 50;

-- Check max value of the loaded_at_field directly
SELECT max(block_timestamp) FROM ETHEREUM_FLIPSIDE.CORE.FACT_BLOCKS;
SELECT max(_load_timestamp_utc) FROM LANDING_DATABASE.PROD_LANDING.RAW_PLASMA_BLOCKS_PARQUET;
```

---

## What NOT To Do

- **Do NOT set thresholds too tight** (e.g., 1 hour warn, 6 hour error). Blockchain data providers routinely have multi-hour delays during reprocessing, reindexing, or infrastructure maintenance. Tight thresholds cause alert fatigue and erode trust in the monitoring system.
- **Do NOT add freshness to sources where no timestamp column is available.** The third-party Snowflake shares (CapIQ, Cybersyn) do not expose ingestion timestamps. Attempting to use a business date column (like `fiscal_year`) as a freshness field would produce meaningless results.
- **Do NOT add freshness to the `LEGACY_PROD` source.** These tables are outputs of our own pipeline used for validation testing. Monitoring their freshness would be circular -- if our pipeline is stale, the downstream freshness check would also be stale.
- **Do NOT add freshness to genesis/backfill tables.** These are one-time historical loads. They will never receive new data, so a freshness check would permanently show as ERROR.
- **Do NOT use `block_timestamp` for Goldsky PROD_LANDING tables.** The `block_timestamp` column is embedded inside the `parquet_raw` JSON variant column and cannot be queried directly by dbt's `SELECT max()` freshness query. Use `_load_timestamp_utc` instead, which is a top-level Snowpipe metadata column.
- **Do NOT use `BLOCK_DATE` for Dune freshness.** While `BLOCK_DATE` is a `date` type (not timestamp), `BLOCK_TIME` and `TIME` are proper timestamps that give more precise freshness readings. Using a date column would only give day-level granularity.
