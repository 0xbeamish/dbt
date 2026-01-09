# Stablecoin Contract Extraction Summary

**Date:** 2026-01-05
**Task:** Phase 2 - Data Migration (Task 2.1)
**Status:** ✅ Completed
**Script:** `nextgen_dbt/dbt_scripts/extract_stablecoin_contracts.py`

---

## Overview

Successfully extracted stablecoin contract metadata from 26 legacy VALUES statements across multiple chains. This extraction is part of the Applications → Protocols refactor initiative, specifically building the new `dim_protocol_contracts` dimension.

## Extraction Statistics

### Summary
- **Total Contracts Extracted:** 222
- **Unique Chains:** 19
- **Unique Token Symbols:** 89
- **Source Files Processed:** 26
- **Output File:** `models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`

### Contracts by Chain

| Chain | Contracts | Artemis Chain ID | Notes |
|-------|-----------|------------------|-------|
| ethereum | 64 | `eip155:1` | Largest chain, includes major stablecoins and RWA tokens |
| bsc | 23 | `eip155:56` | BSC-specific stablecoins |
| arbitrum | 21 | `eip155:42161` | L2 deployments |
| celo | 17 | `eip155:42220` | Many Celo-specific currency stablecoins (cEUR, cREAL, etc.) |
| polygon | 17 | `eip155:137` | Polygon deployments |
| avalanche | 15 | `eip155:43114` | Avalanche C-Chain |
| base | 14 | `eip155:8453` | Coinbase L2 |
| optimism | 10 | `eip155:10` | Optimism L2 |
| hyperevm | 7 | `eip155:hyperevm` | HyperEVM (chain ID TBD) |
| mantle | 5 | `eip155:5000` | Mantle Network |
| kaia | 5 | `eip155:8217` | Kaia (formerly Klaytn) |
| aptos | 4 | `aptos:aptos` | Non-EVM: Aptos blockchain |
| monad | 4 | `eip155:monad` | Monad (chain ID TBD) |
| plasma | 4 | `eip155:13375` | Plasma Network |
| katana | 3 | `eip155:1261120` | Katana testnet |
| linea | 3 | `eip155:59144` | Linea zkEVM |
| sei | 3 | `sei:sei` | Non-EVM: Sei Network |
| sonic | 2 | `eip155:146` | Sonic Network |
| blast | 1 | `eip155:81457` | Blast L2 |

### Top 20 Protocols by Contract Count

| Protocol ID | Contracts | Primary Tokens |
|-------------|-----------|----------------|
| circle | 27 | USDC, EURC |
| tether | 20 | USDT, EURT |
| blackrock | 8 | BUIDL |
| dai | 7 | DAI |
| frax | 7 | FRAX, FRXUSD |
| inverse | 6 | DOLA |
| curve | 6 | crvUSD |
| ondo | 6 | USDY, OUSG |
| franklin_templeton | 6 | BENJI |
| agora | 6 | AUSD |
| janus_henderson | 5 | JTRSY |
| wisdomtree | 5 | WTGXX |
| trueusd | 5 | TUSD |
| ethena | 4 | USDe |
| abracadabra | 4 | MIM |
| synthetix | 3 | S_USD (sUSD) |
| usdx_money | 3 | USDX |
| tron_dao | 3 | USDD |
| rupiah_token | 3 | IDRT |
| idrx | 3 | IDRX |

---

## Data Quality

### Successfully Mapped Symbols

67 token symbols were successfully mapped to protocol_id using the `SYMBOL_TO_PROTOCOL` dictionary:

- **Major stablecoins:** USDC (circle), USDT (tether), DAI (dai), BUSD (busd)
- **Algorithmic stablecoins:** FRAX, crvUSD, GHO, DOLA, USDe
- **RWA tokens:** BUIDL (blackrock), BENJI (franklin_templeton), OUSG (ondo)
- **Euro stablecoins:** EURC (circle), EURT (tether), EURA (angle), EURS (stasis)
- **Other currencies:** IDRT, IDRX, TRYB, GYEN, XSGD

### Unmapped Symbols (Fallback to Lowercase)

22 token symbols had no explicit mapping and used fallback `protocol_id = symbol.lower()`:

| Symbol | Fallback Protocol ID | Chain | Likely Protocol |
|--------|---------------------|-------|-----------------|
| cREAL | creal | celo | Celo Brazilian Real |
| cEUR | celo | celo | Celo Euro (mapped correctly) |
| cKES | ckes | celo | Celo Kenyan Shilling |
| cGHS | cghs | celo | Celo Ghanaian Cedi |
| cJPY | cjpy | celo | Celo Japanese Yen |
| cNGN | cngn | celo | Celo Nigerian Naira |
| cCHF | cchf | celo | Celo Swiss Franc |
| cGBP | cgbp | celo | Celo British Pound |
| cAUD | caud | celo | Celo Australian Dollar |
| cCAD | ccad | celo | Celo Canadian Dollar |
| cZAR | czar | celo | Celo South African Rand |
| USDGLO | usdglo | celo | Glo Dollar (should map to `glo_dollar`) |
| PUSO | puso | celo | Philippine Peso stablecoin |
| syrupUSDT | syrupusdt | plasma | Syrup Finance USDT wrapper |
| USDB | usdb | blast | Blast USD |
| USDF | usdf | bsc | BSC-USD (StakeStone) |
| LISUSD | lisusd | bsc | Lista DAO lisUSD |
| cgUSD | cgusd | base | Coinbase Global USD |
| USDH | usdh | hyperevm | HyperEVM USD |
| feUSD | feusd | hyperevm | HyperEVM feUSD |
| USDXL | usdxl | hyperevm | HyperEVM USDXL |
| AZND | aznd | monad | Monad AZND |
| USDT0 | usdt0 | monad | Monad USDT variant |

### Missing Source Files

6 chains have stablecoin contract files but no VALUES statements yet:

- **solana** - Solana uses different address format (base58)
- **ton** - TON uses different address format
- **tron** - TRON uses different address format
- **sui** - Sui uses object IDs, not addresses
- **stellar** - Stellar uses asset codes
- **ripple** - Ripple uses currency codes
- **near** - NEAR uses account IDs

These non-EVM chains require different extraction logic and will be handled separately.

---

## Schema Specification

### CSV Output Format

```csv
protocol_id,artemis_chain_id,contract_address,contract_type,contract_subtype,token_symbol,token_name,decimals,deployment_block,deployment_date,deployment_tx_hash,deployer_address,description,is_proxy,implementation_address,is_active,deprecated_date,replacement_contract_id,source_system,source_identifier,first_observed_run_id
```

### Field Mappings

| Field | Source | Transformation | Example |
|-------|--------|----------------|---------|
| `protocol_id` | Mapped from symbol | `SYMBOL_TO_PROTOCOL` lookup | `circle` |
| `artemis_chain_id` | Chain name | `CHAIN_MAPPINGS` (CAIP-2) | `eip155:1` |
| `contract_address` | VALUES statement | Lowercased | `0xa0b86991c...` |
| `contract_type` | Static | Always `'token'` | `token` |
| `contract_subtype` | Static | Always `'erc20'` | `erc20` |
| `token_symbol` | VALUES statement | Direct copy | `USDC` |
| `token_name` | N/A | `NULL` (not in VALUES) | |
| `decimals` | VALUES statement | Integer | `6` |
| `deployment_block` | N/A | `NULL` | |
| `deployment_date` | N/A | `NULL` | |
| `deployment_tx_hash` | N/A | `NULL` | |
| `deployer_address` | N/A | `NULL` | |
| `description` | Generated | `"{symbol} stablecoin contract on {chain}"` | `USDC stablecoin contract on ethereum` |
| `is_proxy` | N/A | `NULL` | |
| `implementation_address` | N/A | `NULL` | |
| `is_active` | Static | Always `True` | `True` |
| `deprecated_date` | N/A | `NULL` | |
| `replacement_contract_id` | N/A | `NULL` | |
| `source_system` | Static | Always `'legacy_migration'` | `legacy_migration` |
| `source_identifier` | Generated | `"{chain}_{symbol.lower()}"` | `ethereum_usdc` |
| `first_observed_run_id` | N/A | `NULL` | |

---

## Example Records

### USDC on Ethereum (Circle)

```csv
circle,eip155:1,0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48,token,erc20,USDC,,6,,,,,USDC stablecoin contract on ethereum,,,True,,,legacy_migration,ethereum_usdc,
```

### DAI on Polygon (MakerDAO)

```csv
dai,eip155:137,0x8f3cf7ad23cd3cadbD9735aff958023239c6a063,token,erc20,DAI,,18,,,,,DAI stablecoin contract on polygon,,,True,,,legacy_migration,polygon_dai,
```

### BUIDL on Arbitrum (BlackRock)

```csv
blackrock,eip155:42161,0xa6525ae43edcd03dc08e775774dcabd3bb925872,token,erc20,BUIDL,,6,,,,,BUIDL stablecoin contract on arbitrum,,,True,,,legacy_migration,arbitrum_buidl,
```

---

## Known Issues & Improvements Needed

### 1. Protocol Mapping Gaps

**Issue:** 22 symbols fallback to lowercase protocol_id

**Impact:** Low - Most are Celo currency stablecoins (cREAL, cKES, etc.) or chain-specific tokens

**Fix:** Add mappings to `SYMBOL_TO_PROTOCOL` dictionary:

```python
# Celo currencies (Mento protocol)
'CREAL': 'mento',
'CKES': 'mento',
'CGHS': 'mento',
'CJPY': 'mento',
'CNGN': 'mento',
'CCHF': 'mento',
'CGBP': 'mento',
'CAUD': 'mento',
'CCAD': 'mento',
'CZAR': 'mento',

# Others
'USDGLO': 'glo_dollar',
'USDB': 'blast_usdb',
'USDF': 'stakestone',
'LISUSD': 'lista_dao',
```

### 2. Missing Metadata

**Fields with NULL values:**
- `token_name` - Not present in VALUES statements
- `deployment_block`, `deployment_date`, `deployment_tx_hash` - Requires on-chain lookup
- `deployer_address` - Requires on-chain lookup
- `is_proxy`, `implementation_address` - Requires contract verification
- `first_observed_run_id` - Will be populated by dbt pipeline

**Enhancement:** Create follow-up script to enrich with on-chain data using Etherscan API / chain explorers.

### 3. Contract Subtype Granularity

**Current:** All contracts set to `'erc20'`

**Enhancement:** Distinguish between:
- `'erc20'` - Standard ERC-20 stablecoins
- `'erc4626'` - Yield-bearing stablecoins (e.g., sDAI, USDe)
- `'wrapped'` - Wrapped assets (e.g., syrupUSDT)

### 4. Non-EVM Chain Support

**Missing:** Solana, TON, TRON, Sui, Stellar, Ripple, NEAR

**Reason:** Different address formats (base58, object IDs, account IDs)

**Next Steps:** Create separate extraction scripts for non-EVM chains.

### 5. Duplicate Contract Detection

**Issue:** Some chains have multiple versions of the same token:
- Kaia: 2x USDC contracts (native + bridged)
- Kaia: 3x USDT contracts
- Ethereum: 2x BUIDL contracts (different addresses)

**Impact:** Low - Legitimate duplicates (bridged vs native tokens)

**Enhancement:** Add `contract_subtype` or metadata to distinguish:
- `'native'` vs `'bridged'`
- Bridge protocol (e.g., `'wormhole'`, `'layerzero'`)

---

## Next Steps

### Immediate (Phase 2 Continued)

1. ✅ **Task 2.1:** Extract stablecoin contracts (COMPLETED)
2. **Task 2.2:** Extract stablecoin special addresses (premint, bridge)
   - Parse `fact_*_stablecoin_premint_addresses.sql`
   - Parse `fact_*_stablecoin_bridge_addresses.sql`
   - Generate `protocol_special_addresses_seed.csv`
3. **Task 2.3:** Enhance protocols seed with new fields
   - Add `protocol_name_clean`, `aliases`, `protocol_type`
   - Generate using Python script

### Phase 3: Directory Structure Setup

4. **Task 3.1:** Create directory structure
   - `dimensions/protocols/` (renamed from `applications/`)
   - `dimensions/protocol_contracts/` (NEW)
   - `dimensions/protocol_special_addresses/` (NEW)

5. **Task 3.2:** Set up RAW → BRONZE → SILVER → GOLD pipeline structure

### Phase 4: Implementation

6. Build `dim_protocol_contracts` pipeline
7. Build `dim_protocol_special_addresses` pipeline
8. Refactor `dim_applications` → `dim_protocols`

---

## Validation Queries

### Check Total Contracts by Protocol

```sql
SELECT
    protocol_id,
    COUNT(*) AS contract_count,
    COUNT(DISTINCT artemis_chain_id) AS chain_count
FROM protocol_contracts_seed
GROUP BY protocol_id
ORDER BY contract_count DESC
LIMIT 20;
```

### Verify Chain Distribution

```sql
SELECT
    artemis_chain_id,
    COUNT(*) AS contract_count,
    COUNT(DISTINCT protocol_id) AS unique_protocols
FROM protocol_contracts_seed
GROUP BY artemis_chain_id
ORDER BY contract_count DESC;
```

### Find Potential Duplicates

```sql
SELECT
    artemis_chain_id,
    contract_address,
    COUNT(*) AS occurrences,
    ARRAY_AGG(DISTINCT protocol_id) AS protocols,
    ARRAY_AGG(DISTINCT token_symbol) AS symbols
FROM protocol_contracts_seed
GROUP BY artemis_chain_id, contract_address
HAVING COUNT(*) > 1;
```

---

## References

- **Refactor Plan:** `/nextgen_dbt/documentation/plans/APPLICATIONS_TO_PROTOCOLS_REFACTOR_PLAN.md`
- **Schema Spec:** `/nextgen_dbt/documentation/plans/PROTOCOL_DIMENSIONS_SCHEMA_SPECIFICATION.md`
- **Extraction Script:** `/nextgen_dbt/dbt_scripts/extract_stablecoin_contracts.py`
- **Output CSV:** `/nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`

---

**Document Version:** 1.0
**Last Updated:** 2026-01-05
**Status:** Complete - Ready for Task 2.2 (Special Addresses Extraction)
