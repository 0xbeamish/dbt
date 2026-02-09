# Geo Analysis Research Log

**Purpose**: Track all queries, results, and learnings to increase accuracy, efficiency, and reduce redundancy across sessions.

---

## Table of Contents
1. [Data Catalog](#1-data-catalog)
2. [Coverage Analysis](#2-coverage-analysis)
3. [Corridor Analysis](#3-corridor-analysis)
4. [Country Adoption](#4-country-adoption)
5. [Stablecoin Mix](#5-stablecoin-mix)
6. [Time Series](#6-time-series)
7. [Query Templates](#7-query-templates)
8. [Learnings & Gotchas](#8-learnings--gotchas)
9. [External Data Sources](#9-external-data-sources)

---

## 1. Data Catalog

### 1.1 Primary Geo & Transfer Tables

| Table | Description | Key Columns | Row Count | Date Range | Notes |
|-------|-------------|-------------|-----------|------------|-------|
| `pc_dbt_db.prod.dim_quicknode_model` | Address-level geo labels | address, country, chain | TBD | TBD | **Primary geo source** |
| `pc_dbt_db.prod.dim_geo_location_labels` | Geo location dimension | subregion, country, address | TBD | TBD | Maps to regions |
| `pc_dbt_db.prod.fact_solana_stablecoin_transfers` | Solana stablecoin transfers | from_address, to_address, amount, block_timestamp, tx_hash, index | TBD | TBD | Incremental, unique_key=[tx_hash, index] |
| `pc_dbt_db.prod.fact_ethereum_stablecoin_transfers` | Ethereum stablecoin transfers | from_address, to_address, amount, block_timestamp, tx_hash, index | TBD | TBD | Incremental |
| `pc_dbt_db.prod.fact_tron_stablecoin_transfers` | Tron stablecoin transfers | from_address, to_address, amount, block_timestamp, tx_hash, index | TBD | TBD | Incremental |
| `pc_dbt_db.prod.fact_base_stablecoin_transfers` | Base stablecoin transfers | from_address, to_address, amount, block_timestamp, tx_hash, index | TBD | TBD | Incremental |
| `pc_dbt_db.prod.fact_celo_stablecoin_transfers` | Celo stablecoin transfers | from_address, to_address, amount, block_timestamp, tx_hash, index | TBD | TBD | Incremental |

### 1.2 Additional Chain Transfer Tables (Available)

All chains use macro `agg_chain_stablecoin_transfers(chain_name)` for consistency.

| Chain | Table | Status |
|-------|-------|--------|
| polygon | `fact_polygon_stablecoin_transfers` | Available |
| arbitrum | `fact_arbitrum_stablecoin_transfers` | Available |
| optimism | `fact_optimism_stablecoin_transfers` | Available |
| avalanche | `fact_avalanche_stablecoin_transfers` | Available |
| bsc | `fact_bsc_stablecoin_transfers` | Available |
| near | `fact_near_stablecoin_transfers` | Available |
| sui | `fact_sui_stablecoin_transfers` | Available |
| aptos | `fact_aptos_stablecoin_transfers` | Available |
| ton | `fact_ton_stablecoin_transfers` | Available |
| stellar | `fact_stellar_stablecoin_transfers` | Available |
| ripple | `fact_ripple_stablecoin_transfers` | Available |
| linea | `fact_linea_stablecoin_transfers` | Available |
| mantle | `fact_mantle_stablecoin_transfers` | Available |
| sei | `fact_sei_stablecoin_transfers` | Available |
| kaia | `fact_kaia_stablecoin_transfers` | Available |
| sonic | `fact_sonic_stablecoin_transfers` | Available |

### 1.3 Existing Geo-Related Models (IMPORTANT - Don't Reinvent)

| Model | Path | Description | Scope |
|-------|------|-------------|-------|
| `dim_geo_location_labels` | `models/common/` | Maps addresses to geographic regions | External GEO source |
| `agg_daily_custom_charts_breakdown_by_geo` | `models/metrics/stablecoins/breakdowns/custom_charts/` | **Existing geo breakdown** - daily stablecoin metrics by subregion | **Ethereum + Solana only** |

**`agg_daily_custom_charts_breakdown_by_geo` Details**:
- Materialization: Incremental
- Warehouse: STABLECOIN_DAILY
- Key columns: date_granularity, subregion, chain, artemis_stablecoin_dau, artemis_stablecoin_daily_txns, artemis_stablecoin_transfer_volume
- Subregion values: europe, africa, north_america, latin_america, southeast_asia, oceania, asia
- **Limitation**: Only Ethereum and Solana - needs extension for Tron, Base, Celo

### 1.4 Supporting Label Tables

| Table | Description | Key Columns | Notes |
|-------|-------------|-------------|-------|
| `dim_all_addresses_labeled_gold` | Production address labels | address, name, friendly_name, artemis_application_id, artemis_category_id, is_wallet | Gold layer - use this |
| `dim_all_addresses_labeled_silver` | Silver address labels | Same as gold | Intermediate layer |
| `agg_daily_stablecoin_breakdown_with_labels` | Daily metrics with labels | unique_id, address, name, application, artemis_category_id, is_wallet, stablecoin_transfer_volume, chain, date | **Key intermediate table** |
| `stablecoin_metadata` | Stablecoin contract info | symbol, contract_address, chain | Source: STABLECOINS.stablecoin_metadata |

### 1.5 Bridge & Premint Address Tables

| Table | Purpose | Chains |
|-------|---------|--------|
| `fact_{chain}_stablecoin_bridge_addresses` | Bridge contract addresses | ethereum, arbitrum, tron |
| `fact_{chain}_stablecoin_premint_addresses` | Premint/treasury addresses | Most major chains |

**Bridge Types Tracked** (Ethereum):
- Polygon Matic Bridge
- Wormhole Bridge
- Axelar Bridge
- Optimism Bridge
- Base Bridge
- BSC Bridge

### 1.6 Supply & Circulation Tables

| Table | Description | Key Columns | Notes |
|-------|-------------|-------------|-------|
| `usdc_usdt_supply_by_chain` | Supply tracking | total_stablecoin_supply, labeled_supply, unlabeled_supply, coverage_percentage | Database: OUTPUT.CUMBERLAND |
| `ez_stablecoin_metrics` | Daily metrics with supply | stablecoin_supply, p2p_stablecoin_supply | View on agg_daily_stablecoin_breakdown_symbol_chain |
| `fact_plume_stablecoin_supply_by_date_and_chain` | Time-series supply | date, chain, supply | Uses macro |

### 1.7 Exchange Data Tables

| Table | Description | Key Columns | Notes |
|-------|-------------|-------------|-------|
| `snowpipe_db.public.fact_ccdata_spot_ohlcv_v2` | Raw exchange OHLCV | base, quote, market, volume, timestamp | Raw source |
| `fact_centralized_exchange_ohlcv_usd_priced` | USD-priced OHLCV | date, market, mapped_instrument, base, quote, volume, volume_usd | Unique key: [market, date, mapped_instrument] |

**Exchange Data Coverage**:
- Crypto pairs: BTC, ETH, SOL, DOT, XRP, TRX, BNB, DOGE, LTC, BCH, IDRT
- Fiat pairs: EUR, AUD, GBP, SGD, JPY, NGN, MXN, CZK, CHF, CAD, AED, ARS, TRY, ZAR, RON, RUB, UAH, COP, BRL

### 1.8 Easy Metrics Views (User-Facing)

| Model | Description | Base Table |
|-------|-------------|------------|
| `ez_stablecoin_metrics` | Core daily metrics | agg_daily_stablecoin_breakdown_symbol_chain |
| `ez_stablecoin_metrics_by_address` | Address-level metrics | agg_daily_stablecoin_breakdown_with_labels_silver |
| `ez_stablecoin_metrics_by_category_and_chain` | Category breakdown | Aggregated |
| `ez_{chain}_stablecoin_metrics_by_address_with_labels` | Per-chain address metrics | Chain-specific |
| `ez_{chain}_stablecoin_transfers` | Raw transfers view | fact_{chain}_stablecoin_transfers |

### 1.9 Key Macros (Reuse These)

| Macro | Path | Purpose |
|-------|------|---------|
| `agg_chain_stablecoin_transfers` | `macros/stablecoins/` | Base macro for all chain transfer models |
| `stablecoin_metrics_p2p` | `macros/stablecoins/` | P2P transaction identification |
| `stablecoin_metrics_artemis` | `macros/stablecoins/` | Artemis-filtered metrics |
| `stablecoin_supply_by_date_and_chain` | `macros/rwa/` | Time-series supply tracking |
| `address_credits_quicknode` | `macros/address_balances/` | QuickNode balance tracking |

### 1.10 Schema Discovery - Key Findings

**Existing Architecture Pattern**:
```
Raw Sources → fact_{chain}_stablecoin_transfers
           → agg_daily_stablecoin_breakdown_with_labels (silver)
           → agg_daily_stablecoin_breakdown_* (various aggregations)
           → ez_stablecoin_metrics_* (user-facing views)
```

**Geo-Specific Pattern** (Currently Limited):
```
dim_geo_location_labels + agg_daily_stablecoin_breakdown_with_labels_silver
           → agg_daily_custom_charts_breakdown_by_geo (ETH + SOL only)
```

**What We Need to Build**:
1. Extend geo breakdown to all 5 priority chains (add Tron, Base, Celo)
2. Add corridor-level aggregations (sender_country → receiver_country)
3. Add stablecoin mix by region metrics
4. Add coverage/confidence metrics

---

## 2. Coverage Analysis

### 2.1 Geo Label Coverage

**Question**: What % of transfer volume/addresses can we attribute to countries?

#### Query: Label coverage by chain
```sql
-- QUERY_ID: coverage_001
-- RUN_DATE:
-- PURPOSE: Assess geo label coverage across chains
-- STATUS: Not yet run

-- Placeholder for coverage query
```

#### Results
| Chain | Total Addresses | Labeled Addresses | Coverage % | Run Date |
|-------|-----------------|-------------------|------------|----------|
| solana | | | | |
| ethereum | | | | |
| tron | | | | |
| base | | | | |
| celo | | | | |

---

### 2.2 Volume Coverage

#### Query: What % of transfer volume has geo labels on both sides?
```sql
-- QUERY_ID: coverage_002
-- RUN_DATE:
-- PURPOSE: Volume-weighted coverage assessment
-- STATUS: Not yet run
```

#### Results
| Chain | Total Volume | Labeled Volume | Coverage % | Run Date |
|-------|--------------|----------------|------------|----------|
| | | | | |

---

## 3. Corridor Analysis

### 3.1 Top Corridors by Volume

#### Query: Top N corridors across all chains
```sql
-- QUERY_ID: corridor_001
-- RUN_DATE:
-- PURPOSE: Identify top cross-border corridors
-- STATUS: Not yet run
```

#### Results
| Rank | Corridor | Volume ($) | Tx Count | Chain | Run Date |
|------|----------|------------|----------|-------|----------|
| | | | | | |

---

### 3.2 US Corridors Specifically

#### Query: US inbound/outbound corridors
```sql
-- QUERY_ID: corridor_002
-- RUN_DATE:
-- PURPOSE: Focus on US remittance corridors
-- STATUS: Not yet run
```

#### Results
*To be populated*

---

## 4. Country Adoption

### 4.1 Address Distribution by Country

#### Query: Distinct labeled addresses by country
```sql
-- QUERY_ID: adoption_001
-- RUN_DATE:
-- PURPOSE: Country-level address distribution
-- STATUS: Not yet run

SELECT
    country,
    COUNT(DISTINCT address) AS address_count
FROM pc_dbt_db.prod.dim_quicknode_model
GROUP BY country
ORDER BY address_count DESC;
```

#### Results
| Rank | Country | Address Count | % of Total | Run Date |
|------|---------|---------------|------------|----------|
| | | | | |

---

### 4.2 Address Distribution by Country × Chain

#### Query: Country × chain breakdown
```sql
-- QUERY_ID: adoption_002
-- RUN_DATE:
-- PURPOSE: See which chains dominate in which countries
-- STATUS: Not yet run

SELECT
    country,
    chain,
    COUNT(DISTINCT address) AS address_count
FROM pc_dbt_db.prod.dim_quicknode_model
GROUP BY country, chain
ORDER BY address_count DESC;
```

#### Results
| Country | Chain | Address Count | Run Date |
|---------|-------|---------------|----------|
| | | | |

---

## 5. Stablecoin Mix

### 5.1 USDT vs USDC by Region

#### Query: Stablecoin preference by region
```sql
-- QUERY_ID: mix_001
-- RUN_DATE:
-- PURPOSE: Test "USDT stronger in emerging markets" hypothesis
-- STATUS: Not yet run
```

#### Results
| Region | USDT % | USDC % | PYUSD % | Total Volume | Run Date |
|--------|--------|--------|---------|--------------|----------|
| | | | | | |

---

## 6. Time Series

### 6.1 USDT Circulation Over Time

#### Query: Monthly USDT supply by chain
```sql
-- QUERY_ID: timeseries_001
-- RUN_DATE:
-- PURPOSE: 10-year USDT circulation chart
-- STATUS: Not yet run
-- NOTE: Need to find supply table, not transfer volume
```

#### Results
*To be populated*

---

### 6.2 Monthly Transfer Volume Trends

#### Query: Monthly volume by stablecoin and chain
```sql
-- QUERY_ID: timeseries_002
-- RUN_DATE:
-- PURPOSE: Volume trend analysis
-- STATUS: Not yet run
```

#### Results
*To be populated*

---

## 7. Query Templates

### 7.1 Standard Corridor Query (Parameterized)
```sql
-- Template for corridor analysis
-- Parameters: {chain}, {start_date}, {end_date}, {top_n}

WITH transfers AS (
    SELECT
        st.block_timestamp,
        st.from_address,
        st.to_address,
        st.amount,
        -- Add amount_usd calculation if available
        qm_from.country AS sender_country,
        qm_to.country AS receiver_country
    FROM pc_dbt_db.prod.fact_{chain}_stablecoin_transfers st
    LEFT JOIN pc_dbt_db.prod.dim_quicknode_model qm_from
        ON st.from_address = qm_from.address
        AND qm_from.chain = '{chain}'
    LEFT JOIN pc_dbt_db.prod.dim_quicknode_model qm_to
        ON st.to_address = qm_to.address
        AND qm_to.chain = '{chain}'
    WHERE DATE(st.block_timestamp) BETWEEN '{start_date}' AND '{end_date}'
      AND st.from_address <> st.to_address  -- Exclude self-transfers
)

SELECT
    sender_country,
    receiver_country,
    sender_country || ' → ' || receiver_country AS corridor,
    SUM(amount) AS total_amount,
    COUNT(*) AS tx_count,
    COUNT(DISTINCT from_address) AS unique_senders,
    COUNT(DISTINCT to_address) AS unique_receivers
FROM transfers
WHERE sender_country IS NOT NULL
  AND receiver_country IS NOT NULL
  AND sender_country <> receiver_country
GROUP BY 1, 2, 3
ORDER BY total_amount DESC
LIMIT {top_n};
```

### 7.2 Standard Coverage Query
```sql
-- Template for coverage assessment
-- Parameters: {chain}, {start_date}, {end_date}

WITH transfer_stats AS (
    SELECT
        COUNT(*) AS total_tx,
        COUNT(DISTINCT from_address) AS total_senders,
        COUNT(DISTINCT to_address) AS total_receivers,
        SUM(amount) AS total_amount
    FROM pc_dbt_db.prod.fact_{chain}_stablecoin_transfers
    WHERE DATE(block_timestamp) BETWEEN '{start_date}' AND '{end_date}'
),

labeled_stats AS (
    SELECT
        COUNT(*) AS labeled_tx,
        SUM(amount) AS labeled_amount
    FROM pc_dbt_db.prod.fact_{chain}_stablecoin_transfers st
    INNER JOIN pc_dbt_db.prod.dim_quicknode_model qm_from
        ON st.from_address = qm_from.address AND qm_from.chain = '{chain}'
    INNER JOIN pc_dbt_db.prod.dim_quicknode_model qm_to
        ON st.to_address = qm_to.address AND qm_to.chain = '{chain}'
    WHERE DATE(st.block_timestamp) BETWEEN '{start_date}' AND '{end_date}'
)

SELECT
    t.total_tx,
    l.labeled_tx,
    ROUND(100.0 * l.labeled_tx / NULLIF(t.total_tx, 0), 2) AS tx_coverage_pct,
    t.total_amount,
    l.labeled_amount,
    ROUND(100.0 * l.labeled_amount / NULLIF(t.total_amount, 0), 2) AS volume_coverage_pct
FROM transfer_stats t
CROSS JOIN labeled_stats l;
```

---

## 8. Learnings & Gotchas

### 8.1 Data Quality Issues
| Issue | Discovery Date | Impact | Workaround |
|-------|----------------|--------|------------|
| | | | |

### 8.2 Performance Notes
| Query Pattern | Observation | Optimization |
|---------------|-------------|--------------|
| | | |

### 8.3 Schema Surprises
| Table | Expected | Actual | Implication |
|-------|----------|--------|-------------|
| | | | |

### 8.4 Business Logic Clarifications
| Question | Answer | Source | Date |
|----------|--------|--------|------|
| How are multi-chain addresses handled in dim_quicknode_model? | | | |
| What's the labeling methodology? | | | |
| Are exchange addresses labeled? | | | |

---

## 9. External Data Sources

### 9.1 Remittance TAM Data
| Source | Metric | Value | Year | URL |
|--------|--------|-------|------|-----|
| World Bank | Global remittances | $656B | 2022 | |
| World Bank | US→Mexico corridor | $63B | 2023 | |

### 9.2 Stablecoin Market Data
| Source | Metric | Value | Date | URL |
|--------|--------|-------|------|-----|
| | USDT market cap | | | |
| | USDC market cap | | | |

---

## Appendix: Query Execution Log

| Query ID | Run Date | Duration | Rows Returned | Notes |
|----------|----------|----------|---------------|-------|
| | | | | |

