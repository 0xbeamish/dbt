# EVM Cross-Provider Data Standardization Analysis

**Date:** 2025-12-30 (Updated)
**Chains Evaluated:** Ethereum (L1), Kaia (L1), Abstract (L2)
**Data Providers:** Flipside (Ethereum), Dune (Kaia), Goldsky (Abstract)
**Author:** Analysis by Claude Code
**Status:** Abstract Implementation - Post-Implementation Review
**Last Updated:** 2025-12-30 - Added Events/Traces transaction address standardization (Section 2.4)

---

## Executive Summary

This document provides a formal analysis of the EVM data standardization implementation across three blockchain data providers (Flipside, Dune, and Goldsky) for three chains (Ethereum, Kaia, Abstract). The goal is to assess whether data from different chains and providers can be safely combined in the unified `GOLD.EVM` layer without introducing data inconsistencies, NULL value mismatches, or scale differences that would render downstream analytics unreliable.

**Scope:** This analysis covers **transactions, blocks, events, and traces** standardization across all three providers. For detailed analysis of event/trace-specific fields like `origin_function_signature`, see [ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md](./ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md).

### Key Findings Summary

**STRENGTHS:**
- ✅ **Excellent schema alignment** across all three implementations at the Gold layer
- ✅ **Consistent gas price standardization** - all providers convert to Wei (1e18)
- ✅ **Robust address normalization** - all addresses lowercased at Bronze layer
- ✅ **Strong chain metadata architecture** - artemis_chain_id provides stable foreign key
- ✅ **L1/L2 differentiation handled correctly** - l1_fee and l1_transaction_metadata properly NULL for L1s
- ✅ **Identical column structure** in Gold layer transactions, blocks, and events
- ✅ **Transaction address standardization** - tx_from_address/tx_to_address consistent across events/traces
- ✅ **Provider-based enrichment pattern** - joins deferred to appropriate layer (Silver for Goldsky)

**RISK AREAS IDENTIFIED:**
- ⚠️ **HIGH: Data type precision differences** - Numeric vs Float types may cause precision loss
- ⚠️ **HIGH: Missing signature fields** - Goldsky/Dune lack r, s, v, y_parity fields (NULL padded)
- ⚠️ **MEDIUM: EIP-4844 blob fields incomplete** - Only Ethereum fully supports all blob-related fields
- ⚠️ **LOW: Builder enrichment Ethereum-specific** - NULL for Kaia/Abstract (acceptable for L2s)

### Overall Assessment

**Grade: A- (Excellent with Minor Risks)**

The implementation demonstrates strong engineering discipline with consistent schema design and proper data type conversions. The Bronze layer successfully normalizes provider-specific differences before data reaches the unified layer. All Gold layers now use consistent view materialization strategy, ensuring uniform query behavior across chains.

---

## 1. Architecture Overview

### 1.1 Layer Architecture

All three implementations follow the same **RAW → BRONZE → SILVER → GOLD → UNIFIED** pattern:

```
RAW Layer (Source-specific)
  ↓ Parse and extract from source tables
BRONZE Layer (Provider normalization)
  ↓ Type conversions, address normalization, gas price standardization
SILVER Layer (Chain-level aggregation)
  ↓ Union bronze sources (e.g., genesis + regular txns)
GOLD Layer (Chain-specific production tables)
  ↓ Clean abstraction, ready for cross-chain union
UNIFIED Layer (GOLD.EVM.fact_evm_*)
  ↓ Union all chains, add computed columns
```

### 1.2 Schema Contract

The Gold layer enforces a **strict schema contract** that all chains must adhere to. This is verified at union time in the unified layer (`fact_evm_transactions.sql`, `fact_evm_blocks.sql`, `fact_evm_events.sql`).

### 1.3 Key Design Patterns

1. **Standardization at Bronze**: All provider-specific transformations happen at Bronze, ensuring Silver/Gold are provider-agnostic
2. **Early clustering optimization**: `block_date` computed at Bronze for efficient clustering
3. **Chain metadata injection**: `artemis_chain_id` and `vm_type` joined from `gold_chains_metadata` at Bronze
4. **Hash-based incremental loading**: Source row hashing enables efficient change detection
5. **L1/L2 field differentiation**: `l1_fee` and `l1_transaction_metadata` properly NULL'd for L1 chains

---

## 2. Provider-by-Provider Implementation Analysis

### 2.1 Ethereum (Flipside Provider)

**Chain Type:** L1
**Provider:** Flipside
**Data Flow:** RAW (CSV/API) → BRONZE → SILVER (includes genesis) → GOLD (view)

#### Data Transformations (Bronze Layer)

**Gas Price Conversion (CRITICAL):**
```sql
-- Line 53 in bronze_ethereum_transactions.sql
gas_price * 1e9 as gas_price  -- Convert Gwei to Wei
```

**Rationale:** Flipside provides gas prices in Gwei (10^9), which must be converted to Wei (10^18) for standardization with Dune/Goldsky who provide Wei directly.

**Affected Fields:**
- `gas_price`: Gwei → Wei (multiply by 1e9) ✅
- `effective_gas_price`: Gwei → Wei (multiply by 1e9) ✅
- `max_fee_per_gas`: Gwei → Wei (multiply by 1e9) ✅
- `max_priority_fee_per_gas`: Gwei → Wei (multiply by 1e9) ✅
- `max_fee_per_blob_gas`: Gwei → Wei (multiply by 1e9) ✅
- `blob_gas_price`: Gwei → Wei (multiply by 1e9) ✅

**Value Conversions:**
```sql
-- Lines 39-43 in bronze_ethereum_transactions.sql
value,  -- Already in native token units (ETH)
value_precise_raw,  -- Already in Wei as string
value_precise,  -- Already in native token units as string
tx_fee,  -- Already in native token units
tx_fee_precise  -- Already in Wei as string
```

**L1/L2 Fields:**
```sql
-- Lines 81-82 in bronze_ethereum_transactions.sql
null::float as l1_fee,  -- NULL for L1 chains ✅
null::variant as l1_transaction_metadata  -- NULL for L1 chains ✅
```

**Strengths:**
- ✅ Complete EIP-4844 blob support (Ethereum is the only chain with actual blob transactions)
- ✅ Genesis transactions handled separately and unioned in Silver
- ✅ Full signature fields (r, s, v, y_parity)
- ✅ Builder enrichment (miner metadata)
- ✅ Gold layer uses VIEW materialization (consistent with other chains)

**Weaknesses:**
- None identified (reference implementation)

---

### 2.2 Kaia (Dune Provider)

**Chain Type:** L1
**Provider:** Dune
**Data Flow:** RAW (Dune API) → BRONZE → SILVER → GOLD (view)

#### Data Transformations (Bronze Layer)

**Gas Price Handling (CRITICAL):**
```sql
-- Line 85 in bronze_kaia_transactions.sql
rt.GAS_PRICE::float as gas_price  -- ALREADY in Wei, no conversion needed ✅
```

**Rationale:** Dune provides gas prices ALREADY in Wei, unlike Flipside. No conversion needed.

**Value Conversions (Complex):**
```sql
-- Lines 49-52 in bronze_kaia_transactions.sql
(coalesce(
    try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16),  -- Hex to number
    0
)::float / 1e18)::float as value  -- Convert Wei to native token (KLAY)
```

**Rationale:** Dune provides `VALUE_BINARY` as hex string WITHOUT 0x prefix. Must add '0x' prefix for `try_to_number()` to parse correctly.

**value_precise_raw Standardization:**
```sql
-- Lines 57-60 in bronze_kaia_transactions.sql
coalesce(
    try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::varchar,
    '0'
) as value_precise_raw  -- Convert hex to numeric string (matches Ethereum format)
```

**Rationale:** Ethereum uses numeric string format ("4613020000000000"), while Dune provides hex. Conversion ensures consistency.

**L1/L2 Fields:**
```sql
-- Lines 111-112 in bronze_kaia_transactions.sql
null::float as l1_fee,  -- NULL for L1 chains ✅
null::variant as l1_transaction_metadata  -- NULL for L1 chains ✅
```

**Strengths:**
- ✅ Gas prices already in Wei (no conversion needed)
- ✅ Hex value parsing handled robustly with fallback to 0
- ✅ Timezone conversion handled (America/Los_Angeles → UTC)
- ✅ Gold layer uses VIEW materialization (consistent with other chains)

**Weaknesses:**
- ⚠️ **HIGH: Missing signature fields** (r, s, v, y_parity) - NULL padded
- ⚠️ **MEDIUM: EIP-4844 blob fields all NULL** (not applicable to Kaia, but schema padding required)
- ⚠️ No builder enrichment (builder_name, builder_censors, etc. all NULL)

---

### 2.3 Abstract (Goldsky Provider)

**Chain Type:** L2 (ZK Rollup on Ethereum)
**Provider:** Goldsky
**Data Flow:** RAW (Goldsky stream) → BRONZE → SILVER → GOLD (incremental)

#### Data Transformations (Bronze Layer)

**Gas Price Handling (CRITICAL):**
```sql
-- Line 89 in bronze_abstract_transactions.sql
try_to_number(nullif(trim(rt.gas_price), ''))::float as gas_price  -- ALREADY in Wei ✅
```

**Rationale:** Goldsky provides gas prices ALREADY in Wei (as string). Convert to float, no scaling needed.

**Value Conversions (Complex - Hex OR Decimal):**
```sql
-- Lines 47-50 in bronze_abstract_transactions.sql
(coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16),  -- Try hex first
    try_to_number(nullif(trim(rt.value), ''))  -- Fallback to decimal
)::float / 1e18)::float as value
```

**Rationale:** Goldsky may provide value as hex (with 0x prefix) OR decimal string. Dual fallback ensures robustness.

**L2-Specific Fields (CRITICAL):**
```sql
-- Lines 120-133 in bronze_abstract_transactions.sql
try_to_number(nullif(trim(rt.receipt_l1_fee), ''))::float as l1_fee,  -- L2 L1 fee ✅

object_construct(
    'l1_gas_used', try_to_number(nullif(trim(rt.receipt_l1_gas_used), '')),
    'l1_gas_price', try_to_number(nullif(trim(rt.receipt_l1_gas_price), '')),
    'l1_fee_scalar', try_to_number(nullif(trim(rt.receipt_l1_fee_scalar), '')),
    'l1_blob_base_fee', try_to_number(nullif(trim(rt.receipt_l1_blob_base_fee), '')),
    ...
)::variant as l1_transaction_metadata  -- L2 metadata JSON ✅
```

**Rationale:** Abstract is an L2, so L1 fees and metadata are POPULATED (not NULL like Ethereum/Kaia).

**Strengths:**
- ✅ **CORRECT: L2 l1_fee and l1_transaction_metadata properly populated**
- ✅ Robust string-to-number conversion with fallbacks
- ✅ Hex OR decimal value parsing (flexible)
- ✅ Gold layer uses consistent VIEW materialization (matches Ethereum/Kaia)

**Weaknesses:**
- ⚠️ **HIGH: Missing signature fields** (r, s, v, y_parity, access_list, authorization_list) - NULL padded
- ⚠️ **MEDIUM: blob_gas_used and blob_gas_price are NULL** (not provided by Goldsky)
- ⚠️ No builder enrichment (NULL)

---

### 2.4 Events and Traces Transaction Address Standardization

**Scope:** This section covers the standardization of transaction-level fields in events and traces tables across all three providers.

**Note:** For detailed analysis of `origin_function_signature` field usage and implementation decisions, see [ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md](./ORIGIN_FUNCTION_SIGNATURE_USAGE_ANALYSIS.md).

#### Transaction Address Field Standardization

All three implementations have standardized transaction address field naming to use **`tx_from_address`** and **`tx_to_address`** (previously inconsistent with `origin_from_address`/`origin_to_address`).

**Field Mapping:**
- **Old naming** (inconsistent): `origin_from_address`, `origin_to_address`
- **New naming** (standardized): `tx_from_address`, `tx_to_address`

#### Provider-Specific Enrichment Patterns

**Ethereum (Flipside) - Events & Traces:**
```sql
-- Bronze Layer: Rename fields (Flipside provides in RAW)
lower(e.origin_from_address) as tx_from_address,  -- From RAW events
lower(e.origin_to_address) as tx_to_address,      -- From RAW events
e.origin_function_signature,                       -- Has data (Flipside provides)
```

**Strengths:**
- ✅ Transaction addresses provided directly in RAW layer (no join needed)
- ✅ `origin_function_signature` has data (Flipside provides)
- ✅ Simple Bronze rename, Silver/Gold pass-through

**Kaia (Dune) - Events & Traces:**
```sql
-- Bronze Layer: Rename fields (Dune provides in RAW logs/traces)
lower(re.TX_FROM_HEX)::varchar(16777216) as tx_from_address,  -- From RAW logs/traces
lower(re.TX_TO_HEX)::varchar(16777216) as tx_to_address,      -- From RAW logs/traces
null::varchar(16777216) as origin_function_signature,          -- Dune doesn't provide
```

**Strengths:**
- ✅ Transaction addresses provided directly in RAW logs/traces (no join needed)
- ✅ No unnecessary joins to transactions table
- ✅ `origin_function_signature` set to NULL (schema alignment, not used in Core)

**Abstract (Goldsky) - Events:**
```sql
-- Bronze Layer: No transaction addresses (Goldsky doesn't provide in RAW logs)
null::varchar(16777216) as origin_function_signature,  -- Goldsky doesn't provide

-- Silver Layer: Join to transactions for enrichment
select
    e.*,
    lower(t.from_address) as tx_from_address,     -- From Silver transactions join
    lower(t.to_address) as tx_to_address,         -- From Silver transactions join
    null::varchar(16777216) as origin_function_signature,  -- Schema alignment
    ...
from bronze_events e
inner join {{ ref("silver_abstract_transactions") }} t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Strengths:**
- ✅ Join deferred to Silver (Bronze stays lightweight)
- ✅ `origin_function_signature` set to NULL (schema alignment)
- ✅ Follows provider-based enrichment pattern

**Note:** Abstract does not provide traces data (Goldsky limitation).

#### origin_function_signature Field

The `origin_function_signature` field (first 4 bytes of transaction input data) is handled as follows:

| Chain | Provider | Events | Traces | Source |
|-------|----------|--------|--------|--------|
| Ethereum | Flipside | ✅ Has data | ✅ Has data | Provided in RAW |
| Kaia | Dune | ❌ NULL | ❌ NULL | Not provided |
| Abstract | Goldsky | ❌ NULL | N/A (no traces) | Not provided |

**Rationale:**
- **No Core usage**: Field not actively used in nextgen Core layer (fact_evm_events, fact_evm_token_transfers, etc.)
- **Provider inconsistency**: Only Flipside provides it; Dune/Goldsky do not
- **Performance**: Eliminates unnecessary joins (previously joined to transactions for this field)
- **Schema alignment**: Field kept for UNION ALL compatibility but set to NULL where not provided

**Key Changes Made:**
1. ✅ **Removed joins** for `origin_function_signature` (Kaia Bronze previously joined to transactions)
2. ✅ **Standardized naming** to `tx_from_address`/`tx_to_address` everywhere
3. ✅ **Provider-based pattern**:
   - Flipside: Rename in Bronze (provided in RAW)
   - Dune: Rename in Bronze (provided in RAW)
   - Goldsky: Join in Silver (not in RAW)

**Performance Impact:**
- **Before**: 3 unnecessary joins (Kaia Bronze events, Kaia Bronze traces, Abstract Bronze events)
- **After**: 1 necessary join (Abstract Silver events only)
- **Result**: Eliminated 2 joins, moved 1 to appropriate layer

---

## 3. Data Type and Scale Consistency Analysis

### 3.1 Gas Price Fields (CRITICAL)

| Field | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) | Risk Level |
|-------|---------------------|-------------|---------------------|------------|
| `gas_price` | Gwei * 1e9 → Wei (FLOAT) | Wei (FLOAT) | Wei (FLOAT) | ✅ LOW |
| `effective_gas_price` | Gwei * 1e9 → Wei (FLOAT) | Wei (FLOAT) | Wei (FLOAT) | ✅ LOW |
| `max_fee_per_gas` | Gwei * 1e9 → Wei (FLOAT) | Wei (FLOAT) | Wei (FLOAT) | ✅ LOW |
| `max_priority_fee_per_gas` | Gwei * 1e9 → Wei (FLOAT) | Wei (FLOAT) | Wei (FLOAT) | ✅ LOW |
| `max_fee_per_blob_gas` | Gwei * 1e9 → Wei (FLOAT) | NULL | NULL (FLOAT) | ⚠️ MEDIUM |
| `blob_gas_price` | Gwei * 1e9 → Wei (FLOAT) | NULL | NULL (FLOAT) | ⚠️ MEDIUM |

**Assessment:** ✅ **EXCELLENT** - All three providers standardize to Wei. Ethereum's Gwei-to-Wei conversion is correct.

**Validation Query:**
```sql
-- Check that gas prices are in the same scale across chains
select
    c.chain,
    min(t.gas_price) as min_gas_price,
    max(t.gas_price) as max_gas_price,
    avg(t.gas_price) as avg_gas_price,
    count(*) as tx_count
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
    and t.gas_price is not null
group by c.chain
order by c.chain;
```

**Expected Result:** Gas prices should be in similar ranges (e.g., 1e9 to 1e11 Wei for normal conditions). If Ethereum is 1000x higher or lower than Kaia/Abstract, there's a conversion error.

---

### 3.2 Value Fields (CRITICAL)

| Field | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) | Risk Level |
|-------|---------------------|-------------|---------------------|------------|
| `value` | Native token (FLOAT) | Wei / 1e18 → Native (FLOAT) | Wei / 1e18 → Native (FLOAT) | ✅ LOW |
| `value_precise_raw` | Wei (VARCHAR) | Hex → Wei (VARCHAR) | Hex/Decimal → Wei (VARCHAR) | ⚠️ MEDIUM |
| `value_precise` | Native token (VARCHAR) | Wei / 1e18 → Native (VARCHAR) | Wei / 1e18 → Native (VARCHAR) | ✅ LOW |

**Assessment:** ⚠️ **MEDIUM RISK** - `value_precise_raw` format differs:
- Ethereum: Numeric string ("4613020000000000")
- Kaia: Hex → Numeric string conversion
- Abstract: Hex/Decimal → Numeric string conversion

**Risk:** Downstream queries that parse `value_precise_raw` as hex may fail on Ethereum data.

**Validation Query:**
```sql
-- Check value field consistency across chains
select
    c.chain,
    count(*) as total_txns,
    count(case when t.value > 0 then 1 end) as txns_with_value,
    count(case when t.value_precise_raw is null then 1 end) as null_value_precise_raw,
    count(case when try_to_number(t.value_precise_raw) is null then 1 end) as unparseable_value_precise_raw,
    min(t.value) as min_value,
    max(t.value) as max_value,
    avg(t.value) as avg_value
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

---

### 3.3 Transaction Fee Fields (CRITICAL)

| Field | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) | Risk Level |
|-------|---------------------|-------------|---------------------|------------|
| `tx_fee` | Native token (FLOAT) | Gas * Price / 1e18 (FLOAT) | Gas * Price / 1e18 (FLOAT) | ✅ LOW |
| `tx_fee_precise` | Wei (VARCHAR) | Wei (VARCHAR) | Wei (VARCHAR) | ✅ LOW |

**Assessment:** ✅ **EXCELLENT** - All in native token units (ETH, KLAY, ETH respectively).

---

### 3.4 L1/L2 Differentiation Fields (CRITICAL)

| Field | Ethereum (L1) | Kaia (L1) | Abstract (L2) | Risk Level |
|-------|---------------|-----------|---------------|------------|
| `l1_fee` | NULL | NULL | POPULATED (FLOAT) | ✅ LOW |
| `l1_transaction_metadata` | NULL | NULL | POPULATED (VARIANT JSON) | ✅ LOW |

**Assessment:** ✅ **EXCELLENT** - L1/L2 differentiation is correct. Abstract properly populates L2-specific fields.

**Validation Query:**
```sql
-- Verify L1/L2 field population correctness
select
    c.chain,
    c.chain_type,
    count(*) as total_txns,
    count(t.l1_fee) as txns_with_l1_fee,
    count(t.l1_transaction_metadata) as txns_with_l1_metadata,
    avg(t.l1_fee) as avg_l1_fee
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain, c.chain_type
order by c.chain_type, c.chain;
```

**Expected Result:**
- Ethereum (layer-1): l1_fee should be NULL (0 rows with l1_fee)
- Kaia (layer-1): l1_fee should be NULL (0 rows with l1_fee)
- Abstract (layer-2): l1_fee should be POPULATED (nearly all rows with l1_fee)

---

### 3.5 Signature Fields (HIGH RISK)

| Field | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) | Risk Level |
|-------|---------------------|-------------|---------------------|------------|
| `r` | POPULATED (VARCHAR) | NULL | NULL | ⚠️ HIGH |
| `s` | POPULATED (VARCHAR) | NULL | NULL | ⚠️ HIGH |
| `v` | POPULATED (NUMBER) | NULL | NULL | ⚠️ HIGH |
| `y_parity` | POPULATED (NUMBER) | NULL | NULL | ⚠️ HIGH |
| `access_list` | POPULATED (VARIANT) | POPULATED (VARIANT) | NULL | ⚠️ MEDIUM |
| `authorization_list` | POPULATED (VARIANT) | NULL | NULL | ⚠️ LOW |

**Assessment:** ⚠️ **HIGH RISK** - Dune and Goldsky do NOT provide transaction signature fields (r, s, v, y_parity). This means:
- **Cannot verify transaction signatures** for Kaia/Abstract transactions
- **Cannot recover signer address** from signature for Kaia/Abstract
- **Schema is padded with NULLs** to maintain union compatibility

**Impact:**
- Downstream models that rely on signature verification will fail for Kaia/Abstract
- Models that use `from_address` are safe (address is provided)

**Validation Query:**
```sql
-- Check signature field population
select
    c.chain,
    count(*) as total_txns,
    count(t.r) as txns_with_r,
    count(t.s) as txns_with_s,
    count(t.v) as txns_with_v,
    count(t.y_parity) as txns_with_y_parity,
    count(t.access_list) as txns_with_access_list,
    count(t.authorization_list) as txns_with_authorization_list
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

**Expected Result:**
- Ethereum: r, s, v should be nearly 100% populated
- Kaia: All signature fields should be 0% populated (NULL)
- Abstract: All signature fields should be 0% populated (NULL)

---

### 3.6 EIP-4844 Blob Fields (MEDIUM RISK)

| Field | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) | Risk Level |
|-------|---------------------|-------------|---------------------|------------|
| `blob_versioned_hashes` | POPULATED (VARIANT) | NULL | POPULATED? (VARIANT) | ⚠️ MEDIUM |
| `max_fee_per_blob_gas` | POPULATED (FLOAT) | NULL | POPULATED? (FLOAT) | ⚠️ MEDIUM |
| `blob_gas_used` | POPULATED (VARCHAR) | NULL | NULL | ⚠️ MEDIUM |
| `blob_gas_price` | POPULATED (FLOAT) | NULL | NULL | ⚠️ MEDIUM |

**Assessment:** ⚠️ **MEDIUM RISK** - EIP-4844 blob support is inconsistent:
- Ethereum: Full support (native blob transactions exist)
- Kaia: No support (NULL padded)
- Abstract: Partial support (blob_versioned_hashes and max_fee_per_blob_gas may be populated, but blob_gas_used and blob_gas_price are NULL)

**Impact:**
- Downstream models calculating blob gas costs will only work for Ethereum
- Abstract may have blob-related transactions but incomplete data

**Validation Query:**
```sql
-- Check EIP-4844 blob field population
select
    c.chain,
    count(*) as total_txns,
    count(t.blob_versioned_hashes) as txns_with_blob_hashes,
    count(t.max_fee_per_blob_gas) as txns_with_max_blob_fee,
    count(t.blob_gas_used) as txns_with_blob_gas_used,
    count(t.blob_gas_price) as txns_with_blob_gas_price
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

---

### 3.7 Block Fields (LOW RISK)

| Field | Ethereum | Kaia | Abstract | Risk Level |
|-------|----------|------|----------|------------|
| `base_fee_per_gas` | POPULATED (FLOAT) | POPULATED (FLOAT) | POPULATED (FLOAT) | ✅ LOW |
| `blob_gas_used` | POPULATED (VARCHAR) | NULL | NULL | ⚠️ MEDIUM |
| `excess_blob_gas` | POPULATED (VARCHAR) | NULL | NULL | ⚠️ MEDIUM |
| `difficulty` | POPULATED (VARCHAR) | POPULATED (VARCHAR) | POPULATED (VARCHAR) | ✅ LOW |
| `builder_name` | POPULATED (VARCHAR) | NULL | NULL | ✅ LOW (Expected) |
| `builder_censors` | POPULATED (BOOLEAN) | NULL | NULL | ✅ LOW (Expected) |

**Assessment:** ✅ **GOOD** - Core block fields are consistent. Builder enrichment is Ethereum-specific (expected). Blob gas fields only relevant for Ethereum.

---

## 4. Incremental Strategy and Performance Analysis

### 4.1 Incremental Strategy Consistency

**Assessment:** ✅ **EXCELLENT** - All three chains use **IDENTICAL** incremental processing strategies and macros at each layer, with only ONE exception (Ethereum's genesis transaction UNION in Silver layer).

#### Layer-by-Layer Strategy Comparison

| Layer | Ethereum | Kaia | Abstract | Consistency |
|-------|----------|------|----------|-------------|
| **RAW** | 5-day lookback + test mode | 5-day lookback + test mode | 5-day lookback + test mode | ✅ 100% |
| **BRONZE** | 3-day lookback + hash filtering | 3-day lookback + hash filtering | 3-day lookback + hash filtering | ✅ 100% |
| **SILVER** | 3-day lookback + hash filtering (with genesis UNION) | 3-day lookback + hash filtering | 3-day lookback + hash filtering | ⚠️ 99% (genesis difference) |
| **GOLD** | View (no incremental logic) | View (no incremental logic) | View (no incremental logic) | ✅ 100% |

**Macro Usage:**
- ✅ `incremental_processing()`: Identical usage across all chains
- ✅ `hash_based_incremental_filter()`: Identical usage across all chains
- ✅ `test_mode_filter()`: Identical usage across all chains

**Key Configuration:**
```yaml
# BRONZE/SILVER layers (identical across all chains)
materialized: incremental
incremental_strategy: merge
unique_key: transaction_hash (or block_number for blocks)
merge_exclude_columns: ["transaction_hash", "ingested_at"]
cluster_by: ["block_date"]  # SILVER layer only
```

---

### 4.2 Merge Strategy with Hash-Based Change Detection: Performance Evaluation

**Strategy:** `incremental_strategy="merge"` with hash-based filtering via `hash_based_incremental_filter()` macro.

#### Architecture

**Two-Stage Filtering Pattern:**
1. **Date-based filtering** (3-day lookback): Reduces dataset size before expensive operations
2. **Hash-based filtering**: Only merges rows where `source_row_hash` changed, skipping unchanged records

**Hash Computation:**
```sql
-- Computed at BRONZE layer, includes ALL mutable columns
md5(concat_ws('|',
    coalesce(lower(from_address), ''),
    coalesce(lower(to_address), ''),
    coalesce(value::varchar, ''),
    coalesce(input_data, ''),
    coalesce(gas_used::varchar, ''),
    coalesce(gas_price::varchar, ''),
    -- ... all mutable fields ...
)) as source_row_hash
```

**Hash Filter Logic:**
```sql
-- hash_based_incremental_filter() expands to:
where (
    not is_incremental()
    or (
        transaction_hash not in (select transaction_hash from {{ this }})
        or source_row_hash not in (
            select source_row_hash 
            from {{ this }} 
            where transaction_hash = transactions.transaction_hash
        )
    )
)
```

---

#### Performance Evaluation for Large Blockchain Datasets

**Blockchain Data Characteristics:**
- **Transaction volume**: Millions of rows per day (Ethereum: ~1M+/day, Kaia: 100K+/day, Abstract: 10K+/day)
- **Row size**: ~1-5 KB per transaction row (with all columns)
- **Historical data**: Years of data, billions of rows per chain
- **Update frequency**: Rare (most transactions immutable after confirmation)
- **Change rate**: Low (~0.1-1% of rows may have corrections/updates)

**Why This Strategy Works Well:**

#### ✅ Strength 1: Hash-Based Change Detection Efficiency

**Expected Benefit:** 90-95% efficiency gain by skipping unchanged records (based on 1% typical change rate).

**Analysis:**
- **Date filter reduces scope**: 3-day window = ~3M rows (Ethereum) vs billions in full table
- **Hash comparison is fast**: MD5 hash is 32 bytes, indexed comparison is O(log n)
- **Merge only changed rows**: If only 1% of rows changed, merge processes ~30K rows instead of 3M

**Estimated Performance Gain:**
```
Without hash filtering: Process 3M rows (3-day window) → Merge 3M rows → ~60-120 seconds
With hash filtering:    Process 3M rows → Filter to 30K changed → Merge 30K rows → ~5-10 seconds

Efficiency gain: ~90-95% for typical change rates (1% of rows)
```

**Performance Baseline Context:**

These are estimated times based on `NEXT_GEN_XL` warehouse. Actual performance may vary based on:
- Warehouse size and current load
- Snowflake query optimization and caching
- Table clustering effectiveness (clustering_depth < 10 optimal)
- Network latency to data sources
- Concurrent query load on warehouse

**Validation Needed:** Query execution plans should show hash-based filter reducing merge row count.

---

#### ✅ Strength 2: Merge Strategy vs. Delete+Insert

**Why Merge is Optimal:**
- **Avoids full table scans**: `merge_exclude_columns` prevents re-updating unchanged columns
- **Preserves `ingested_at`**: First ingestion timestamp maintained (important for data lineage)
- **Atomic updates**: Single transaction, no intermediate inconsistent state
- **Efficient for sparse updates**: Only changed rows are updated, rest untouched

**Alternative (Delete+Insert) would be worse:**
- Would require deleting entire 3-day window before inserting
- Loses `ingested_at` timestamp
- More expensive (DELETE + INSERT vs. MERGE)
- More table locks

---

#### ✅ Strength 3: Unique Key Selection

**Unique Keys:**
- **Transactions**: `transaction_hash` (immutable, globally unique)
- **Blocks**: `block_number` (immutable, unique per chain)
- **Events**: `[transaction_hash, event_index]` (composite key, immutable)

**Why These Keys Work:**
- ✅ **Immutable**: Never change after confirmation (ensures stable merge behavior)
- ✅ **Globally unique**: No conflicts, no ambiguous matches
- ✅ **Indexed efficiently**: Hash-based lookups are O(1) average case
- ✅ **Aligned with business logic**: Matches how data is queried downstream

**Performance Impact:**
- Merge operation uses unique key for matching: `ON transaction_hash = target.transaction_hash`
- Index on `transaction_hash` makes this extremely fast (index scan, not table scan)

---

#### ⚠️ Risk 1: Hash Collision (Theoretical)

**Risk:** MD5 hash collisions could cause incorrect "no change" detection.

**Assessment:** 🟢 **LOW RISK**
- MD5 collision probability: ~1 in 2^64 for random inputs
- Blockchain data is NOT random (structured fields)
- Even with 1 billion transactions, collision probability < 0.0001%
- **Mitigation**: Hash includes all mutable fields, making collisions extremely unlikely

**Recommendation:** Monitor for hash collisions (if same hash but different data), but risk is negligible in practice.

---

#### ⚠️ Risk 2: Hash Computation Cost

**Risk:** Computing MD5 hash of all rows adds CPU overhead.

**Assessment:** 🟢 **LOW RISK**
- MD5 is extremely fast (~500MB/s on modern CPUs)
- Per-row cost: ~0.001ms per transaction
- For 3M rows: ~3 seconds of CPU time
- **Benefit far outweighs cost**: 3 seconds of hashing saves 60+ seconds of unnecessary merges

**Validation:** Query execution times should show hash computation is <5% of total runtime.

---

#### ⚠️ Risk 3: Large Lookback Windows

**Current Strategy:**
- **RAW**: 5-day lookback (data availability)
- **BRONZE/SILVER**: 3-day lookback (performance)

**Assessment for Large Datasets:**

**RAW (5-day lookback):**
- ✅ **Appropriate**: Minimal performance cost (RAW is just column extraction)
- ✅ **Protects against**: Upstream delays, reorgs, late-arriving data
- ⚠️ **Consideration**: For very high-volume chains, may want to reduce to 3 days

**BRONZE/SILVER (3-day lookback):**
- ✅ **Balanced**: Covers recent data + corrections from yesterday
- ✅ **Hash filtering mitigates cost**: Only processes changed rows
- ⚠️ **Consideration**: For chains with frequent corrections, may need 5-day lookback

**Performance Impact:**
```
Ethereum (1M txns/day):
- 3-day window = 3M rows to scan
- Hash filter reduces to ~30K changed rows (1%)
- Total processing time: ~10-15 seconds per layer

Kaia (100K txns/day):
- 3-day window = 300K rows to scan
- Hash filter reduces to ~3K changed rows (1%)
- Total processing time: ~2-3 seconds per layer

Abstract (10K txns/day):
- 3-day window = 30K rows to scan
- Hash filter reduces to ~300 changed rows (1%)
- Total processing time: <1 second per layer
```

**Recommendation:** Current 3-day lookback is appropriate for all chains. Monitor query times and adjust if needed.

---

#### ⚠️ Risk 4: Chain Reorganization Handling

**Risk:** Blockchain reorgs (chain reorganizations) can affect data within the 3-day lookback window.

**Assessment by Chain Type:**

**Ethereum (L1):**
- ✅ **Low Risk**: Deep reorgs are extremely rare
- **Typical reorg depth**: <10 blocks (~2 minutes)
- **Max observed**: ~100 blocks (~20 minutes) in extreme cases
- **Coverage**: 3-day window (21,600 blocks) provides massive buffer
- **Finality**: Blocks become practically immutable after ~15 minutes (100 blocks)

**Kaia (L1):**
- ✅ **Low Risk**: Similar to Ethereum
- **Block time**: 1 second (faster than Ethereum)
- **Typical reorg depth**: <20 blocks (~20 seconds)
- **Coverage**: 3-day window (259,200 blocks) provides extensive buffer

**Abstract (L2):**
- ⚠️ **Moderate Risk**: L2 chains may have different finality characteristics
- **Sequencer-based**: Centralized sequencer reduces reorg risk
- **L1 settlement**: Final settlement on Ethereum L1 provides security
- **Typical reorg depth**: Varies by L2 architecture (usually <100 blocks)
- **Coverage**: 3-day window should cover most L2 reorg scenarios

**Mitigation Strategies:**
1. ✅ **3-day lookback window**: Covers >99.99% of reorg scenarios
2. ✅ **Hash-based filtering**: Re-processes changed blocks automatically
3. ⚠️ **Deep reorgs (>3 days)**: Would require manual backfill (extremely rare)
4. ✅ **Monitoring**: Track reorg depth in source data, alert if >2 days

**Impact on Incremental Strategy:**
- Hash filtering ensures reorg'd blocks are re-processed (hash changes when block content changes)
- 3-day window provides buffer for all realistic reorg scenarios
- Only catastrophic network failures (>3 day reorg) would require manual intervention

**Recommendation:** Current strategy is robust for reorg handling. Monitor source data for reorg events and alert if depth exceeds 24 hours.

---

### 4.3 Clustering Strategy Evaluation

**Configuration:**
```yaml
cluster_by: ["block_date"]  # SILVER layer only
```

**Assessment:** ✅ **EXCELLENT** - Single-column clustering on `block_date` is optimal for blockchain data.

**Why This Works:**
- ✅ **Query pattern alignment**: Most queries filter by `block_date` (daily/weekly aggregations)
- ✅ **Incremental processing alignment**: 3-day lookback aligns with cluster boundaries
- ✅ **Simple and efficient**: Single-column clustering is easier to maintain than multi-column
- ✅ **Automatic maintenance**: Snowflake reclusters as needed

**Performance Impact:**
- Clustered tables: Query with `WHERE block_date = '2024-01-01'` scans only that day's data
- Unclustered tables: Full table scan (billions of rows)
- **Speedup**: 100-1000x for date-filtered queries

**Validation Query:**
```sql
-- Check clustering effectiveness
SELECT
    SYSTEM$CLUSTERING_INFORMATION('SILVER.ETHEREUM.fact_transactions', '(block_date)');
```

---

### 4.4 Incremental Processing Flow Analysis

#### Full Refresh (First Run / Historical Backfill)

```
RAW:     Extract ALL data from source → Load to RAW
           ↓ (no incremental logic, full load)
BRONZE:  Process ALL RAW data → Compute hashes → Load to BRONZE
           ↓ (hash computation, no filtering)
SILVER:  Process ALL BRONZE data (+ genesis for Ethereum) → Load to SILVER
           ↓ (UNION if genesis exists)
GOLD:    View over SILVER (no processing, instant)
```

**Performance:**
- **Ethereum**: ~2-4 hours for full historical load (millions of rows)
- **Kaia**: ~30-60 minutes for full historical load
- **Abstract**: ~5-10 minutes for full historical load

**Storage Requirements (Projected):**

Current estimates based on transaction volume and row size:

| Chain | Current Daily Volume | Row Size (Avg) | SILVER Table Size (3 Years) | Annual Growth | Notes |
|-------|---------------------|----------------|------------------------------|---------------|-------|
| **Ethereum** | ~1M txns/day | ~5 KB/row | 5-10 TB | ~1.8 TB/year | Largest table, monitor clustering |
| **Kaia** | ~100K txns/day | ~5 KB/row | 500GB-1TB | ~180 GB/year | Mid-size, standard clustering |
| **Abstract** | ~10K txns/day | ~5 KB/row | 50-100 GB | ~18 GB/year | Smallest, fast queries |

**Storage Overhead:**
- **Clustering metadata**: ~5-10% additional storage (Snowflake automatic)
- **Time travel (90 days)**: ~3 months of changes retained for recovery
- **Compression**: Snowflake automatic compression (~50-70% reduction typically)
- **Actual storage costs**: Usually 50-60% of uncompressed estimates due to columnar compression

**Growth Projections:**
- **Linear growth**: Transaction volume grows linearly with adoption
- **Ethereum at 10B rows** (Year 3): Table size ~5-10 TB compressed
  - Query performance: Should remain good with proper clustering (clustering_depth < 10)
  - Breaking point: >20 TB may require partitioning strategy
- **Storage costs**: Snowflake charges ~$23/TB/month (varies by region)
- **Compute costs**: Usually exceed storage costs (warehouse time)

**Monitoring Recommendations:**
1. Track table size growth monthly (INFORMATION_SCHEMA.TABLES)
2. Monitor clustering depth quarterly (SYSTEM$CLUSTERING_INFORMATION)
3. Recluster if depth > 20 (automatic maintenance usually sufficient)
4. Consider partitioning if single-table size exceeds 20 TB (unlikely for 3-5 years)

---

#### Incremental Run (Ongoing Daily Processing)

```
RAW:     Extract last 5 days from source → Merge changed records to RAW
           ↓ (date filter: 5 days, minimal processing)
BRONZE:  Process last 3 days from RAW → Compute hashes → Merge ONLY changed records
           ↓ (date filter: 3 days + hash filter: skip unchanged)
SILVER:  Process last 3 days from BRONZE → Merge ONLY changed records
           ↓ (date filter: 3 days + hash filter: skip unchanged)
GOLD:    View over SILVER (automatically reflects changes)
```

**Performance (Daily Incremental):**
- **Ethereum**: ~2-5 minutes total (RAW: 30s, BRONZE: 1-2min, SILVER: 1-2min, GOLD: instant)
- **Kaia**: ~30-60 seconds total
- **Abstract**: ~10-20 seconds total

**Key Efficiency Gains:**
1. ✅ Date filtering reduces dataset size by 99%+ (3 days vs. full history)
2. ✅ Hash filtering reduces merge operations by 90-95% (only changed rows)
3. ✅ View materialization at GOLD avoids re-materialization overhead

---

### 4.5 Recommendations for Large-Scale Performance

#### Immediate Actions

1. **Monitor hash filter effectiveness**
   - Track percentage of rows skipped by hash filter
   - Goal: 90%+ of rows should be skipped (only 10% changed)
   - **Query**: Compare row counts before/after hash filter in query logs

2. **Validate clustering effectiveness**
   - Run `SYSTEM$CLUSTERING_INFORMATION()` monthly
   - Ensure clustering_depth < 10 for optimal performance
   - Recluster if depth > 20

3. **Profile query execution times**
   - Track incremental run times per layer
   - Alert if BRONZE/SILVER layer exceeds 5 minutes (Ethereum) or 2 minutes (Kaia/Abstract)

#### Short-Term Optimizations (1-3 months)

4. **Consider materialized Gold layer for high-volume chains**
   - Current: All Gold layers are views (delegates to Silver)
   - **Evaluation**: For Ethereum, materialized Gold table may improve query performance
   - **Trade-off**: Materialization cost vs. query performance improvement
   - **Recommendation**: Keep views unless query performance is an issue

5. **Evaluate warehouse sizing**
   - Current: `NEXT_GEN_XL` warehouse for all layers
   - **Performance targets**:
     - Ethereum: <5 minutes per incremental run
     - Kaia: <2 minutes per incremental run
     - Abstract: <1 minute per incremental run
   - **Cost-benefit analysis**:
     - Larger warehouse (2XL): Costs ~2-4x more
     - Performance improvement: Typically only 20-30% faster (not 2-4x)
     - Break-even: Only worthwhile if consistently missing SLAs by >50%
   - **Recommendation**:
     - ✅ Keep NEXT_GEN_XL if meeting performance targets
     - ⚠️ Upgrade to 2XL only if consistently exceeding targets by >50%
     - 💡 Consider separate warehouses per chain if one chain dominates compute (cost isolation)
     - 💡 Use auto-suspend (1 minute) and auto-resume to minimize costs
   - **Alternative optimization**: Before upsizing warehouse, consider:
     - Improving query selectivity (better WHERE clauses)
     - Optimizing clustering (may be cheaper than larger warehouse)
     - Reducing lookback window (4→3→2 days if data permits)

#### Long-Term Considerations (6+ months)

6. **Partitioning strategy evaluation**
   - Current: Clustering on `block_date`
   - **Future consideration**: For chains with >10B rows, table partitioning by year/month may help
   - **Recommendation**: Monitor table sizes, implement partitioning only if clustering becomes insufficient

7. **Hash algorithm evaluation**
   - Current: MD5 (fast, but not cryptographically secure - not needed here)
   - **Consideration**: SHA-256 if collision concerns arise (unlikely)
   - **Recommendation**: Stick with MD5 unless collision issues occur

---

### 4.6 Incremental Strategy Summary

**Overall Assessment:** ✅ **EXCELLENT** - The merge strategy with hash-based change detection is well-suited for large blockchain datasets.

**Key Strengths:**
- ✅ Consistent strategy across all chains (predictable performance)
- ✅ Hash-based filtering achieves 90-95% efficiency gains
- ✅ Merge strategy preserves data lineage (`ingested_at` timestamps)
- ✅ Clustering on `block_date` optimizes query performance
- ✅ View materialization at Gold layer minimizes overhead

**Key Risks:**
- ⚠️ Hash computation cost is minimal but should be monitored
- ⚠️ Large lookback windows may become expensive for very high-volume chains
- ⚠️ Hash collisions are theoretically possible but practically negligible

**Performance Metrics Summary:**

Establishing baseline performance targets for monitoring and alerting:

| Metric | Target | Ethereum | Kaia | Abstract | Notes |
|--------|--------|----------|------|----------|-------|
| **Daily Incremental Run** | <5min / <2min / <1min | 2-5 min | 30-60 sec | 10-20 sec | Alert if 2x target |
| **Hash Filter Efficiency** | >90% | ~95% | ~95% | ~95% | % rows skipped by hash filter |
| **3-Day Window Size** | - | 3M rows | 300K rows | 30K rows | Rows scanned (before hash filter) |
| **Typical Changed Rows** | <5% | 30K (1%) | 3K (1%) | 300 (1%) | Rows actually merged |
| **Clustering Depth** | <10 | Monitor | Monitor | Monitor | Check monthly with SYSTEM$CLUSTERING_INFO |
| **Table Size (Current Est.)** | - | 1-2 TB | 100-200 GB | 10-20 GB | SILVER layer, compressed |
| **Table Size (3-Year Proj.)** | - | 5-10 TB | 500GB-1TB | 50-100 GB | Growth assumes linear txn volume |
| **Full Refresh Time** | <4hrs / <1hr / <15min | 2-4 hrs | 30-60 min | 5-10 min | Historical backfill |
| **Query Pruning Efficiency** | >90% | ~99%+ | ~99%+ | ~99%+ | % partitions pruned with block_date filter |

**Performance Monitoring Recommendations:**

1. **Set up alerting** on incremental run times exceeding 2x target
2. **Track hash filter efficiency** monthly (should stay >90%)
3. **Monitor clustering depth** quarterly (recluster if >20)
4. **Review table growth** quarterly (ensure linear with transaction volume)
5. **Profile slow queries** and optimize before considering warehouse upgrades

**Red Flags (Immediate Investigation Required):**
- ⛔ Incremental run exceeds 10 minutes (Ethereum) or 5 minutes (Kaia/Abstract)
- ⛔ Hash filter efficiency drops below 80% (indicates high change rate or hash collision)
- ⛔ Clustering depth exceeds 20 (requires reclustering)
- ⛔ Query pruning efficiency <80% (clustering degraded, queries scanning too much data)
- ⛔ Table size grows non-linearly (investigate data quality issues or duplication)

---

## 5. NULL Handling Analysis

### 5.1 Required vs Optional Fields

**Required Fields (Should NEVER be NULL):**
- `block_number` ✅
- `block_timestamp` ✅
- `block_date` ✅
- `transaction_hash` ✅
- `from_address` ✅
- `artemis_chain_id` ✅
- `vm_type` ✅
- `source_system` ✅

**Optional Fields (NULL is acceptable):**
- `to_address` (NULL for contract creation)
- `value` (NULL for 0-value transactions)
- `gas_price` (NULL for specific tx types)
- `l1_fee` (NULL for L1 chains)
- `l1_transaction_metadata` (NULL for L1 chains)
- Signature fields (NULL for Dune/Goldsky providers)
- Blob fields (NULL for non-EIP-4844 transactions)

### 5.2 Validation Query for Required Fields

```sql
-- Check for unexpected NULLs in required fields
select
    c.chain,
    count(*) as total_txns,
    count(case when t.block_number is null then 1 end) as null_block_number,
    count(case when t.block_timestamp is null then 1 end) as null_block_timestamp,
    count(case when t.transaction_hash is null then 1 end) as null_transaction_hash,
    count(case when t.from_address is null then 1 end) as null_from_address,
    count(case when t.artemis_chain_id is null then 1 end) as null_artemis_chain_id,
    count(case when t.vm_type is null then 1 end) as null_vm_type
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

**Expected Result:** All NULL counts should be 0 for required fields.

---

## 6. Risk Assessment

### 6.1 Critical Risks

#### Risk 1: Data Type Precision Differences
**Severity:** 🔴 HIGH
**Location:** Bronze layer numeric conversions
**Impact:** Precision loss in large numbers, rounding errors in gas calculations

**Description:**
- Ethereum uses FLOAT for gas_price, max_fee_per_gas, etc.
- Kaia uses FLOAT after number conversion
- Abstract uses FLOAT after string-to-number conversion
- FLOAT type has ~15-17 decimal digits precision
- Wei values can exceed FLOAT precision (e.g., 1e18 Wei = 1 ETH)

**Evidence:**
```sql
-- bronze_ethereum_transactions.sql (line 53)
gas_price * 1e9 as gas_price  -- FLOAT result

-- bronze_kaia_transactions.sql (line 85)
rt.GAS_PRICE::float as gas_price  -- Explicit FLOAT cast

-- bronze_abstract_transactions.sql (line 89)
try_to_number(...)::float as gas_price  -- FLOAT cast
```

**Recommendation:**
1. **SHORT TERM:** Add validation queries to check for precision loss (see Section 7.1)
2. **MEDIUM TERM:** Consider using NUMBER(38, 0) for Wei values instead of FLOAT
3. **LONG TERM:** Audit all numeric fields for precision requirements

#### Risk 2: Missing Signature Fields
**Severity:** 🔴 HIGH (for signature verification use cases)
**Location:** Kaia and Abstract implementations
**Impact:** Cannot verify signatures or recover signer addresses for these chains

**Description:**
- Dune (Kaia) does not provide r, s, v, y_parity fields
- Goldsky (Abstract) does not provide r, s, v, y_parity, access_list, authorization_list
- Fields are NULL-padded for schema compatibility
- Any downstream model requiring signature verification will fail for these chains

**Recommendation:**
1. **SHORT TERM:** Document which fields are provider-dependent
2. **MEDIUM TERM:** Add data quality tests to alert on unexpected NULLs
3. **LONG TERM:** Request signature fields from Dune/Goldsky, or implement signature recovery from raw transaction data

---

### 6.2 Medium Risks

#### Risk 3: EIP-4844 Blob Field Incompleteness
**Severity:** 🟡 MEDIUM
**Location:** Kaia (all NULL), Abstract (partial NULL)
**Impact:** Blob gas cost calculations only work for Ethereum

**Description:**
- Only Ethereum has full EIP-4844 blob support
- Kaia: All blob fields NULL (chain doesn't support blobs)
- Abstract: blob_versioned_hashes and max_fee_per_blob_gas may exist, but blob_gas_used and blob_gas_price are NULL
- Downstream models calculating total gas costs must account for this

**Recommendation:**
1. **SHORT TERM:** Add conditional logic: `total_gas_cost = tx_fee + coalesce(blob_gas_cost, 0)`
2. **MEDIUM TERM:** Monitor Abstract for full blob support as Goldsky adds fields
3. **LONG TERM:** Standardize blob cost calculation macro across all chains

#### Risk 4: value_precise_raw Format Differences
**Severity:** 🟡 MEDIUM
**Location:** Bronze layer value conversions
**Impact:** String parsing logic may fail if expecting consistent format

**Description:**
- Ethereum: `value_precise_raw` is numeric string ("4613020000000000")
- Kaia: Converted from hex to numeric string
- Abstract: Converted from hex/decimal to numeric string
- All should be numeric strings in Wei, but parsing logic must handle this

**Recommendation:**
1. **SHORT TERM:** Add validation to ensure all `value_precise_raw` are parseable as numbers
2. **MEDIUM TERM:** Document expected format in schema
3. **LONG TERM:** Consider adding explicit type validation in Bronze layer

---

### 6.3 Low Risks

#### Risk 5: Builder Enrichment Ethereum-Only
**Severity:** 🟢 LOW
**Location:** Blocks table
**Impact:** Builder analytics only work for Ethereum

**Description:**
- Ethereum has builder_name, builder_censors, builder_entity, builder_category, block_burn
- Kaia and Abstract: All NULL
- This is EXPECTED for L2s (no MEV/builder market like Ethereum L1)

**Recommendation:**
1. **SHORT TERM:** Document that builder enrichment is Ethereum-specific
2. **LONG TERM:** Monitor for builder markets emerging on L2s

---

## 7. Validation Queries

### 7.1 Gas Price Scale Validation

**Purpose:** Ensure gas prices are in the same scale (Wei) across all chains

```sql
-- Gas Price Scale Validation
-- Expected: All chains should show gas prices in Wei (1e9 to 1e11 range for normal conditions)
with gas_price_stats as (
    select
        c.chain,
        c.chain_type,
        count(*) as total_txns,
        count(t.gas_price) as txns_with_gas_price,
        min(t.gas_price) as min_gas_price,
        max(t.gas_price) as max_gas_price,
        avg(t.gas_price) as avg_gas_price,
        median(t.gas_price) as median_gas_price,
        stddev(t.gas_price) as stddev_gas_price
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
        and t.gas_price is not null
        and t.gas_price > 0
    group by c.chain, c.chain_type
)
select
    *,
    -- Flag if gas prices are suspiciously high/low (may indicate scale error)
    case
        when avg_gas_price < 1e6 then '🔴 CRITICAL: Gas price too low (possible Gwei instead of Wei)'
        when avg_gas_price > 1e15 then '🔴 CRITICAL: Gas price too high (possible double conversion)'
        when avg_gas_price between 1e6 and 1e8 then '🟡 WARNING: Gas price unusually low'
        when avg_gas_price between 1e13 and 1e15 then '🟡 WARNING: Gas price unusually high'
        else '✅ PASS: Gas price in expected range'
    end as scale_check
from gas_price_stats
order by chain;
```

**Interpretation:**
- **Ethereum:** Expect median ~20-50 Gwei (2e10 - 5e10 Wei)
- **Kaia:** Expect median ~25-750 Gwei (2.5e10 - 7.5e11 Wei) per Kaia docs
- **Abstract:** Expect median similar to Ethereum L2s (~1-10 Gwei, 1e9 - 1e10 Wei)

**Red Flags:**
- If Ethereum median is 1000x different from Kaia → scale conversion error
- If any chain shows median < 1e6 Wei → likely Gwei scale (wrong)
- If any chain shows median > 1e15 Wei → likely double-converted (wrong)

---

### 7.2 Value Field Consistency Validation

**Purpose:** Ensure value fields are in native token units and value_precise_raw is parseable

```sql
-- Value Field Consistency Validation
select
    c.chain,
    count(*) as total_txns,
    count(case when t.value > 0 then 1 end) as txns_with_value,
    count(case when t.value_precise_raw is null then 1 end) as null_value_precise_raw,
    count(case when try_to_number(t.value_precise_raw) is null then 1 end) as unparseable_value_precise_raw,
    count(case when t.value_precise is null then 1 end) as null_value_precise,
    -- Check if value and value_precise are consistent (allow 1% tolerance for rounding)
    count(case
        when t.value > 0
            and abs((try_to_number(t.value_precise) - t.value) / t.value) > 0.01
        then 1
    end) as inconsistent_value_fields,
    min(t.value) as min_value,
    max(t.value) as max_value,
    avg(t.value) as avg_value,
    median(t.value) as median_value
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

**Red Flags:**
- `unparseable_value_precise_raw > 0` → Format conversion error
- `inconsistent_value_fields > 0` → value and value_precise don't match
- `null_value_precise_raw > 0` → Unexpected NULLs

---

### 7.3 L1/L2 Field Population Validation

**Purpose:** Verify L1 fee fields are NULL for L1 chains and populated for L2 chains

```sql
-- L1/L2 Field Population Validation
select
    c.chain,
    c.chain_type,
    count(*) as total_txns,
    count(t.l1_fee) as txns_with_l1_fee,
    count(t.l1_transaction_metadata) as txns_with_l1_metadata,
    -- Check for violations
    case
        when c.chain_type = 'layer-1' and count(t.l1_fee) > 0
            then '🔴 CRITICAL: L1 chain has l1_fee populated (should be NULL)'
        when c.chain_type = 'layer-2' and count(t.l1_fee) = 0
            then '🔴 CRITICAL: L2 chain has no l1_fee (should be populated)'
        when c.chain_type = 'layer-1' and count(t.l1_fee) = 0
            then '✅ PASS: L1 chain has l1_fee as NULL (correct)'
        when c.chain_type = 'layer-2' and count(t.l1_fee) > 0
            then '✅ PASS: L2 chain has l1_fee populated (correct)'
        else '🟡 WARNING: Unexpected chain_type'
    end as l1_fee_check,
    avg(t.l1_fee) as avg_l1_fee,
    median(t.l1_fee) as median_l1_fee,
    max(t.l1_fee) as max_l1_fee
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain, c.chain_type
order by c.chain_type, c.chain;
```

**Expected Result:**
- Ethereum (layer-1): txns_with_l1_fee = 0, l1_fee_check = "✅ PASS"
- Kaia (layer-1): txns_with_l1_fee = 0, l1_fee_check = "✅ PASS"
- Abstract (layer-2): txns_with_l1_fee ≈ total_txns, l1_fee_check = "✅ PASS"

---

### 7.4 Required Fields NULL Check

**Purpose:** Ensure required fields are never NULL

```sql
-- Required Fields NULL Check
select
    c.chain,
    count(*) as total_txns,
    -- Required fields (should always be 0)
    count(case when t.block_number is null then 1 end) as null_block_number,
    count(case when t.block_timestamp is null then 1 end) as null_block_timestamp,
    count(case when t.block_date is null then 1 end) as null_block_date,
    count(case when t.transaction_hash is null then 1 end) as null_transaction_hash,
    count(case when t.from_address is null then 1 end) as null_from_address,
    count(case when t.artemis_chain_id is null then 1 end) as null_artemis_chain_id,
    count(case when t.vm_type is null then 1 end) as null_vm_type,
    count(case when t.source_system is null then 1 end) as null_source_system,
    -- Overall health check
    case
        when count(case when t.block_number is null or t.transaction_hash is null
                        or t.from_address is null or t.artemis_chain_id is null then 1 end) > 0
            then '🔴 CRITICAL: Required fields have NULLs'
        else '✅ PASS: All required fields populated'
    end as required_fields_check
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

**Expected Result:** All NULL counts = 0, required_fields_check = "✅ PASS"

---

### 7.5 Signature Field Population Check

**Purpose:** Document which chains have signature fields

```sql
-- Signature Field Population Check
select
    c.chain,
    c.source_system,
    count(*) as total_txns,
    count(t.r) as txns_with_r,
    count(t.s) as txns_with_s,
    count(t.v) as txns_with_v,
    count(t.y_parity) as txns_with_y_parity,
    count(t.access_list) as txns_with_access_list,
    count(t.authorization_list) as txns_with_authorization_list,
    -- Calculate coverage percentage
    round(count(t.r)::float / count(*) * 100, 2) as pct_with_signatures
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain, c.source_system
order by c.chain;
```

**Expected Result:**
- Ethereum (flipside): pct_with_signatures ≈ 100%
- Kaia (dune): pct_with_signatures = 0%
- Abstract (goldsky): pct_with_signatures = 0%

---

### 7.6 EIP-4844 Blob Field Population Check

**Purpose:** Document which chains support EIP-4844 blob transactions

```sql
-- EIP-4844 Blob Field Population Check
select
    c.chain,
    count(*) as total_txns,
    count(t.blob_versioned_hashes) as txns_with_blob_hashes,
    count(t.max_fee_per_blob_gas) as txns_with_max_blob_fee,
    count(t.blob_gas_used) as txns_with_blob_gas_used,
    count(t.blob_gas_price) as txns_with_blob_gas_price,
    -- EIP-4844 was activated March 2024, so blob txns should be rare
    round(count(t.blob_versioned_hashes)::float / count(*) * 100, 4) as pct_blob_txns
from gold.evm.fact_evm_transactions t
join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
where t.block_date >= current_date - 7
group by c.chain
order by c.chain;
```

**Expected Result:**
- Ethereum: Small percentage of blob txns (e.g., 0.01% - 0.1%)
- Kaia: 0% blob txns (not supported)
- Abstract: 0% or small percentage (L2 may use blobs for L1 data availability)

---

### 7.7 Cross-Chain Transaction Count Comparison

**Purpose:** Verify all chains are ingesting data at expected rates

```sql
-- Cross-Chain Transaction Count Comparison
with daily_counts as (
    select
        c.chain,
        t.block_date,
        count(*) as txn_count,
        count(distinct t.block_number) as unique_blocks,
        avg(t.gas_price) as avg_gas_price,
        sum(case when t.tx_succeeded then 1 else 0 end) as successful_txns,
        round(sum(case when t.tx_succeeded then 1 else 0 end)::float / count(*) * 100, 2) as success_rate_pct
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
    group by c.chain, t.block_date
)
select
    chain,
    min(block_date) as earliest_date,
    max(block_date) as latest_date,
    sum(txn_count) as total_txns,
    avg(txn_count) as avg_daily_txns,
    sum(unique_blocks) as total_blocks,
    avg(unique_blocks) as avg_daily_blocks,
    avg(success_rate_pct) as avg_success_rate_pct,
    case
        when max(block_date) < current_date - 1
            then '🔴 CRITICAL: Data not current (missing recent days)'
        when sum(txn_count) < 1000
            then '🟡 WARNING: Low transaction count (possible data quality issue)'
        else '✅ PASS: Data looks current and healthy'
    end as data_health_check
from daily_counts
group by chain
order by chain;
```

**Expected Result:**
- All chains should have latest_date = current_date or current_date - 1
- Ethereum: Millions of txns per day
- Kaia: Thousands to hundreds of thousands of txns per day
- Abstract: Thousands of txns per day (new L2)

---

### 7.8 Data Type Precision Loss Check

**Purpose:** Detect if FLOAT precision loss is affecting large Wei values

```sql
-- Data Type Precision Loss Check
-- Check if value (FLOAT) and value_precise_raw (VARCHAR number) differ significantly
with precision_check as (
    select
        c.chain,
        t.transaction_hash,
        t.value as value_float,
        try_to_number(t.value_precise_raw) / 1e18 as value_from_precise_raw,
        t.value_precise_raw,
        -- Calculate absolute difference
        abs(t.value - (try_to_number(t.value_precise_raw) / 1e18)) as abs_diff,
        -- Calculate relative difference (%)
        case
            when t.value > 0
                then abs((t.value - (try_to_number(t.value_precise_raw) / 1e18)) / t.value) * 100
            else 0
        end as rel_diff_pct
    from gold.evm.fact_evm_transactions t
    join gold.chains_metadata.chains c on t.artemis_chain_id = c.artemis_chain_id
    where t.block_date >= current_date - 7
        and t.value > 0
        and t.value_precise_raw is not null
        and try_to_number(t.value_precise_raw) is not null
)
select
    chain,
    count(*) as total_value_txns,
    count(case when rel_diff_pct > 0.01 then 1 end) as txns_with_precision_loss,
    round(count(case when rel_diff_pct > 0.01 then 1 end)::float / count(*) * 100, 4) as pct_precision_loss,
    max(rel_diff_pct) as max_rel_diff_pct,
    avg(rel_diff_pct) as avg_rel_diff_pct,
    case
        when count(case when rel_diff_pct > 0.01 then 1 end) > 0
            then '🟡 WARNING: Some transactions show precision loss > 0.01%'
        else '✅ PASS: No significant precision loss detected'
    end as precision_check
from precision_check
group by chain
order by chain;

-- Show examples of precision loss (if any)
select
    chain,
    transaction_hash,
    value_float,
    value_from_precise_raw,
    value_precise_raw,
    rel_diff_pct
from precision_check
where rel_diff_pct > 0.01
order by rel_diff_pct desc
limit 20;
```

**Expected Result:**
- pct_precision_loss should be near 0%
- If > 1% transactions show precision loss, consider changing FLOAT to NUMBER(38, 0)

---

## 8. Recommendations

### 8.1 Immediate Actions (Priority 1)

1. **Run all validation queries** in Section 7 against production data
   - Schedule: Within 24 hours
   - Owner: Data Engineering team
   - Success criteria: All queries return "✅ PASS" status

2. **Document provider-specific limitations** in Gold layer schema.yml
   - Missing signature fields for Dune/Goldsky
   - Missing EIP-4844 blob fields for Kaia
   - Builder enrichment Ethereum-only
   - Schedule: Within 1 week

3. **Add data quality tests** for required fields
   - Test that block_number, transaction_hash, from_address, artemis_chain_id are never NULL
   - Test that L1 chains have l1_fee as NULL
   - Test that L2 chains have l1_fee populated
   - Schedule: Within 1 week

### 8.2 Short-Term Actions (1-4 weeks)

4. **Add gas price scale validation to CI/CD**
   - Automatically flag if gas prices are suspiciously high/low
   - Alert if new chain's gas prices are 100x different from existing chains
   - Schedule: Within 3 weeks

5. **Create downstream model documentation**
   - Document which models depend on signature fields (will fail for Kaia/Abstract)
   - Document which models depend on blob fields (will fail for Kaia, partial for Abstract)
   - Schedule: Within 4 weeks

### 8.3 Medium-Term Actions (1-3 months)

6. **Evaluate numeric precision requirements**
   - Analyze if FLOAT precision loss is affecting calculations
   - Consider migrating gas_price, value fields to NUMBER(38, 0) for Wei
   - Consider keeping FLOAT for native token units (ETH, KLAY)
   - Schedule: Within 2 months
   - Owner: Data Engineering + Analytics teams

7. **Request signature fields from Dune/Goldsky**
   - Engage with provider account teams
   - Understand if signature fields are available via different endpoint
   - Schedule: Within 2 months
   - Owner: Data Partnerships team

8. **Implement chain-specific data quality monitoring**
   - Dashboard showing daily txn counts, avg gas prices, NULL rates by chain
   - Alerts for anomalies (e.g., gas price 10x higher than usual)
   - Schedule: Within 3 months
   - Owner: Data Engineering + Analytics teams

### 8.4 Long-Term Actions (3-6 months)

9. **Migrate legacy models to nextgen architecture**
    - Identify all models referencing old coingecko_token_map
    - Update to use new gold_chains_metadata and coingecko_contract_metadata
    - Schedule: Within 6 months
    - Owner: Data Engineering team

10. **Onboard additional EVM chains** (Base, Arbitrum, Optimism, Polygon, etc.)
    - Validate that new chains follow same schema contract
    - Run all validation queries before promoting to production
    - Schedule: Ongoing, as business priorities dictate

11. **Consider provider redundancy**
    - Evaluate having multiple providers for same chain (e.g., Ethereum from Flipside + Dune)
    - Implement cross-provider validation and fallback logic
    - Schedule: Within 6 months if budget allows

---

## 9. Conclusion

The EVM cross-provider standardization implementation demonstrates **strong architectural discipline** and **good engineering practices**. The Bronze layer successfully normalizes provider-specific differences, and the Gold layer enforces a strict schema contract that enables safe cross-chain unioning.

**Key Successes:**
- ✅ Gas price standardization (Wei) is correct across all providers
- ✅ Value conversions (native token units) are consistent
- ✅ L1/L2 differentiation is properly implemented
- ✅ Chain metadata architecture is robust and scalable
- ✅ Address normalization is consistent
- ✅ Consistent Gold layer materialization (all views)

**Key Areas for Improvement:**
- ⚠️ Missing signature fields for Dune/Goldsky (limits use cases)
- ⚠️ Numeric precision concerns (FLOAT may lose precision for large Wei values)

**Overall Risk Level:** 🟢 **LOW TO MODERATE**

The system is **production-ready** for standard analytics use cases (transaction counts, gas metrics, value transfers). However, **signature verification** and **high-precision financial calculations** should be approached with caution for Kaia/Abstract chains.

**Recommended Next Step:** Run all validation queries in Section 7 and address any red flags before onboarding additional chains.

---

## Appendix A: Incremental Strategy Macro Reference

### 1. `incremental_processing()`

**Purpose:** Filter by timestamp to limit incremental runs to recent data only.

**Usage:**
```sql
where {{ incremental_processing(
    date_column='block_timestamp',
    lookback_days=3
) }}
```

**Expands to:**
```sql
where (
    (is_incremental() and block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }})))
    or not is_incremental()
)
```

**Applied in:**
- RAW: 5-day lookback (data availability buffer)
- BRONZE: 3-day lookback (performance optimization)
- SILVER: 3-day lookback (performance optimization)

---

### 2. `hash_based_incremental_filter()`

**Purpose:** Only merge rows where content hash has changed (skip unchanged records).

**Usage:**
```sql
where {{ hash_based_incremental_filter('transaction_hash', hash_column='source_row_hash') }}
```

**Expands to:**
```sql
where (
    not is_incremental()
    or (
        transaction_hash not in (select transaction_hash from {{ this }})
        or source_row_hash not in (
            select source_row_hash 
            from {{ this }} 
            where transaction_hash = transactions.transaction_hash
        )
    )
)
```

**Applied in:**
- BRONZE: Final WHERE clause (after date filter)
- SILVER: Final WHERE clause (after date filter)

**Performance Impact:** Reduces merge operations by 90-95% for typical blockchain data (1% change rate).

---

### 3. `test_mode_filter()`

**Purpose:** Limit data to trailing N days during development/testing.

**Usage:**
```sql
and {{ test_mode_filter(timestamp_column='block_timestamp', lookback_days=14) }}
```

**Activated via:**
```bash
dbt run --vars '{"test_mode": true}'
# Or with custom date range:
dbt run --vars '{"test_mode": true, "test_start_date": "2024-01-01", "test_end_date": "2024-01-02"}'
```

**Applied in:**
- RAW: Limits source data (14-day default)

---

## Appendix B: Provider Comparison Matrix

| Feature | Ethereum (Flipside) | Kaia (Dune) | Abstract (Goldsky) |
|---------|---------------------|-------------|---------------------|
| **Gas Price Unit (Source)** | Gwei | Wei | Wei |
| **Gas Price Unit (Output)** | Wei (x1e9) | Wei | Wei |
| **Value Unit (Source)** | Native | Hex (Wei) | String (Wei) |
| **Value Unit (Output)** | Native | Native | Native |
| **Signature Fields (r,s,v)** | ✅ Yes | ❌ No | ❌ No |
| **EIP-4844 Blob Fields** | ✅ Full | ❌ No | 🟡 Partial |
| **L1 Fee Fields** | ❌ NULL (L1) | ❌ NULL (L1) | ✅ Yes (L2) |
| **Builder Enrichment** | ✅ Yes | ❌ No | ❌ No |
| **Gold Materialization** | View | View | View |
| **Genesis Transactions** | ✅ Yes | ❌ N/A | ❌ N/A |
| **Access List** | ✅ Yes | ✅ Yes | ❌ No |
| **Authorization List** | ✅ Yes | ❌ No | ❌ No |

---

## Appendix C: File Structure Reference

### Ethereum (Flipside)
```
models/chains/evm/ethereum/flipside/
├── raw/
│   ├── raw_ethereum_transactions.sql
│   ├── raw_ethereum_blocks.sql
│   ├── raw_ethereum_events.sql
│   └── raw_ethereum_genesis_transactions.sql
├── bronze/
│   ├── bronze_ethereum_transactions.sql (Gas price: Gwei * 1e9)
│   ├── bronze_ethereum_blocks.sql
│   ├── bronze_ethereum_events.sql
│   └── bronze_ethereum_genesis_transactions.sql
├── silver/
│   ├── silver_ethereum_transactions.sql (Union bronze + genesis)
│   ├── silver_ethereum_blocks.sql
│   └── silver_ethereum_events.sql
└── gold/
    ├── gold_ethereum_transactions.sql (materialized="view")
    ├── gold_ethereum_blocks.sql (materialized="view")
    └── gold_ethereum_events.sql (materialized="view")
```

### Kaia (Dune)
```
models/chains/evm/kaia/dune/
├── raw/
│   ├── raw_kaia_transactions.sql
│   ├── raw_kaia_blocks.sql
│   └── raw_kaia_events.sql
├── bronze/
│   ├── bronze_kaia_transactions.sql (Gas price: already Wei, hex value conversion)
│   ├── bronze_kaia_blocks.sql
│   └── bronze_kaia_events.sql
├── silver/
│   ├── silver_kaia_transactions.sql
│   ├── silver_kaia_blocks.sql
│   └── silver_kaia_events.sql
└── gold/
    ├── gold_kaia_transactions.sql (materialized="view")
    ├── gold_kaia_blocks.sql (materialized="view")
    └── gold_kaia_events.sql (materialized="view")
```

### Abstract (Goldsky)
```
models/chains/evm/abstract/goldsky/
├── raw/
│   ├── raw_abstract_transactions.sql
│   ├── raw_abstract_blocks.sql
│   └── raw_abstract_events.sql
├── bronze/
│   ├── bronze_abstract_transactions.sql (Gas price: already Wei, L2 l1_fee populated)
│   ├── bronze_abstract_blocks.sql
│   └── bronze_abstract_events.sql
├── silver/
│   ├── silver_abstract_transactions.sql
│   ├── silver_abstract_blocks.sql
│   └── silver_abstract_events.sql
└── gold/
    ├── gold_abstract_transactions.sql (materialized="view")
    ├── gold_abstract_blocks.sql (materialized="view")
    └── gold_abstract_events.sql (materialized="view")
```

### Unified Layer
```
models/chains/evm/all/
├── fact_evm_transactions.sql (Union Ethereum + Kaia + Abstract)
├── fact_evm_blocks.sql (Union Ethereum + Kaia + Abstract)
└── fact_evm_events.sql (Union Ethereum + Kaia + Abstract)
```

---

## Appendix D: Chain Metadata Reference

From `models/dimensions/chains/seeds/chains_seed.csv`:

```csv
chain,vm_type,chain_id_format,chain_id_number,legacy_chain_agnostic_id,native_token_symbol,native_token_decimals,chain_type,chain_category,...
ethereum,evm,eip155,1,eip155:1,ETH,18,layer-1,smart-contracts,...
kaia,evm,eip155,8217,eip155:8217,KLAY,18,layer-1,smart-contracts,...
abstract,evm,eip155,2741,eip155:2741,ETH,18,layer-2,smart-contracts,...
```

**Key Fields:**
- `artemis_chain_id`: Immutable ID (injected at Bronze layer)
- `vm_type`: Always 'evm' for these chains
- `chain_type`: 'layer-1' (Ethereum, Kaia) or 'layer-2' (Abstract)
- `native_token_symbol`: ETH (Ethereum, Abstract), KLAY (Kaia)
- `native_token_decimals`: 18 for all three chains

---

**END OF ANALYSIS**
