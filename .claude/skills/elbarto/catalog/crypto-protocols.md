# Crypto Protocols — COMMON Database

### COMMON.PROD_CORE.EZ_PROTOCOL_DATAHUB
<!-- huntress:auto — do not edit this block -->
- **Database:** COMMON
- **Schema:** PROD_CORE
- **Rows:** ~502,000
- **Columns:** DATE (DATE), ARTEMIS_ID (VARCHAR), SECTORS (VARIANT — JSON array), DAU (NUMBER), TXNS (NUMBER), SPOT_VOLUME (NUMBER), PERP_VOLUME (NUMBER), FEES (NUMBER), REVENUE (NUMBER), TVL (NUMBER), LENDING_LOANS (NUMBER), LENDING_DEPOSITS (NUMBER), PRICE (NUMBER), MARKET_CAP (NUMBER), FDMC (NUMBER), TOKEN_VOLUME (NUMBER)
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Daily protocol-level metrics for 413 crypto protocols/chains. Primary table for crypto analysis.
- **Join key:** ARTEMIS_ID (joins across all COMMON tables via ARTEMIS_ID + DATE)
- **Enum values:**
  - SECTORS examples: ["chain","l1"], ["dex"], ["lending","defi"]
- **Gotchas:** ARTEMIS_ID uses text slugs: "ethereum", "uniswap", "aave". SECTORS is a JSON array — use ARRAY_CONTAINS('dex'::VARIANT, SECTORS) to filter.
<!-- /annotations -->

### COMMON.PROD_CORE.EZ_PROTOCOL_DATAHUB_BY_CHAIN
<!-- huntress:auto — do not edit this block -->
- **Database:** COMMON
- **Schema:** PROD_CORE
- **Rows:** ~531,000
- **Columns:** DATE (DATE), ARTEMIS_ID (VARCHAR), SECTORS (VARIANT — JSON array), DAU (NUMBER), TXNS (NUMBER), SPOT_VOLUME (NUMBER), PERP_VOLUME (NUMBER), FEES (NUMBER), REVENUE (NUMBER), TVL (NUMBER), LENDING_LOANS (NUMBER), LENDING_DEPOSITS (NUMBER), PRICE (NUMBER), MARKET_CAP (NUMBER), FDMC (NUMBER), TOKEN_VOLUME (NUMBER), CHAIN (VARCHAR)
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Protocol metrics broken down by chain for multi-chain protocols. 163 distinct ARTEMIS_IDs, 79 distinct chains.
- **Gotchas:** Use for breaking down multi-chain protocols by chain. Fan-out warning: joining this to the base table multiplies rows.
<!-- /annotations -->

### COMMON.PROD_CORE.EZ_STABLECOIN_METRICS
<!-- huntress:auto — do not edit this block -->
- **Database:** COMMON
- **Schema:** PROD_CORE
- **Rows:** ~260,000
- **Columns:** DATE (DATE), CHAIN (VARCHAR), SYMBOL (VARCHAR), STABLECOIN_TRANSFER_VOLUME (NUMBER), STABLECOIN_DAILY_TXNS (NUMBER), ARTEMIS_STABLECOIN_TRANSFER_VOLUME (NUMBER), P2P_STABLECOIN_TRANSFER_VOLUME (NUMBER), DAU (NUMBER), AVG_TXN_VALUE (NUMBER), STABLECOIN_SUPPLY (NUMBER)
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Aggregated stablecoin metrics at DATE/CHAIN/SYMBOL level. 120 stablecoins, 25 chains. Useful as leading indicator for DeFi activity.
- **Enum values:**
  - Three metric tiers — raw (STABLECOIN_*), Artemis-filtered (ARTEMIS_STABLECOIN_*), P2P-filtered (P2P_STABLECOIN_*)
- **Gotchas:** Rising stablecoin volume on a chain often precedes DeFi activity growth.
<!-- /annotations -->

### COMMON.PROD_CORE.EZ_STABLECOIN_METRICS_BY_ADDRESS
<!-- huntress:auto — do not edit this block -->
- **Database:** COMMON
- **Schema:** PROD_CORE
- **Rows:** ~170 BILLION
- **Columns:** DATE (DATE), ADDRESS (VARCHAR), FRIENDLY_NAME (VARCHAR), ARTEMIS_APPLICATION_ID (VARCHAR), APPLICATION (VARCHAR), ARTEMIS_CATEGORY_ID (VARCHAR), IS_WALLET (BOOLEAN), SYMBOL (VARCHAR), STABLECOIN_TRANSFER_VOLUME (NUMBER), STABLECOIN_DAILY_TXNS (NUMBER), STABLECOIN_SUPPLY (NUMBER), CHAIN (VARCHAR)
- **Safety tier:** Large — USE EXTREME CAUTION
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Address-level stablecoin flow data. Extremely large table.
- **Mandatory filters:** DATE range (max 30 days) + at least one of: CHAIN, SYMBOL, ARTEMIS_APPLICATION_ID. ALL THREE FILTER TYPES RECOMMENDED.
- **Gotchas:** ARTEMIS_APPLICATION_ID joins to ARTEMIS_ID in EZ_PROTOCOL_DATAHUB (semantic join, not formal FK). Always aggregate or use tight filters.
<!-- /annotations -->
