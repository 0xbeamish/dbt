# Gnosis Chain Contract Addresses

> **Status (2026-05-06):** All 5 addresses below have been added to `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`, and the `gnosispay` protocol exists in `protocols_seed.csv`. The Action Items section is complete; the Research Questions remain open as historical notes (Monerium attribution, aggregator function, etc.).

## Summary

Contract addresses discovered in legacy Gnosis code for classification and addition to `protocol_contracts_seed.csv`.

---

## Token Contracts (Gnosis Chain)

### 1. EURe (Euro Stablecoin) - New Contract
- **Address**: `0x420ca0f9b9b604ce0fd9c18ef134c705e5fa3430`
- **Chain**: gnosis
- **Type**: token
- **Subtype**: erc20
- **Asset Class**: stablecoin
- **Symbol**: EURe
- **Decimals**: 18
- **Active Since**: 2024-09-01
- **Source**: models/staging/gnosispay/fact_gnosispay_transfers.sql

### 2. EURe (Euro Stablecoin) - Old Contract
- **Address**: `0xcb444e90d8198415266c6a2724b7900fb12fc56e`
- **Chain**: gnosis
- **Type**: token
- **Subtype**: erc20
- **Asset Class**: stablecoin
- **Symbol**: EURe
- **Decimals**: 18
- **Deprecated**: 2024-09-01 (replaced by new contract)
- **Source**: models/staging/gnosispay/fact_gnosispay_transfers.sql

### 3. GBPe (British Pound Stablecoin)
- **Address**: `0x5cb9073902f2035222b9749f8fb0c9bfe5527108`
- **Chain**: gnosis
- **Type**: token
- **Subtype**: erc20
- **Asset Class**: stablecoin
- **Symbol**: GBPe
- **Decimals**: 18
- **Source**: models/staging/gnosispay/fact_gnosispay_transfers.sql

---

## Protocol Addresses (Gnosis Chain)

### 4. Gnosis Pay Aggregator
- **Address**: `0x4822521e6135cd2599199c83ea35179229a172ee`
- **Chain**: gnosis
- **Type**: router (or treasury - need clarification)
- **Protocol**: gnosispay
- **Description**: Gnosis Pay aggregator contract
- **Source**: models/staging/gnosispay/fact_gnosispay_transfers.sql

### 5. Gnosis Pay Sales Address
- **Address**: `0x3d4fd6a1a7a1382ae1d62c3dd7247254a0236847`
- **Chain**: gnosis
- **Type**: treasury
- **Protocol**: gnosispay
- **Description**: Gnosis Pay sales address
- **Source**: models/staging/gnosispay/fact_gnosispay_transfers.sql

---

## Reference Addresses (Other Chains)

### 6. DAI (Ethereum)
- **Address**: `0x6b175474e89094c44da98b954eedeac495271d0f`
- **Chain**: ethereum
- **Type**: token
- **Subtype**: erc20
- **Asset Class**: stablecoin
- **Symbol**: DAI
- **Usage**: Price reference in fact_gnosis_daa_txns_gas_gas_usd.sql
- **Note**: Already exists in protocol_contracts_seed.csv (no action needed)

---

## Action Items

### Immediate (for migration completion):
1. Research EURe and GBPe protocols/issuers (Monerium?)
2. Verify decimals and token symbols on Gnosis block explorer
3. Classify Gnosis Pay contracts (router vs treasury vs other)
4. Add `gnosispay` protocol to `protocols_seed.csv` if not exists
5. Add all 5 Gnosis addresses to `protocol_contracts_seed.csv`

### Research Questions:
- Who issues EURe and GBPe? (Likely Monerium)
- Why was EURe contract replaced in Sept 2024?
- What is the exact function of the "aggregator" contract?
- Are there other Gnosis Pay contracts not captured in legacy code?

### Low Priority:
- Consider adding more comprehensive Gnosis Pay contract coverage
- Check if other fiat-backed stablecoins exist on Gnosis (USDe, etc.)
