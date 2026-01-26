# Artemis Stablecoin Data Dictionary

This document provides detailed definitions for stablecoin metrics and tables available through Artemis Analytics.

---

## Table of Contents
1. [Core Tables](#core-tables)
   - [fact_\<chain\>_stablecoin_transfers](#fact_chain_stablecoin_transfers)
   - [dim_all_addresses_labeled_gold](#dim_all_addresses_labeled_gold)
   - [dim_geo_address_labels](#dim_geo_address_labels)
   - [fact_\<chain\>_stablecoin_contracts](#fact_chain_stablecoin_contracts)
2. [Join Relationships](#join-relationships)
   - [Entity Relationship Diagram](#entity-relationship-diagram)
   - [Common Join Patterns](#common-join-patterns)
3. [Metric Definitions](#metric-definitions)
   - [Raw Metrics](#raw-metrics)
   - [Artemis-Adjusted Metrics](#artemis-adjusted-metrics)
   - [P2P Metrics](#p2p-metrics)
   - [Supply Metrics](#supply-metrics)
4. [Methodology Details](#methodology-details)
   - [Transfer Classification](#transfer-classification)
   - [Address Labeling](#address-labeling)
   - [Geographic Labeling](#geographic-labeling)
   - [P2P Definition](#p2p-definition)

---

## Core Tables

### fact_\<chain\>_stablecoin_transfers

**Description**: Event-level table containing all stablecoin transfer events (ERC-20 Transfer events or equivalent) for tracked stablecoins on a given blockchain.

**Grain**: One row per transfer event

| Column | Data Type | Description |
|--------|-----------|-------------|
| `block_timestamp` | TIMESTAMP | The UTC timestamp when the block containing this transfer was produced |
| `date` | DATE | The calendar date (UTC) of the transfer, derived from `block_timestamp` |
| `block_number` | INTEGER | The block height at which this transfer occurred |
| `index` | STRING | Unique identifier for the event within the transaction (typically the event log index) |
| `tx_hash` | STRING | The unique transaction hash containing this transfer |
| `from_address` | STRING | The blockchain address sending the stablecoin tokens |
| `to_address` | STRING | The blockchain address receiving the stablecoin tokens |
| `is_mint` | BOOLEAN | TRUE if this transfer represents new token issuance (from null/zero address or premint addresses) |
| `is_burn` | BOOLEAN | TRUE if this transfer represents token destruction (to null/zero address or premint addresses) |
| `amount` | FLOAT | The quantity of tokens transferred, adjusted for token decimals (human-readable units) |
| `inflow` | FLOAT | Net change in circulating supply: positive for mints, negative for burns, zero otherwise |
| `transfer_volume` | FLOAT | The USD value of the transfer (0 for mints/burns, token amount for regular transfers) |
| `contract_address` | STRING | The smart contract address of the stablecoin token |
| `symbol` | STRING | The ticker symbol of the stablecoin (e.g., USDC, USDT, PYUSD) |
| `created_on` | TIMESTAMP | Timestamp when this record was created in the database |
| `modified_on` | TIMESTAMP | Timestamp when this record was last modified |

**Notes**:
- Mints and burns are identified using chain-specific logic:
  - EVM chains: Transfers from/to `0x0000000000000000000000000000000000000000` or designated premint/treasury addresses
  - Solana: Uses `fact_token_mint_actions` and `fact_token_burn_actions` tables plus transfers to/from premint addresses
  - Non-EVM chains have chain-specific mint/burn address conventions
- `transfer_volume` excludes mint and burn events to avoid double-counting supply changes

---

### dim_all_addresses_labeled_gold

**Description**: Master dimension table containing labels and categorization for blockchain addresses across all supported chains. Used to classify whether addresses belong to known applications, protocols, or entity types.

**Grain**: One row per address per chain

| Column | Data Type | Description |
|--------|-----------|-------------|
| `address` | STRING | The blockchain address (lowercase for EVM chains) |
| `name` | STRING | Internal identifier/name for the address |
| `friendly_name` | STRING | Human-readable display name for the application/entity |
| `artemis_application_id` | STRING | Unique identifier linking to the Artemis application taxonomy (e.g., `uniswap`, `binance`) |
| `artemis_category_id` | STRING | Primary category classification (e.g., `DeFi`, `CEX`, `Bridge`) |
| `artemis_sub_category_id` | STRING | Sub-category classification (e.g., `cex`, `market_maker`, `dex`) |
| `chain` | STRING | The blockchain network this address belongs to (e.g., `ethereum`, `solana`, `arbitrum`) |
| `address_type` | STRING | Technical classification of the address (e.g., `contract`, `eoa`) |
| `is_token` | BOOLEAN | TRUE if this address represents a token contract |
| `is_fungible` | BOOLEAN | TRUE if this is a fungible token (as opposed to NFT) |
| `type` | STRING | Additional type classification |
| `last_updated_by` | STRING | Identifier of the source that last updated this label |
| `last_updated` | TIMESTAMP | When this label was last updated |

**Label Sources (Priority Order)**:
1. Frontend/Terminal manual labels
2. Global labels database
3. Manual bulk labels
4. External labels (third-party sources)

---

### dim_geo_address_labels

**Description**: Geographic attribution table that assigns country, subregion, and region labels to blockchain addresses. Used to analyze stablecoin activity by geography.

**Grain**: One row per address per chain

| Column | Data Type | Description |
|--------|-----------|-------------|
| `address` | STRING | The blockchain address |
| `chain` | STRING | The blockchain network (e.g., `ethereum`, `solana`, `arbitrum`) |
| `country` | STRING | ISO country name or code attributed to this address (e.g., `United States`, `Nigeria`) |
| `subregion` | STRING | Geographic subregion (e.g., `Northern America`, `Western Africa`) |
| `region` | STRING | Broad geographic region (e.g., `Americas`, `Africa`, `Asia`, `Europe`) |
| `source` | STRING | The methodology used to determine geography (see below) |
| `last_updated` | TIMESTAMP | When this geographic label was last updated |

**Geographic Attribution Sources (Priority Order)**:

| Source | Method | Precision |
|--------|--------|-----------|
| `exchange-labels` | Known CEX deposit addresses with KYC-verified user geography | Country-level |
| `ip-labels` | IP address geolocation from RPC node data (QuickNode) | Country-level |
| `address-propagation` | Inferred from transaction patterns with labeled addresses | Variable |
| `timezone-labels` | Inferred from transaction timing patterns (hour-of-day activity) | Region-level only |

**Notes**:
- Not all addresses have geographic labels; coverage varies by chain and address activity
- `timezone-labels` source only provides `region` (not `country` or `subregion`)
- Geographic attribution is probabilistic and represents best-effort estimation
- CEX deposit address labels are the highest confidence source

---

### fact_\<chain\>_stablecoin_contracts

**Description**: Reference table defining which token contracts are tracked as stablecoins for each chain.

**Grain**: One row per stablecoin contract

| Column | Data Type | Description |
|--------|-----------|-------------|
| `symbol` | STRING | Ticker symbol of the stablecoin (e.g., USDC, PYUSD) |
| `contract_address` | STRING | The smart contract address of the stablecoin |
| `num_decimals` | INTEGER | Number of decimal places for the token (used for amount conversion) |
| `coingecko_id` | STRING | CoinGecko identifier used for price lookups |
| `initial_supply` | FLOAT | Initial supply at contract deployment (typically 0) |

---

## Join Relationships

### Entity Relationship Diagram

```
┌─────────────────────────────────────────────────────────────────────────────────────┐
│                                                                                     │
│  ┌──────────────────────────────────┐      ┌──────────────────────────────────┐    │
│  │  fact_<chain>_stablecoin_transfers│      │  fact_<chain>_stablecoin_contracts│    │
│  ├──────────────────────────────────┤      ├──────────────────────────────────┤    │
│  │ • block_timestamp                │      │ • symbol                         │    │
│  │ • tx_hash                        │      │ • contract_address (PK)          │    │
│  │ • from_address ─────────┐       │      │ • num_decimals                   │    │
│  │ • to_address ───────────┼───┐   │      │ • coingecko_id                   │    │
│  │ • contract_address ─────┼───┼───┼──────│                                  │    │
│  │ • symbol                │   │   │      └──────────────────────────────────┘    │
│  │ • amount                │   │   │                                              │
│  │ • transfer_volume       │   │   │                                              │
│  └─────────────────────────┼───┼───┘                                              │
│                            │   │                                                   │
│            ┌───────────────┘   └───────────────┐                                  │
│            │                                   │                                   │
│            ▼                                   ▼                                   │
│  ┌──────────────────────────────────┐      ┌──────────────────────────────────┐   │
│  │  dim_all_addresses_labeled_gold  │      │     dim_geo_address_labels       │   │
│  ├──────────────────────────────────┤      ├──────────────────────────────────┤   │
│  │ • address (PK)                   │      │ • address (PK)                   │   │
│  │ • chain (PK)                     │◄─────│ • chain (PK)                     │   │
│  │ • name                           │      │ • country                        │   │
│  │ • friendly_name                  │      │ • subregion                      │   │
│  │ • artemis_application_id         │      │ • region                         │   │
│  │ • artemis_category_id            │      │ • source                         │   │
│  │ • artemis_sub_category_id        │      └──────────────────────────────────┘   │
│  └──────────────────────────────────┘                                              │
│                                                                                     │
└─────────────────────────────────────────────────────────────────────────────────────┘

Legend:
  ───► = Foreign Key relationship
  (PK) = Primary Key / Composite Key
```

### Common Join Patterns

#### 1. Transfers to Application Labels (Sender)
Join transfers to address labels to identify the application/category of the sender, if available.

```sql
SELECT
    t.date,
    t.tx_hash,
    t.from_address,
    t.to_address,
    t.symbol,
    t.transfer_volume,
    l.friendly_name AS from_app_name,
    l.artemis_category_id AS from_category
FROM fact_ethereum_stablecoin_transfers t
LEFT JOIN dim_all_addresses_labeled_gold l
    ON LOWER(t.from_address) = LOWER(l.address)
    AND l.chain = 'ethereum'
WHERE t.transfer_volume > 0
```

**Join Keys**: `from_address` → `address`, implicit chain filter

---

#### 2. Transfers with Application Labels (Both Parties)
Join to identify both sender and receiver applications for flow analysis.

```sql
SELECT
    t.date,
    t.symbol,
    t.transfer_volume,
    COALESCE(from_labels.friendly_name, 'Unknown') AS from_app,
    COALESCE(from_labels.artemis_category_id, 'unlabeled') AS from_category,
    COALESCE(to_labels.friendly_name, 'Unknown') AS to_app,
    COALESCE(to_labels.artemis_category_id, 'unlabeled') AS to_category
FROM fact_ethereum_stablecoin_transfers t
LEFT JOIN dim_all_addresses_labeled_gold from_labels
    ON LOWER(t.from_address) = LOWER(from_labels.address)
    AND from_labels.chain = 'ethereum'
LEFT JOIN dim_all_addresses_labeled_gold to_labels
    ON LOWER(t.to_address) = LOWER(to_labels.address)
    AND to_labels.chain = 'ethereum'
WHERE t.transfer_volume > 0
```

**Join Keys**: `from_address` → `address`, `to_address` → `address`

---

#### 3. Transfers with Geographic Attribution
Join transfers to geo labels to analyze activity by country/region.

```sql
SELECT
    t.date,
    t.symbol,
    g.country,
    g.region,
    SUM(t.transfer_volume) AS total_volume,
    COUNT(DISTINCT t.from_address) AS unique_senders
FROM fact_ethereum_stablecoin_transfers t
INNER JOIN dim_geo_address_labels g
    ON LOWER(t.from_address) = LOWER(g.address)
    AND g.chain = 'ethereum'
WHERE t.transfer_volume > 0
GROUP BY t.date, t.symbol, g.country, g.region
```

**Join Keys**: `from_address` → `address`, chain filter
**Note**: INNER JOIN excludes addresses without geo attribution

---

#### 4. Transfers with Contract Metadata
Join transfers to contracts table for token metadata.

```sql
SELECT
    t.date,
    t.tx_hash,
    t.amount,
    c.symbol,
    c.num_decimals,
    c.coingecko_id
FROM fact_ethereum_stablecoin_transfers t
INNER JOIN fact_ethereum_stablecoin_contracts c
    ON LOWER(t.contract_address) = LOWER(c.contract_address)
```

**Join Keys**: `contract_address` → `contract_address`

---

#### 5. Full Enrichment (Labels + Geography)
Combine all dimension tables for comprehensive analysis.

```sql
SELECT
    t.date,
    t.symbol,
    t.transfer_volume,
    -- Application context
    COALESCE(l.friendly_name, 'Unknown Wallet') AS sender_app,
    COALESCE(l.artemis_category_id, 'unlabeled') AS sender_category,
    -- Geographic context
    COALESCE(g.country, 'Unknown') AS sender_country,
    COALESCE(g.region, 'Unknown') AS sender_region,
    g.source AS geo_source
FROM fact_ethereum_stablecoin_transfers t
LEFT JOIN dim_all_addresses_labeled_gold l
    ON LOWER(t.from_address) = LOWER(l.address)
    AND l.chain = 'ethereum'
LEFT JOIN dim_geo_address_labels g
    ON LOWER(t.from_address) = LOWER(g.address)
    AND g.chain = 'ethereum'
WHERE t.transfer_volume > 0
  AND t.date >= CURRENT_DATE - 30
```

**Join Keys**: Multiple LEFT JOINs on `address` + `chain`

---

### Join Key Reference

| From Table | To Table | Join Columns | Cardinality | Notes |
|------------|----------|--------------|-------------|-------|
| `fact_<chain>_stablecoin_transfers` | `dim_all_addresses_labeled_gold` | `from_address` = `address` AND chain filter | Many-to-One | Use LEFT JOIN; not all addresses are labeled |
| `fact_<chain>_stablecoin_transfers` | `dim_all_addresses_labeled_gold` | `to_address` = `address` AND chain filter | Many-to-One | Use LEFT JOIN; not all addresses are labeled |
| `fact_<chain>_stablecoin_transfers` | `dim_geo_address_labels` | `from_address` = `address` AND chain filter | Many-to-One | Use LEFT JOIN; geo coverage varies |
| `fact_<chain>_stablecoin_transfers` | `dim_geo_address_labels` | `to_address` = `address` AND chain filter | Many-to-One | Use LEFT JOIN; geo coverage varies |
| `fact_<chain>_stablecoin_transfers` | `fact_<chain>_stablecoin_contracts` | `contract_address` = `contract_address` | Many-to-One | Use INNER JOIN; all transfers have valid contracts |
| `dim_all_addresses_labeled_gold` | `dim_geo_address_labels` | `address` = `address` AND `chain` = `chain` | One-to-One | Optional; not all labeled addresses have geo |

**Important Notes**:
- Always use `LOWER()` on address columns when joining (EVM addresses are case-insensitive)
- Always include chain filter when joining dimension tables to fact tables
- Use LEFT JOIN for optional enrichment; INNER JOIN when filtering to only labeled/geo-attributed addresses

---

## Metric Definitions

### Raw Metrics

These metrics represent unfiltered, complete on-chain activity.

| Metric | Definition | Calculation |
|--------|------------|-------------|
| **STABLECOIN_TRANSFER_VOLUME** | Total USD value of all stablecoin transfers on a chain, excluding mints and burns | `SUM(transfer_volume)` where `is_mint = FALSE` and `is_burn = FALSE` |
| **STABLECOIN_TXNS** | Total count of stablecoin transfer transactions | `COUNT(DISTINCT tx_hash)` where `transfer_volume > 0` |
| **STABLECOIN_DAU** | Number of unique addresses that sent stablecoins on a given day | `COUNT(DISTINCT from_address)` where `transfer_volume > 0` |
| **STABLECOIN_TOTAL_SUPPLY** | Total circulating supply of stablecoins on a chain | Sum of all address balances, excluding premint/treasury addresses |
| **STABLECOIN_TOKENHOLDER_COUNT** | Number of unique addresses holding any stablecoin balance | `COUNT(DISTINCT address)` where `balance > 0` |

---

### Artemis-Adjusted Metrics

These metrics apply filters to remove MEV bots, CEX internal transfers, and other noise to better represent genuine economic activity.

| Metric | Definition | Calculation |
|--------|------------|-------------|
| **ARTEMIS_STABLECOIN_TRANSFER_VOLUME** | Filtered transfer volume excluding MEV and CEX internal movements | See methodology below |
| **ARTEMIS_STABLECOIN_TXNS** | Filtered transaction count excluding MEV and CEX internal transfers | `COUNT(DISTINCT tx_hash)` after Artemis filtering |
| **ARTEMIS_STABLECOIN_DAU** | Filtered unique senders excluding MEV bots and internal CEX wallets | `COUNT(DISTINCT from_address)` after Artemis filtering |

**Artemis Filtering Methodology**:
1. **MEV Exclusion**: Removes transactions where either the sender (`from_address`) or recipient (`to_address`) is labeled with `artemis_category_id = 'mev'`
2. **CEX Internal Transfer Exclusion**: Removes transactions where:
   - Both `from_address` and `to_address` belong to the same `artemis_application_id`
   - AND the addresses are labeled as `sub_category = 'cex'` or `sub_category = 'market_maker'`
3. **Single Transfer per Transaction**: For transactions with multiple stablecoin transfers (e.g., DEX swaps), only the largest transfer is counted to avoid double-counting

---

### P2P Metrics

Person-to-Person (P2P) metrics measure stablecoin activity between end-user wallets (EOAs), excluding all smart contract interactions.

| Metric | Definition | Calculation |
|--------|------------|-------------|
| **P2P_STABLECOIN_TRANSFER_VOLUME** | Total USD value of transfers between externally-owned accounts (EOAs) | `SUM(amount_usd)` for P2P transfers |
| **P2P_STABLECOIN_TXNS** | Count of transactions where both sender and receiver are EOAs | `COUNT(DISTINCT tx_hash)` for P2P transfers |
| **P2P_STABLECOIN_DAU** | Unique EOA addresses that sent P2P stablecoin transfers | `COUNT(DISTINCT from_address)` for P2P transfers |
| **P2P_STABLECOIN_MAU** | Unique EOA addresses with P2P activity in the trailing 30 days | Rolling 30-day `COUNT(DISTINCT from_address)` |
| **P2P_STABLECOIN_TOKENHOLDER_COUNT** | Unique EOAs holding stablecoins with prior P2P activity | `COUNT(DISTINCT address)` where wallet participated in P2P transfers |

**P2P Classification Methodology**:
1. **EOA Detection (EVM Chains)**: Neither `from_address` nor `to_address` exists in the `dim_<chain>_contract_addresses` table
2. **EOA Detection (Non-EVM)**: Both addresses exist in `dim_<chain>_eoa_addresses` table (uses chain-specific heuristics)
3. **CEX Filter**: Excludes transfers where both parties belong to the same CEX (`from_app = to_app` AND `sub_category IN ('cex', 'market_maker')`)
4. **Exclusions**: Removes null addresses, burn addresses, and self-transfers (`from_address = to_address`)

---

### Supply Metrics

| Metric | Definition | Calculation |
|--------|------------|-------------|
| **STABLECOIN_TOTAL_SUPPLY** | Total circulating supply of stablecoins | Sum of all non-zero balances excluding premint/bridge treasury addresses |
| **NON_P2P_STABLECOIN_TRANSFER_VOLUME** | Transfer volume involving at least one smart contract | `STABLECOIN_TRANSFER_VOLUME - P2P_STABLECOIN_TRANSFER_VOLUME` |

---

## Methodology Details

### Transfer Classification

Each stablecoin transfer is classified as one of:
1. **Mint**: New tokens entering circulation (from null address or designated treasury/premint addresses)
2. **Burn**: Tokens exiting circulation (to null address or designated treasury/premint addresses)
3. **Transfer**: Movement of existing tokens between addresses

**Mint/Burn Address Types**:
- Null address: `0x0000000000000000000000000000000000000000` (EVM), chain-specific equivalents for non-EVM
- Premint addresses: Issuer treasury addresses that hold unminted supply
- Bridge addresses: Cross-chain bridge escrow addresses (tracked separately for bridge flow analysis)

### Address Labeling

Addresses are labeled through multiple sources with the following priority:
1. **Manual Frontend Labels**: Labels added through the Artemis Terminal UI
2. **Global Labels**: Artemis-maintained database of known protocol addresses
3. **Bulk Manual Labels**: Batch-uploaded labels for specific projects
4. **External Labels**: Third-party data providers

**Key Categories**:
- `DeFi`: Decentralized finance protocols (DEXs, lending, etc.)
- `CEX`: Centralized exchange addresses
- `Bridge`: Cross-chain bridge contracts
- `MEV`: MEV bot addresses
- `market_maker`: Professional market maker addresses

### Geographic Labeling

Geographic attribution assigns country/region labels to blockchain addresses using multiple data sources with a defined priority hierarchy.

**Attribution Methods (in priority order)**:

1. **Exchange Labels** (`source = 'exchange-labels'`)
   - Highest confidence source
   - Uses known CEX deposit addresses where user geography is verified through KYC
   - Provides country-level precision

2. **IP Labels** (`source = 'ip-labels'`)
   - Derived from IP geolocation data captured at RPC nodes (via QuickNode)
   - Maps transaction-originating IP addresses to geographic locations
   - Provides country-level precision

3. **Address Propagation** (`source = 'address-propagation'`)
   - Inferred geography based on transaction patterns with already-labeled addresses
   - If an unlabeled address frequently transacts with addresses in a known geography, it inherits that attribution
   - Variable precision depending on the confidence of the inference

4. **Timezone Labels** (`source = 'timezone-labels'`)
   - Lowest confidence source
   - Infers region from transaction timing patterns (hour-of-day activity)
   - Only provides `region` classification (not country or subregion)
   - Used as fallback when other methods unavailable

**Coverage Notes**:
- Geographic labels are available for a subset of active addresses
- Coverage is higher for addresses that interact with centralized exchanges
- Some chains have better coverage than others based on data source availability
- All geographic attribution should be considered probabilistic estimation

### P2P Definition

A transfer is classified as P2P (Person-to-Person) when:

1. **Both parties are EOAs**:
   - For EVM chains: Neither address has deployed smart contract code
   - For Solana/non-EVM: Both addresses appear in the chain's EOA reference table

2. **Not an internal CEX movement**: The transfer is not between two wallets belonging to the same centralized exchange

3. **Valid transfer**:
   - `from_address != to_address`
   - Neither address is a burn/null address
   - Transfer amount > 0

**Rationale**: P2P metrics aim to capture genuine peer-to-peer value transfer, excluding:
- DeFi interactions (swaps, deposits, withdrawals)
- CEX operational movements
- Smart contract automated transfers
- Bot activity

---

## Supported Chains

The following chains have full stablecoin metrics coverage:

| Chain | Transfer Data | P2P Metrics | Notes |
|-------|---------------|-------------|-------|
| Ethereum | Yes | Yes | Full historical data |
| Solana | Yes | Yes | Data from Jan 2023 onwards (pre-2023 data quality issues) |
| Arbitrum | Yes | Yes | Full historical data |
| Base | Yes | Yes | Full historical data |
| Polygon | Yes | Yes | Full historical data |
| BSC | Yes | Yes | Full historical data |
| Optimism | Yes | Yes | Full historical data |
| Avalanche | Yes | Yes | Full historical data |
| Tron | Yes | Yes | Full historical data |
| TON | Yes | Yes | Full historical data |
| And 15+ additional chains | Yes | Yes | See full chain list in documentation |

---

## Data Freshness

- **Transfer data**: Updated continuously with ~15 minute lag from on-chain confirmation
- **Aggregated metrics**: Updated daily, typically available by 00:30 UTC for the previous day
- **Address labels**: Updated in near real-time when labels are modified

---

## Example Queries

### Daily PYUSD Transfer Volume (Ethereum)
```sql
SELECT
    date,
    SUM(transfer_volume) AS total_volume,
    COUNT(DISTINCT tx_hash) AS transaction_count,
    COUNT(DISTINCT from_address) AS unique_senders
FROM fact_ethereum_stablecoin_transfers
WHERE symbol = 'PYUSD'
  AND transfer_volume > 0
GROUP BY date
ORDER BY date DESC
```

### PYUSD Transfer Volume by Application Category
```sql
SELECT
    COALESCE(l.artemis_category_id, 'unlabeled') AS category,
    COUNT(DISTINCT t.tx_hash) AS transaction_count,
    SUM(t.transfer_volume) AS total_volume_usd
FROM fact_ethereum_stablecoin_transfers t
LEFT JOIN dim_all_addresses_labeled_gold l
    ON LOWER(t.from_address) = LOWER(l.address)
    AND l.chain = 'ethereum'
WHERE t.symbol = 'PYUSD'
  AND t.transfer_volume > 0
  AND t.date >= DATEADD('day', -30, CURRENT_DATE)
GROUP BY category
ORDER BY total_volume_usd DESC
```

### P2P vs Total Activity Ratio by Chain
```sql
SELECT
    chain,
    SUM(p2p_stablecoin_transfer_volume) / NULLIF(SUM(stablecoin_transfer_volume), 0) as p2p_ratio
FROM agg_daily_stablecoin_breakdown_with_labels_silver
WHERE date >= DATEADD('day', -30, CURRENT_DATE)
GROUP BY chain
ORDER BY p2p_ratio DESC
```

### PYUSD Transfer Volume by Country (with Geo Attribution)
```sql
SELECT
    g.country,
    g.region,
    COUNT(DISTINCT t.from_address) AS unique_senders,
    COUNT(DISTINCT t.tx_hash) AS transaction_count,
    SUM(t.transfer_volume) AS total_volume_usd
FROM fact_ethereum_stablecoin_transfers t
INNER JOIN dim_geo_address_labels g
    ON LOWER(t.from_address) = LOWER(g.address)
    AND g.chain = 'ethereum'
WHERE t.symbol = 'PYUSD'
  AND t.transfer_volume > 0
  AND t.date >= DATEADD('day', -30, CURRENT_DATE)
  AND g.country IS NOT NULL
GROUP BY g.country, g.region
ORDER BY total_volume_usd DESC
LIMIT 20
```

### Full Transfer Enrichment (Labels + Geography)
```sql
SELECT
    t.date,
    t.tx_hash,
    t.from_address,
    t.to_address,
    t.symbol,
    t.transfer_volume,
    -- Sender application context
    COALESCE(from_labels.friendly_name, 'Unknown') AS from_application,
    COALESCE(from_labels.artemis_category_id, 'unlabeled') AS from_category,
    -- Sender geography
    COALESCE(from_geo.country, 'Unknown') AS from_country,
    COALESCE(from_geo.region, 'Unknown') AS from_region,
    -- Receiver application context
    COALESCE(to_labels.friendly_name, 'Unknown') AS to_application,
    COALESCE(to_labels.artemis_category_id, 'unlabeled') AS to_category
FROM fact_ethereum_stablecoin_transfers t
-- Sender labels
LEFT JOIN dim_all_addresses_labeled_gold from_labels
    ON LOWER(t.from_address) = LOWER(from_labels.address)
    AND from_labels.chain = 'ethereum'
-- Sender geography
LEFT JOIN dim_geo_address_labels from_geo
    ON LOWER(t.from_address) = LOWER(from_geo.address)
    AND from_geo.chain = 'ethereum'
-- Receiver labels
LEFT JOIN dim_all_addresses_labeled_gold to_labels
    ON LOWER(t.to_address) = LOWER(to_labels.address)
    AND to_labels.chain = 'ethereum'
WHERE t.symbol = 'PYUSD'
  AND t.transfer_volume > 0
  AND t.date = CURRENT_DATE - 1
ORDER BY t.transfer_volume DESC
LIMIT 100
```

### Cross-Chain Stablecoin Activity Summary
```sql
-- Ethereum
SELECT
    'ethereum' AS chain,
    date,
    SUM(transfer_volume) AS total_volume,
    COUNT(DISTINCT from_address) AS unique_senders
FROM fact_ethereum_stablecoin_transfers
WHERE symbol = 'PYUSD'
  AND transfer_volume > 0
  AND date >= DATEADD('day', -30, CURRENT_DATE)
GROUP BY date

UNION ALL

-- Solana
SELECT
    'solana' AS chain,
    date,
    SUM(transfer_volume) AS total_volume,
    COUNT(DISTINCT from_address) AS unique_senders
FROM fact_solana_stablecoin_transfers
WHERE symbol = 'PYUSD'
  AND transfer_volume > 0
  AND date >= DATEADD('day', -30, CURRENT_DATE)
GROUP BY date

ORDER BY chain, date DESC
```

---

## Contact

For questions about this data dictionary or access to Artemis data products, please contact your Artemis account representative.
