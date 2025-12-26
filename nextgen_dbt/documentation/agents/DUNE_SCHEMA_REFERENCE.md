# Dune Analytics Schema Reference

**Purpose:** Reference document for Dune Analytics table schemas used in EVM chain migrations. This document summarizes the column structures from sample CSV files to help analysts understand Dune's data format.

**Source:** Sample CSV files from `nextgen_dbt/models/chains/evm/kaia/dune/development_assets/`

---

## Overview

Dune Analytics provides blockchain data in a consistent schema across EVM chains. This document describes the standard column structures for:
- **Blocks** (`blocks` table)
- **Transactions** (`transactions` table)
- **Logs/Events** (`logs` table)
- **Traces** (`traces` table)

**Note:** Column names are case-sensitive and use uppercase (e.g., `BLOCK_TIME`, `TX_HASH_HEX`).

---

## Blocks Table Schema

**Source Table:** `zksync_dune.<chain>.blocks`

### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `TIME` | `timestamp_ntz` | Block timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `NUMBER` | `number(38,0)` | Block number | Primary key |
| `GAS_LIMIT` | `number(38,0)` | Maximum gas allowed per block | |
| `GAS_USED` | `number(38,0)` | Total gas consumed in block | |
| `DIFFICULTY` | `number(38,0)` | Mining difficulty | |
| `TOTAL_DIFFICULTY` | `number(38,0)` | Cumulative difficulty | |
| `SIZE` | `number(38,0)` | Block size in bytes | |
| `BASE_FEE_PER_GAS` | `number(38,0)` | Base fee per gas (in Wei) | |
| `HASH` | `varchar` | Block hash (uppercase hex) | |
| `HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | Use this in Bronze |
| `PARENT_HASH` | `varchar` | Parent block hash (uppercase hex) | |
| `PARENT_HASH_HEX` | `varchar` | Parent block hash (lowercase hex with 0x prefix) | Use this in Bronze |
| `MINER` | `varchar` | Miner address (uppercase hex) | |
| `MINER_HEX` | `varchar` | Miner address (lowercase hex with 0x prefix) | Use this in Bronze |
| `NONCE` | `varchar` | Block nonce (hex string, e.g., `0000000000000000`) | Convert to number in Bronze |
| `NONCE_HEX` | `varchar` | Block nonce (lowercase hex with 0x prefix) | |
| `STATE_ROOT` | `varchar` | State root (uppercase hex) | |
| `STATE_ROOT_HEX` | `varchar` | State root (lowercase hex with 0x prefix) | Use this in Bronze |
| `TRANSACTIONS_ROOT` | `varchar` | Transactions root (uppercase hex) | |
| `TRANSACTIONS_ROOT_HEX` | `varchar` | Transactions root (lowercase hex with 0x prefix) | Use this in Bronze |
| `RECEIPTS_ROOT` | `varchar` | Receipts root (uppercase hex) | |
| `RECEIPTS_ROOT_HEX` | `varchar` | Receipts root (lowercase hex with 0x prefix) | Use this in Bronze |
| `DATE` | `date` | Block date (computed from TIME) | ✅ **Dune Simplification**: Pre-computed! |

### Key Observations

- **Hex Columns**: Dune provides both uppercase (no prefix) and lowercase (with `0x` prefix) versions
- **Use `*_HEX` columns**: Always use the `*_HEX` columns (lowercase with 0x prefix) in Bronze for consistency
- **NONCE**: Provided as hex string, needs conversion to number in Bronze
- **DATE**: Pre-computed by Dune (simplification vs Flipside)

---

## Transactions Table Schema

**Source Table:** `zksync_dune.<chain>.transactions`

### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `BLOCK_TIME` | `timestamp_ntz` | Transaction timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `BLOCK_NUMBER` | `number(38,0)` | Block number containing transaction | |
| `VALUE` | `varchar` | Transaction value in **scientific notation** (e.g., `1.5e+20`) | ⚠️ **Not precise** - use `VALUE_BINARY` |
| `VALUE_BINARY` | `varchar` | Transaction value as **hex string** (no 0x prefix, e.g., `00000000000000000000000000000000000000000000000340AAD21B3B700000`) | ✅ **Use this for precise values** |
| `GAS_LIMIT` | `number(38,0)` | Maximum gas allowed | |
| `GAS_PRICE` | `number(38,0)` | Gas price **in Wei** (1e18) | ✅ **Dune Simplification**: Already in Wei! |
| `GAS_PRICE_BINARY` | `varchar` | Gas price as hex string | |
| `GAS_USED` | `number(38,0)` | Gas consumed | |
| `FEE_PAYER` | `varchar` | Fee payer address (uppercase hex) | |
| `FEE_PAYER_HEX` | `varchar` | Fee payer address (lowercase hex with 0x prefix) | |
| `MAX_FEE_PER_GAS` | `number(38,0)` | Max fee per gas (EIP-1559, in Wei) | May be null |
| `MAX_PRIORITY_FEE_PER_GAS` | `number(38,0)` | Max priority fee per gas (EIP-1559, in Wei) | May be null |
| `PRIORITY_FEE_PER_GAS` | `number(38,0)` | Priority fee per gas (in Wei) | |
| `NONCE` | `number(38,0)` | Transaction nonce | ✅ **Already numeric** (unlike blocks) |
| `INDEX` | `number(38,0)` | Transaction index in block | Maps to `transaction_index` |
| `SUCCESS` | `boolean` | Transaction success status | |
| `FROM` | `varchar` | Sender address (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `FROM_HEX` | `varchar` | Sender address (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TO` | `varchar` | Recipient address (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `TO_HEX` | `varchar` | Recipient address (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `BLOCK_HASH` | `varchar` | Block hash (uppercase hex) | |
| `BLOCK_HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | |
| `DATA` | `varchar` | Transaction input data (uppercase hex) | |
| `DATA_HEX` | `varchar` | Transaction input data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `HASH` | `varchar` | Transaction hash (uppercase hex) | |
| `HASH_HEX` | `varchar` | Transaction hash (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TYPE` | `varchar` | Transaction type as **string** (e.g., `TxTypeLegacyTransaction`, `TxTypeEthereumAccessList`, `TxTypeEthereumDynamicFee`) | ⚠️ **Must parse to numeric** in Bronze |
| `ACCESS_LIST` | `variant` | EIP-2930 access list | May be null |
| `CHAIN_ID` | `varchar` | Chain ID as hex string (e.g., `0x2019` for Kaia) | Keep as varchar in RAW |
| `BLOCK_DATE` | `date` | Block date (computed from BLOCK_TIME) | ✅ **Dune Simplification**: Pre-computed! |

### Key Observations

- **VALUE vs VALUE_BINARY**: Always use `VALUE_BINARY` (hex) for precise values, not `VALUE` (scientific notation)
- **Gas Prices**: Already in Wei (no conversion needed, unlike Flipside which provides in Gwei)
- **Reserved Keywords**: `FROM` and `TO` must be quoted in SQL: `"FROM"`, `"TO"`
- **Transaction Types**: Provided as strings, must be parsed to numeric (0, 1, 2) in Bronze
- **NONCE**: Already numeric (unlike blocks which are hex strings)
- **CHAIN_ID**: Provided as hex string, keep as varchar in RAW

---

## Logs/Events Table Schema

**Source Table:** `zksync_dune.<chain>.logs`

**Note:** Dune calls this `logs`, but it's equivalent to `events` in other providers.

### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `BLOCK_TIME` | `timestamp_ntz` | Block timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `BLOCK_NUMBER` | `number(38,0)` | Block number | |
| `BLOCK_HASH` | `varchar` | Block hash (uppercase hex) | |
| `BLOCK_HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | |
| `CONTRACT_ADDRESS` | `varchar` | Contract address (uppercase hex) | |
| `CONTRACT_ADDRESS_HEX` | `varchar` | Contract address (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TOPIC0` | `varchar` | First topic (uppercase hex) | |
| `TOPIC0_HEX` | `varchar` | First topic (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TOPIC1` | `varchar` | Second topic (uppercase hex) | May be null |
| `TOPIC1_HEX` | `varchar` | Second topic (lowercase hex with 0x prefix) | May be null, use this in Bronze |
| `TOPIC2` | `varchar` | Third topic (uppercase hex) | May be null |
| `TOPIC2_HEX` | `varchar` | Third topic (lowercase hex with 0x prefix) | May be null, use this in Bronze |
| `TOPIC3` | `varchar` | Fourth topic (uppercase hex) | May be null |
| `TOPIC3_HEX` | `varchar` | Fourth topic (lowercase hex with 0x prefix) | May be null, use this in Bronze |
| `DATA` | `varchar` | Event data (uppercase hex) | |
| `DATA_HEX` | `varchar` | Event data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TX_HASH` | `varchar` | Transaction hash (uppercase hex) | |
| `TX_HASH_HEX` | `varchar` | Transaction hash (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `INDEX` | `number(38,0)` | Event index (log index) | Maps to `event_index` |
| `TX_INDEX` | `number(38,0)` | Transaction index in block | Maps to `transaction_index` |
| `BLOCK_DATE` | `date` | Block date (computed from BLOCK_TIME) | ✅ **Dune Simplification**: Pre-computed! |
| `TX_FROM` | `varchar` | Transaction sender (uppercase hex) | ✅ **Dune Simplification**: Directly in logs! |
| `TX_FROM_HEX` | `varchar` | Transaction sender (lowercase hex with 0x prefix) | ✅ **Dune Simplification**: Directly in logs! |
| `TX_TO` | `varchar` | Transaction recipient (uppercase hex) | ✅ **Dune Simplification**: Directly in logs! |
| `TX_TO_HEX` | `varchar` | Transaction recipient (lowercase hex with 0x prefix) | ✅ **Dune Simplification**: Directly in logs! |

### Key Observations

- **TX_FROM_HEX and TX_TO_HEX**: ✅ **Major Simplification** - Dune provides transaction addresses directly in logs, eliminating need to join to transactions table
- **Topics**: Use `*_HEX` columns (lowercase with 0x prefix) for consistency
- **BLOCK_DATE**: Pre-computed by Dune (simplification vs Flipside)
- **Topics Array**: Build in Bronze using `ARRAY_COMPACT(ARRAY_CONSTRUCT(topic0_hex, topic1_hex, topic2_hex, topic3_hex))`

---

## Traces Table Schema

**Source Table:** `zksync_dune.<chain>.traces`

### Columns

| Column Name | Data Type | Description | Notes |
|------------|-----------|-------------|-------|
| `BLOCK_TIME` | `timestamp_ntz` | Block timestamp (America/Los_Angeles timezone) | Convert to UTC in Bronze |
| `BLOCK_NUMBER` | `number(38,0)` | Block number | |
| `VALUE` | `number(38,0)` | Trace value (in Wei) | ✅ **Already numeric** |
| `VALUE_BINARY` | `varchar` | Trace value as hex string | |
| `GAS` | `number(38,0)` | Gas allocated | |
| `GAS_USED` | `number(38,0)` | Gas consumed | |
| `BLOCK_HASH` | `varchar` | Block hash (uppercase hex) | |
| `BLOCK_HASH_HEX` | `varchar` | Block hash (lowercase hex with 0x prefix) | |
| `SUCCESS` | `boolean` | Trace success status | |
| `TX_INDEX` | `number(38,0)` | Transaction index in block | Maps to `transaction_index` |
| `TX_FROM` | `varchar` | Transaction sender (uppercase hex) | |
| `TX_FROM_HEX` | `varchar` | Transaction sender (lowercase hex with 0x prefix) | |
| `TX_TO` | `varchar` | Transaction recipient (uppercase hex) | |
| `TX_TO_HEX` | `varchar` | Transaction recipient (lowercase hex with 0x prefix) | |
| `SUB_TRACES` | `number(18,0)` | Number of sub-traces | |
| `ERROR` | `varchar` | Error message (if failed) | May be null |
| `TX_SUCCESS` | `boolean` | Transaction success status | |
| `TX_HASH` | `varchar` | Transaction hash (uppercase hex) | |
| `TX_HASH_HEX` | `varchar` | Transaction hash (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `FROM` | `varchar` | Trace sender (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `FROM_HEX` | `varchar` | Trace sender (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TO` | `varchar` | Trace recipient (uppercase hex) | ⚠️ **Reserved keyword** - quote in SQL |
| `TO_HEX` | `varchar` | Trace recipient (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `TRACE_ADDRESS` | `varchar` | Trace address (array notation, e.g., `[0, 1, 2]`) | Used to compute `trace_index` |
| `TYPE` | `varchar` | Trace type (e.g., `CALL`, `DELEGATECALL`, `STATICCALL`, `CREATE`, etc.) | |
| `ADDRESS` | `varchar` | Contract address (uppercase hex) | |
| `ADDRESS_HEX` | `varchar` | Contract address (lowercase hex with 0x prefix) | |
| `CODE` | `varchar` | Contract code (uppercase hex) | |
| `CODE_HEX` | `varchar` | Contract code (lowercase hex with 0x prefix) | |
| `CALL_TYPE` | `varchar` | Call type (e.g., `call`, `delegatecall`, `staticcall`) | |
| `INPUT` | `varchar` | Input data (uppercase hex) | |
| `INPUT_HEX` | `varchar` | Input data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `OUTPUT` | `varchar` | Output data (uppercase hex) | |
| `OUTPUT_HEX` | `varchar` | Output data (lowercase hex with 0x prefix) | ✅ **Use this in Bronze** |
| `REFUND_ADDRESS` | `varchar` | Refund address (uppercase hex) | May be null |
| `REFUND_ADDRESS_HEX` | `varchar` | Refund address (lowercase hex with 0x prefix) | May be null |
| `REVERT_REASON` | `varchar` | Revert reason (if reverted) | May be null |
| `BLOCK_DATE` | `date` | Block date (computed from BLOCK_TIME) | ✅ **Dune Simplification**: Pre-computed! |

### Key Observations

- **TRACE_ADDRESS**: Provided as array notation string (e.g., `"[0, 1, 2]"`), used to compute `trace_index` in Bronze
- **VALUE**: Already numeric (unlike transactions which may be hex)
- **Reserved Keywords**: `FROM` and `TO` must be quoted in SQL
- **BLOCK_DATE**: Pre-computed by Dune (simplification vs Flipside)

---

## Common Patterns

### Hex Column Naming

Dune provides two versions of hex columns:
- **Uppercase** (no prefix): `HASH`, `FROM`, `TO`
- **Lowercase with 0x prefix** (suffix `_HEX`): `HASH_HEX`, `FROM_HEX`, `TO_HEX`

**Best Practice:** Always use `*_HEX` columns (lowercase with 0x prefix) in Bronze for consistency.

### Timezone Handling

All timestamp columns (`TIME`, `BLOCK_TIME`) are in `America/Los_Angeles` timezone. Convert to UTC in Bronze:
```sql
CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', BLOCK_TIME)::timestamp_ntz(9) as block_timestamp
```

### Date Columns

Dune provides pre-computed `DATE` or `BLOCK_DATE` columns. Use these directly:
```sql
BLOCK_DATE::date as block_date  -- No computation needed!
```

### Reserved Keywords

Columns `FROM` and `TO` are SQL reserved keywords. Quote them in RAW layer:
```sql
"FROM"::varchar(16777216) as "FROM",
"TO"::varchar(16777216) as "TO",
```

Then map to standardized names in Bronze:
```sql
lower(rt.FROM_HEX)::varchar(16777216) as from_address,
lower(rt.TO_HEX)::varchar(16777216) as to_address,
```

---

## Dune Simplifications Summary

1. ✅ **BLOCK_DATE**: Pre-computed (no need to compute from timestamp)
2. ✅ **TX_FROM_HEX, TX_TO_HEX in Logs**: Directly in logs table (no join needed)
3. ✅ **Gas Prices in Wei**: Already in Wei (no Gwei conversion needed)
4. ✅ **Consistent Schema**: Same schema across all EVM chains

---

## Reference

- **Sample Data**: `nextgen_dbt/models/chains/evm/kaia/dune/development_assets/zksync_dune_kaia_*.csv`
- **Implementation Example**: `nextgen_dbt/models/chains/evm/kaia/dune/raw/raw_kaia_*.sql`

---

*This document is based on Kaia sample data but applies to all Dune-provided EVM chains.*

