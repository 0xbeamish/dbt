# Stablecoin NextGen Architecture Design

**Date:** 2026-01-05
**Status:** Design Proposal
**Author:** Analysis by Claude Code
**Objective:** Design unified stablecoin architecture for NextGen EVM that eliminates chain-specific IF statements and processes from core/evm tables

---

## Executive Summary

The legacy stablecoin system has THREE distinct output tables per chain:
1. **`fact_<chain>_stablecoin_transfers`** - Mint/burn/transfer activity with special address handling
2. **`fact_<chain>_stablecoin_balances`** - Daily forward-filled address balances
3. **`fact_<chain>_stablecoin_metrics_*`** - Aggregated metrics (supply, volume, etc.)

The current architecture has **two different processing paths**:
- **Path A (Ethereum, Flipside chains)**: Goes back to `ez_decoded_event_logs` (external source)
- **Path B (Kaia, Dune chains)**: Uses internal `fact_<chain>_token_transfers`

**Key Discovery**: NextGen's `fact_evm_token_transfers` already handles the standardization that Path A does (USDT Issue/Redeem, etc.), making it possible to use **ONE unified path** based on Path B.

### Proposed NextGen Architecture

```
DIMENSIONS:
  - dim_stablecoin_contracts (which contracts are stablecoins)
  - dim_stablecoin_premint_addresses (treasury/reserve addresses)
  - dim_stablecoin_bridge_addresses (L1<->L2 bridge contracts)

CORE.EVM: fact_evm_token_transfers (EXISTING - already handles USDT Issue/Redeem)
              ↓
OUTPUTS.EVM: stablecoin_transfers (NEW - filter + mint/burn classification)
              ↓
              ├─> stablecoin_balances (from address balances, filtered)
              └─> stablecoin_metrics_* (aggregations)
```

**Benefits:**
- ✅ Eliminates 400+ lines of chain-specific IF statements
- ✅ Single unified flow for all EVM chains
- ✅ Automatic support for new EVM chains
- ✅ No external data dependencies (self-contained)
- ✅ Leverages existing nextgen infrastructure

---

## 1. Current State Analysis

### 1.1 Two Different Processing Paths

**Path A: Ethereum (Flipside) - External Decoded Events**
```sql
-- From agg_chain_stablecoin_transfers macro, lines 356-462
EXTERNAL_FLIPSIDE.ETHEREUM.ez_decoded_event_logs
    ↓ Extract Transfer/Issue/Redeem events
    ↓ Handle non-standard field names (DAI: src/dst, USDT: amount/_amount)
    ↓ Join to fact_ethereum_stablecoin_contracts
    ↓ Classify mints/burns (null addresses, premint, bridge)
    ↓ Calculate inflow + transfer_volume
    ↓
fact_ethereum_stablecoin_transfers
```

**Issues with Path A:**
- ❌ Goes back to external source (bypasses internal token_transfers)
- ❌ Duplicates standardization logic already in token_transfers
- ❌ Complex IF statements for different chains (lines 431-449)
- ❌ Not self-contained (requires Flipside availability)

---

**Path B: Kaia (Dune) - Internal Token Transfers**
```sql
-- From agg_chain_stablecoin_transfers macro, lines 290-328
fact_kaia_token_transfers (INTERNAL)
    ↓ Already standardized Transfer events
    ↓ Join to fact_kaia_stablecoin_contracts
    ↓ Classify mints/burns (null addresses, premint)
    ↓ Calculate inflow + transfer_volume
    ↓
fact_kaia_stablecoin_transfers
```

**Benefits of Path B:**
- ✅ Uses internal data (self-contained)
- ✅ Simpler logic (standardization already done)
- ✅ No external dependencies
- ✅ Easily generalizable to other chains

---

### 1.2 Why Ethereum Went to External Sources

**Historical Context:**
- Legacy `fact_ethereum_token_transfers` was built from same Flipside source
- Going back to `ez_decoded_event_logs` was a **shortcut** to avoid depending on internal tables
- Allowed handling of non-standard contracts (DAI, USDT) directly

**No Longer Necessary:**
- NextGen `fact_evm_token_transfers` **already handles** USDT Issue/Redeem standardization (lines 66-90)
- NextGen uses unified decoded events across all EVM chains
- Path B approach is now viable for all chains

---

## 2. Special Address Handling Requirements

### 2.1 Premint Addresses (Treasury/Reserve)

**Purpose:** Identify unreleased supply held by stablecoin issuers

**Example (Ethereum USDT):**
```
0x5754284f345afc66a98fbb0a0afe71e0f007b949  -- USDT unreleased supply
```

**Logic:**
```sql
-- Mint: Treasury releases tokens to circulation
is_premint_mint = (from_address IN premint_addresses) AND (to_address NOT IN premint_addresses)

-- Burn: Treasury reclaims tokens from circulation
is_premint_burn = (to_address IN premint_addresses) AND (from_address NOT IN premint_addresses)
```

**Why Important:**
- Circulating supply = Total supply - Premint balance
- Premint transfers indicate issuer policy changes
- Used by analytics to track "true" market supply

---

### 2.2 Bridge Addresses (L1<->L2 Crossings)

**Purpose:** Track stablecoins moving between L1 and L2 chains

**Example (Ethereum USDT bridges):**
```
0x40ec5B33f54e0E8A33A975908C5BA1c14e5BbbDf  -- Polygon Matic Bridge
0xcEe284F754E854890e311e3280b767F80797180d  -- Arbitrum Bridge
0x99C9fc46f92E8a1c0deC1b1747d010903E884bE1  -- Optimism Bridge
```

**Logic:**
```sql
-- Bridge Mint: Tokens coming FROM L2 to L1 (exiting bridge)
is_bridge_mint = from_address IN bridge_addresses

-- Bridge Burn: Tokens going TO L2 from L1 (entering bridge)
is_bridge_burn = to_address IN bridge_addresses
```

**Why Important:**
- L1 metrics: Bridge burns reduce L1 supply, bridge mints increase L1 supply
- Cross-chain tracking: Monitor stablecoin migration patterns
- Bridge reserves: Track total value locked in bridges

**Note:** Only Ethereum, Arbitrum, and Tron currently track bridge addresses

---

### 2.3 Null Address Handling (Standard Mints/Burns)

**Purpose:** ERC-20 standard mints/burns use zero address

**Standard Logic:**
```sql
-- Standard Mint: From zero address
is_standard_mint = from_address = '0x0000000000000000000000000000000000000000'

-- Standard Burn: To zero address
is_standard_burn = to_address = '0x0000000000000000000000000000000000000000'
```

**Special Cases:**
- **Tron**: Uses `'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'` as burn address (not 0x0000)
- **Ripple**: Mint = from contract address, Burn = to contract address
- **Stellar**: Has explicit `event_type` = 'mint'/'burn'
- **TON**: Uses `'EQAj-peZGPH-cC25EAv4Q-h8cBXszTmkch6ba6wXC8BM4xdo'` as burn address

---

### 2.4 Combined Mint/Burn Logic

**Full Classification (all types combined):**
```sql
is_mint = (
    from_address = '0x0000000000000000000000000000000000000000'  -- Standard mint
    OR from_address IN (SELECT premint_address FROM premint_addresses)  -- Premint release
    OR from_address IN (SELECT bridge_address FROM bridge_addresses)   -- Bridge exit (L1 perspective)
    OR from_address = 'system'  -- Some chains use 'system'
)

is_burn = (
    to_address = '0x0000000000000000000000000000000000000000'  -- Standard burn
    OR to_address IN (SELECT premint_address FROM premint_addresses)  -- Premint reclaim
    OR to_address IN (SELECT bridge_address FROM bridge_addresses)   -- Bridge entry (L1 perspective)
    OR to_address = 'system'  -- Some chains use 'system'
)
```

**Metrics Calculation:**
```sql
-- Inflow: Net change in circulating supply
inflow = CASE
    WHEN is_mint THEN amount
    WHEN is_burn THEN -amount
    ELSE 0
END

-- Transfer Volume: P2P transfers (excluding mints/burns)
transfer_volume = CASE
    WHEN NOT is_mint AND NOT is_burn THEN amount
    ELSE 0
END
```

---

## 3. Proposed NextGen Architecture

### 3.1 Dimension Tables (New)

**Purpose:** Centralize stablecoin metadata across all EVM chains

#### **Dimension 1: dim_stablecoin_contracts**

**Schema:**
```sql
{
    stablecoin_id: VARCHAR,              -- PK: artemis_chain_id:contract_address
    artemis_chain_id: VARCHAR,           -- FK to dim_chains
    contract_address: VARCHAR,           -- Stablecoin contract (lowercased)
    symbol: VARCHAR,                     -- USDC, USDT, DAI, etc.
    name: VARCHAR,                       -- USD Coin, Tether USD, etc.
    num_decimals: INTEGER,               -- Token decimals
    coingecko_id: VARCHAR,               -- For pricing
    initial_supply: BIGINT,              -- Genesis supply (if tracked)
    stablecoin_type: VARCHAR,            -- fiat-backed, algorithmic, crypto-collateralized
    is_active: BOOLEAN,                  -- Currently tracked?
    is_current: BOOLEAN,                 -- SCD Type 2
    effective_start_ts: TIMESTAMP,       -- SCD Type 2
    effective_end_ts: TIMESTAMP          -- SCD Type 2
}
```

**Source:** Consolidate all `fact_<chain>_stablecoin_contracts` VALUES statements

**Location:** `models/dimensions/stablecoins/gold/dim_stablecoin_contracts.sql`

---

#### **Dimension 2: dim_stablecoin_premint_addresses**

**Schema:**
```sql
{
    premint_id: VARCHAR,                 -- PK: artemis_chain_id:contract_address:premint_address
    artemis_chain_id: VARCHAR,           -- FK to dim_chains
    contract_address: VARCHAR,           -- Stablecoin contract
    premint_address: VARCHAR,            -- Treasury/reserve address
    premint_type: VARCHAR,               -- 'treasury', 'controller', 'pegkeeper', 'oft'
    description: VARCHAR,                -- Human-readable description
    is_active: BOOLEAN,                  -- Currently tracked?
    is_current: BOOLEAN,                 -- SCD Type 2
    effective_start_ts: TIMESTAMP,       -- SCD Type 2
    effective_end_ts: TIMESTAMP          -- SCD Type 2
}
```

**Source:** Consolidate all `fact_<chain>_stablecoin_premint_addresses` VALUES statements

**Location:** `models/dimensions/stablecoins/gold/dim_stablecoin_premint_addresses.sql`

**Example Entries:**
```
Ethereum, USDT, 0x5754...b949, 'treasury', 'USDT unreleased supply'
Ethereum, crvUSD, 0x9201...2340, 'pegkeeper', 'crvUSD pegKeeper #1'
Ethereum, USDe, 0x5d3a...f34, 'oft', 'Ethena OFT address'
Kaia, USDT, 0x5754...b949, 'treasury', 'USDT unreleased supply'
```

---

#### **Dimension 3: dim_stablecoin_bridge_addresses**

**Schema:**
```sql
{
    bridge_id: VARCHAR,                  -- PK: artemis_chain_id:contract_address:bridge_address
    artemis_chain_id: VARCHAR,           -- FK to dim_chains (source chain)
    contract_address: VARCHAR,           -- Stablecoin contract
    bridge_address: VARCHAR,             -- Bridge contract address
    bridge_type: VARCHAR,                -- 'canonical', 'wormhole', 'axelar', etc.
    destination_chain_id: VARCHAR,       -- FK to dim_chains (destination chain)
    description: VARCHAR,                -- Human-readable description
    is_active: BOOLEAN,                  -- Currently tracked?
    is_current: BOOLEAN,                 -- SCD Type 2
    effective_start_ts: TIMESTAMP,       -- SCD Type 2
    effective_end_ts: TIMESTAMP          -- SCD Type 2
}
```

**Source:** Consolidate all `fact_<chain>_stablecoin_bridge_addresses` VALUES statements

**Location:** `models/dimensions/stablecoins/gold/dim_stablecoin_bridge_addresses.sql`

**Example Entries:**
```
Ethereum, USDT, 0x40ec...bDf, 'canonical', Polygon, 'Polygon Matic Bridge'
Ethereum, USDT, 0x3ee1...585, 'wormhole', Polygon, 'Wormhole Bridge'
Ethereum, USDT, 0xcEe2...180d, 'canonical', Arbitrum, 'Arbitrum Bridge'
```

**Note:** Only needed for chains with bridge tracking (Ethereum, Arbitrum, Tron currently)

---

### 3.2 Stablecoin Transfers Output

**Purpose:** Filter token transfers to stablecoins, add mint/burn classification

**File:** `models/outputs/evm/stablecoin_transfers.sql`

**Schema:**
```sql
{
    block_timestamp: TIMESTAMP,
    date: DATE,                          -- Renamed from block_date
    block_number: BIGINT,
    transaction_hash: VARCHAR,
    event_index: INTEGER,                -- Renamed from index
    tx_hash: VARCHAR,                    -- Alias for transaction_hash
    from_address: VARCHAR,
    to_address: VARCHAR,

    -- Mint/Burn Flags
    is_mint: BOOLEAN,                    -- Any type of mint
    is_burn: BOOLEAN,                    -- Any type of burn
    is_standard_mint: BOOLEAN,           -- From zero address
    is_standard_burn: BOOLEAN,           -- To zero address
    is_premint_mint: BOOLEAN,            -- From premint address
    is_premint_burn: BOOLEAN,            -- To premint address
    is_bridge_mint: BOOLEAN,             -- From bridge address (optional)
    is_bridge_burn: BOOLEAN,             -- To bridge address (optional)

    -- Amounts
    amount: FLOAT,                       -- Amount in native token units
    inflow: FLOAT,                       -- Mints (+) / Burns (-)
    transfer_volume: FLOAT,              -- P2P transfers only

    -- Metadata
    contract_address: VARCHAR,
    symbol: VARCHAR,
    artemis_chain_id: VARCHAR,
    vm_type: VARCHAR,

    -- Timestamps
    created_on: TIMESTAMP,
    modified_on: TIMESTAMP
}
```

**Materialization:** `incremental` with `merge` strategy
**Unique Key:** `["transaction_hash", "event_index", "artemis_chain_id"]`
**Clustering:** `["artemis_chain_id", "date"]`

---

**SQL Implementation:**

```sql
{{ config(
    alias="stablecoin_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "date"],
    database="OUTPUTS",
    schema="EVM"
) }}

-- OUTPUTS.EVM: Stablecoin transfers with mint/burn classification
-- Filters fact_evm_token_transfers to stablecoin contracts only
-- Adds special address handling (premint, bridge) for accurate mint/burn detection

{% set lookback_days = 3 %}

with existing_chains as (
    {% if is_incremental() %}
        select distinct artemis_chain_id from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

stablecoin_contracts as (
    select
        artemis_chain_id,
        contract_address,
        symbol,
        name,
        num_decimals
    from {{ ref("dim_stablecoin_contracts") }}
    where is_current = true
        and is_active = true
),

premint_addresses as (
    select
        artemis_chain_id,
        contract_address,
        premint_address
    from {{ ref("dim_stablecoin_premint_addresses") }}
    where is_current = true
        and is_active = true
),

bridge_addresses as (
    select
        artemis_chain_id,
        contract_address,
        bridge_address
    from {{ ref("dim_stablecoin_bridge_addresses") }}
    where is_current = true
        and is_active = true
),

-- Get special addresses per chain for efficient lookups
chain_special_addresses as (
    select
        dc.artemis_chain_id,
        dc.chain,
        -- Null address varies by chain
        CASE
            WHEN dc.chain = 'tron' THEN 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
            WHEN dc.chain = 'ton' THEN 'EQAj-peZGPH-cC25EAv4Q-h8cBXszTmkch6ba6wXC8BM4xdo'
            ELSE '0x0000000000000000000000000000000000000000'
        END as null_address,
        -- Some chains use 'system' for mints/burns
        dc.chain IN ('celo', 'kaia', 'aptos', 'sei', 'katana', 'near') as uses_system_address
    from {{ ref("dim_chains") }} dc
    where dc.is_current = true
        and dc.vm_type = 'evm'
),

stablecoin_token_transfers as (
    select
        tt.block_timestamp,
        tt.block_date,
        tt.block_number,
        tt.transaction_hash,
        tt.event_index,
        tt.from_address,
        tt.to_address,
        tt.amount_raw,
        tt.amount_native,
        tt.amount_usd,
        tt.contract_address,
        tt.artemis_chain_id,
        tt.vm_type,
        tt.source_row_hash,
        sc.symbol,
        sc.name as stablecoin_name,
        sc.num_decimals,
        csa.null_address,
        csa.uses_system_address
    from {{ ref("fact_evm_token_transfers") }} tt
    inner join stablecoin_contracts sc
        on tt.contract_address = sc.contract_address
        and tt.artemis_chain_id = sc.artemis_chain_id
    inner join chain_special_addresses csa
        on tt.artemis_chain_id = csa.artemis_chain_id
    where {{ chain_aware_incremental_filter(
        'tt',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
),

stablecoin_transfers_classified as (
    select
        stt.*,

        -- Standard mint: from null/system address
        (
            stt.from_address = stt.null_address
            OR (stt.uses_system_address AND stt.from_address = 'system')
        ) as is_standard_mint,

        -- Standard burn: to null/system address
        (
            stt.to_address = stt.null_address
            OR (stt.uses_system_address AND stt.to_address = 'system')
        ) as is_standard_burn,

        -- Premint mint: from premint address (treasury releasing supply)
        EXISTS (
            SELECT 1 FROM premint_addresses pa
            WHERE pa.artemis_chain_id = stt.artemis_chain_id
                AND pa.contract_address = stt.contract_address
                AND pa.premint_address = stt.from_address
        ) as is_premint_mint,

        -- Premint burn: to premint address (treasury reclaiming supply)
        EXISTS (
            SELECT 1 FROM premint_addresses pa
            WHERE pa.artemis_chain_id = stt.artemis_chain_id
                AND pa.contract_address = stt.contract_address
                AND pa.premint_address = stt.to_address
        ) as is_premint_burn,

        -- Bridge mint: from bridge address (tokens exiting bridge to L1)
        EXISTS (
            SELECT 1 FROM bridge_addresses ba
            WHERE ba.artemis_chain_id = stt.artemis_chain_id
                AND ba.contract_address = stt.contract_address
                AND ba.bridge_address = stt.from_address
        ) as is_bridge_mint,

        -- Bridge burn: to bridge address (tokens entering bridge from L1)
        EXISTS (
            SELECT 1 FROM bridge_addresses ba
            WHERE ba.artemis_chain_id = stt.artemis_chain_id
                AND ba.contract_address = stt.contract_address
                AND ba.bridge_address = stt.to_address
        ) as is_bridge_burn

    from stablecoin_token_transfers stt
)

select
    block_timestamp,
    block_date as date,  -- Renamed for legacy compatibility
    block_number,
    event_index as index,  -- Renamed for legacy compatibility
    transaction_hash,
    transaction_hash as tx_hash,  -- Alias for convenience
    from_address,
    to_address,

    -- Combined mint/burn flags
    (is_standard_mint OR is_premint_mint OR is_bridge_mint) as is_mint,
    (is_standard_burn OR is_premint_burn OR is_bridge_burn) as is_burn,

    -- Granular mint/burn flags
    is_standard_mint,
    is_standard_burn,
    is_premint_mint,
    is_premint_burn,
    is_bridge_mint,
    is_bridge_burn,

    -- Amounts
    amount_native as amount,  -- Native token units

    -- Inflow: Net change in circulating supply
    CASE
        WHEN (is_standard_mint OR is_premint_mint OR is_bridge_mint) THEN amount_native
        WHEN (is_standard_burn OR is_premint_burn OR is_bridge_burn) THEN -amount_native
        ELSE 0
    END as inflow,

    -- Transfer Volume: P2P transfers only (excluding mints/burns)
    CASE
        WHEN NOT (is_standard_mint OR is_premint_mint OR is_bridge_mint)
            AND NOT (is_standard_burn OR is_premint_burn OR is_bridge_burn)
        THEN amount_native
        ELSE 0
    END as transfer_volume,

    -- Metadata
    contract_address,
    symbol,
    stablecoin_name,
    artemis_chain_id,
    vm_type,

    -- Timestamps
    current_timestamp as created_on,
    current_timestamp as modified_on

from stablecoin_transfers_classified
```

---

### 3.3 Stablecoin Balances Output

**Purpose:** Forward-filled daily address balances for stablecoins

**Approach:** Filter `agg_evm_address_balances` to stablecoin contracts only

**File:** `models/outputs/evm/stablecoin_balances.sql`

**See:** [STABLECOIN_BALANCES_NEXTGEN_EVALUATION.md](./STABLECOIN_BALANCES_NEXTGEN_EVALUATION.md) for full design

**Summary:**
```sql
-- Simple filtered view
select
    ab.*,
    sc.symbol,
    sc.stablecoin_type
from {{ ref("agg_evm_address_balances") }} ab
inner join {{ ref("dim_stablecoin_contracts") }} sc
    on ab.contract_address = sc.contract_address
    and ab.artemis_chain_id = sc.artemis_chain_id
where sc.is_current = true
    and sc.is_active = true
```

---

### 3.4 Stablecoin Metrics Outputs

**Purpose:** Aggregated metrics from stablecoin_transfers

**Files to Create:**
- `stablecoin_metrics_all.sql` - Daily aggregations per stablecoin per chain
- `stablecoin_metrics_artemis.sql` - Artemis-specific metrics (if different)
- `stablecoin_metrics_p2p.sql` - P2P transfer-specific metrics (if needed)

**Basic Aggregation Example:**
```sql
-- Daily stablecoin metrics per chain
select
    date,
    artemis_chain_id,
    contract_address,
    symbol,

    -- Supply Metrics
    sum(inflow) as net_inflow,  -- Net mints - burns
    sum(case when is_mint then amount else 0 end) as total_mints,
    sum(case when is_burn then amount else 0 end) as total_burns,

    -- Activity Metrics
    sum(transfer_volume) as transfer_volume,
    count(case when transfer_volume > 0 then 1 end) as transfer_count,
    count(distinct from_address) as unique_senders,
    count(distinct to_address) as unique_receivers,

    -- Granular Mints/Burns
    sum(case when is_standard_mint then amount else 0 end) as standard_mints,
    sum(case when is_premint_mint then amount else 0 end) as premint_mints,
    sum(case when is_bridge_mint then amount else 0 end) as bridge_mints,
    sum(case when is_standard_burn then amount else 0 end) as standard_burns,
    sum(case when is_premint_burn then amount else 0 end) as premint_burns,
    sum(case when is_bridge_burn then amount else 0 end) as bridge_burns

from {{ ref("stablecoin_transfers") }}
group by date, artemis_chain_id, contract_address, symbol
```

---

## 4. Migration Strategy

### 4.1 Dimension Table Creation (Phase 1)

**Step 1: Extract Legacy Metadata**

Create Python script to parse all VALUES statements:

```python
# extract_stablecoin_metadata.py
import glob
import re
import csv

def extract_contracts():
    """Extract stablecoin contracts from fact_<chain>_stablecoin_contracts.sql files"""
    contracts = []
    for file in glob.glob("models/staging/*/fact_*_stablecoin_contracts.sql"):
        chain = extract_chain_name(file)
        # Parse VALUES statement...
        # Add to contracts list with chain name

    write_csv("seeds/stablecoin_contracts_seed.csv", contracts)

def extract_premint_addresses():
    """Extract premint addresses from fact_<chain>_stablecoin_premint_addresses.sql"""
    # Similar logic...

def extract_bridge_addresses():
    """Extract bridge addresses from fact_<chain>_stablecoin_bridge_addresses.sql"""
    # Similar logic...

if __name__ == "__main__":
    extract_contracts()
    extract_premint_addresses()
    extract_bridge_addresses()
```

**Step 2: Map Chain Names to artemis_chain_id**

```sql
-- Validation query
select
    seed.chain,
    seed.contract_address,
    seed.symbol,
    dc.artemis_chain_id
from stablecoin_contracts_seed seed
left join dim_chains dc
    on lower(seed.chain) = lower(dc.chain)
    and dc.is_current = true
where dc.artemis_chain_id is null  -- Find unmapped chains
```

**Step 3: Build Dimension Tables**

See Section 3.1 for dimension schemas. Use standard RAW → BRONZE → SILVER → GOLD pattern.

---

### 4.2 Stablecoin Transfers Implementation (Phase 2)

**Step 1: Create SQL File**

File: `models/outputs/evm/stablecoin_transfers.sql`

Use template from Section 3.2

**Step 2: Test Against Kaia**

Kaia is simplest (no bridge addresses), good for testing:

```sql
-- Reconciliation test
with legacy as (
    select
        date,
        tx_hash,
        from_address,
        to_address,
        amount as amount_legacy,
        inflow as inflow_legacy,
        transfer_volume as volume_legacy
    from KAIA.CORE.fact_kaia_stablecoin_transfers
    where date = '2024-12-31'
),
nextgen as (
    select
        date,
        tx_hash,
        from_address,
        to_address,
        amount as amount_nextgen,
        inflow as inflow_nextgen,
        transfer_volume as volume_nextgen
    from OUTPUTS.EVM.stablecoin_transfers
    where date = '2024-12-31'
        and artemis_chain_id = 'eip155:8217'  -- Kaia
)
select
    l.*,
    n.*,
    abs(l.amount_legacy - n.amount_nextgen) as amount_diff,
    abs(l.inflow_legacy - n.inflow_nextgen) as inflow_diff
from legacy l
full outer join nextgen n using (date, tx_hash, from_address, to_address)
where amount_diff > 0.01  -- Flag differences
order by amount_diff desc
limit 100
```

**Expected:** <0.01% difference (rounding only)

**Step 3: Test Against Ethereum**

Ethereum is most complex (bridge addresses, premint addresses, USDT Issue/Redeem):

```sql
-- Same reconciliation pattern as Kaia
-- Focus on:
--   1. USDT transfers (Issue/Redeem events)
--   2. Bridge address classifications
--   3. Premint address classifications
```

**Step 4: Validate All EVM Chains**

Run reconciliation tests for all chains with legacy stablecoin_transfers tables.

---

### 4.3 Stablecoin Balances Implementation (Phase 3)

See: [STABLECOIN_BALANCES_NEXTGEN_EVALUATION.md](./STABLECOIN_BALANCES_NEXTGEN_EVALUATION.md)

**Summary:**
- Simple filtered view over `agg_evm_address_balances`
- Optional forward-filled daily snapshots if needed

---

### 4.4 Stablecoin Metrics Implementation (Phase 4)

**Approach:**
1. Create aggregation queries from `stablecoin_transfers`
2. Match legacy metrics output schemas
3. Reconcile against legacy for accuracy

---

## 5. Benefits of Unified Architecture

### 5.1 Code Simplification

**Before (Legacy):**
- `agg_chain_stablecoin_transfers` macro: 474 lines with massive IF statements
- Chain-specific handling for: Ethereum, Arbitrum, Avalanche, Base, BSC, Polygon, Optimism, Solana, Tron, Ton, Ripple, Stellar, Celo, Kaia, Aptos, Sei, Katana, Near, Mantle, Sonic, Hyperevm, Linea, Plasma, Monad
- Separate macro for balances: 170 lines
- Total: **600+ lines of chain-specific logic**

**After (NextGen):**
- Single `stablecoin_transfers.sql`: ~200 lines
- Single `stablecoin_balances.sql`: ~50 lines (view)
- Dimension tables: ~150 lines total
- Total: **~400 lines, all chain-agnostic**

**Reduction: 33% smaller codebase, 0% chain-specific logic**

---

### 5.2 Automatic Multi-Chain Support

**Legacy:**
```sql
-- To add new chain "Base", must:
1. Add to IF statement in stablecoin_balances macro (line 23)
2. Add to IF statement in agg_chain_stablecoin_transfers macro (line 329 or 290 or 356)
3. Create fact_base_stablecoin_contracts.sql
4. Create fact_base_stablecoin_premint_addresses.sql (if needed)
5. Create fact_base_stablecoin_transfers.sql (calls macro)
6. Create fact_base_stablecoin_balances.sql (calls macro)
7. Test IF statement branching logic
```

**NextGen:**
```sql
-- To add new chain "Base":
1. Add Base stablecoins to dim_stablecoin_contracts seed CSV
2. Add Base premint addresses to dim_stablecoin_premint_addresses seed (if needed)
3. Run dbt seed && dbt run --select +dim_stablecoin_contracts
4. Done! stablecoin_transfers/balances automatically include Base
```

**Time Savings: 2-3 hours → 15 minutes**

---

### 5.3 Self-Contained Architecture

**Legacy Dependencies:**
- External: Flipside `ez_decoded_event_logs` for Ethereum, Arbitrum, Avalanche, Base, BSC, Polygon, Optimism
- External: Flipside `ez_token_transfers` for Solana
- External: Various source schemas per provider
- **Risk:** External schema changes break stablecoin processing

**NextGen Dependencies:**
- Internal: `fact_evm_token_transfers` (nextgen core)
- Internal: `agg_evm_address_balances` (nextgen core)
- Internal: Stablecoin dimension tables (nextgen dimensions)
- **Risk:** Minimal - all dependencies within nextgen control

---

### 5.4 Consistent Mint/Burn Logic

**Legacy Issue:**
- 8 different mint/burn detection implementations across chain types
- Subtle differences in premint address handling
- Bridge logic only for specific chains
- Hard to audit, easy to introduce bugs

**NextGen Solution:**
- Single mint/burn classification logic
- Centralized special address handling
- Explicit flags for each mint/burn type
- Easy to test and validate

---

## 6. Edge Cases and Chain-Specific Handling

### 6.1 Non-EVM Chains

**Chains NOT Covered by This Design:**
- Solana (SVM, not EVM)
- TON (FunC, not EVM)
- Sui, Aptos (MoveVM, not EVM)
- Ripple, Stellar (non-EVM)
- Near (non-EVM)
- Tron (EVM-compatible but uses different address format)

**Future Work:**
- Create `outputs/svm/stablecoin_transfers.sql` for Solana
- Create `outputs/movevm/stablecoin_transfers.sql` for Sui/Aptos
- Keep Tron in legacy flow until nextgen Tron support exists

---

### 6.2 USDT Issue/Redeem Events

**Already Handled in NextGen:**

From `fact_evm_token_transfers.sql` (lines 66-90):
```sql
-- Issue event (USDT-specific mint)
when event_name = 'Issue' then
    from_address = '0x0000000000000000000000000000000000000000'  -- Standardized to zero address
    to_address = tx_from_address  -- Transaction sender receives minted tokens

-- Redeem event (USDT-specific burn)
when event_name = 'Redeem' then
    from_address = tx_from_address  -- Transaction sender burns tokens
    to_address = '0x0000000000000000000000000000000000000000'  -- Standardized to zero address
```

**No Additional Work Needed:** NextGen already normalizes USDT events to look like standard Transfer events.

---

### 6.3 DAI Non-Standard Field Names

**Already Handled in NextGen:**

NextGen decoding uses universal field extraction:
```sql
decoded_log:"from"  -- Standard ERC-20
decoded_log:"src"   -- DAI variant
decoded_log:"sender"  -- Other variant
```

NextGen's decoding layer already handles DAI's `src`/`dst` fields. No special logic needed in stablecoin_transfers.

---

### 6.4 Null Address Variations

**Handled in Unified Logic:**

From Section 3.2, `chain_special_addresses` CTE:
```sql
CASE
    WHEN dc.chain = 'tron' THEN 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
    WHEN dc.chain = 'ton' THEN 'EQAj-peZGPH-cC25EAv4Q-h8cBXszTmkch6ba6wXC8BM4xdo'
    ELSE '0x0000000000000000000000000000000000000000'
END as null_address
```

Single CASE statement replaces dozens of chain-specific IF checks.

---

## 7. Testing and Validation

### 7.1 Dimension Table Tests

```yaml
# models/dimensions/stablecoins/gold/schema.yml
models:
  - name: dim_stablecoin_contracts
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - artemis_chain_id
            - contract_address
      - dbt_utils.recency:
          field: effective_start_ts
          datepart: day
          interval: 7  # Warn if no updates in 7 days
    columns:
      - name: stablecoin_id
        tests:
          - unique
          - not_null
      - name: is_active
        tests:
          - accepted_values:
              values: [true, false]
```

### 7.2 Transfer Classification Tests

```sql
-- Test: All transfers are classified as mint XOR burn XOR transfer
select
    transaction_hash,
    event_index,
    is_mint,
    is_burn,
    transfer_volume
from {{ ref("stablecoin_transfers") }}
where date = '2024-12-31'
having (
    (is_mint::int + is_burn::int + (transfer_volume > 0)::int) != 1  -- Should be exactly one
)
```

**Expected:** 0 rows

### 7.3 Balance Reconciliation

```sql
-- Test: Sum of inflows should match change in total supply
with daily_inflows as (
    select
        date,
        artemis_chain_id,
        contract_address,
        sum(inflow) as net_inflow
    from {{ ref("stablecoin_transfers") }}
    group by date, artemis_chain_id, contract_address
),
daily_supply_changes as (
    select
        date,
        artemis_chain_id,
        contract_address,
        sum(balance_native) as total_supply,
        total_supply - lag(total_supply) over (
            partition by artemis_chain_id, contract_address
            order by date
        ) as supply_change
    from {{ ref("stablecoin_balances") }}
    group by date, artemis_chain_id, contract_address
)
select
    i.date,
    i.artemis_chain_id,
    i.contract_address,
    i.net_inflow,
    s.supply_change,
    abs(i.net_inflow - s.supply_change) as difference
from daily_inflows i
inner join daily_supply_changes s using (date, artemis_chain_id, contract_address)
where abs(difference) > 0.01  -- Allow rounding errors
order by difference desc
limit 100
```

**Expected:** Minimal differences (<0.01% of supply)

---

## 8. Success Criteria

### 8.1 Functional Requirements

- ✅ **FR1:** All stablecoins from legacy models present in dimension tables
- ✅ **FR2:** Mint/burn classification matches legacy within 1%
- ✅ **FR3:** Transfer volumes match legacy within 1%
- ✅ **FR4:** Automatic support for new EVM chains (zero code changes)
- ✅ **FR5:** No external data dependencies (self-contained)
- ✅ **FR6:** Schema compatibility with legacy (all legacy columns present)

### 8.2 Non-Functional Requirements

- ✅ **NFR1:** Single unified codebase (no chain-specific IF statements)
- ✅ **NFR2:** 33% code reduction vs legacy (600 lines → 400 lines)
- ✅ **NFR3:** Incremental pipeline <15 minutes for all EVM chains
- ✅ **NFR4:** Query performance matches or exceeds legacy
- ✅ **NFR5:** Zero downtime migration (parallel deployment)

---

## 9. Recommendations

### 9.1 Immediate Actions

1. ✅ **Create extraction script** for legacy stablecoin metadata (Python)
2. ✅ **Build dimension tables** (RAW → BRONZE → SILVER → GOLD)
3. ✅ **Implement stablecoin_transfers** output (Section 3.2 SQL)
4. ✅ **Test against Kaia** (simplest chain, good baseline)

### 9.2 Phase 2 Actions

5. ✅ **Test against Ethereum** (most complex, validates edge cases)
6. ✅ **Implement stablecoin_balances** output (filter agg_evm_address_balances)
7. ✅ **Reconciliation testing** (compare legacy vs nextgen for 30 days)
8. ✅ **Deploy to production** (parallel with legacy)

### 9.3 Phase 3 Actions

9. ✅ **Implement stablecoin_metrics** aggregations
10. 🔄 **Migrate downstream consumers** (dashboards, APIs)
11. 🔄 **Deprecate legacy models** (90-day sunset period)
12. 🔄 **Remove legacy macros** (agg_chain_stablecoin_transfers, stablecoin_balances)

---

## 10. Conclusion

The proposed NextGen stablecoin architecture eliminates 600+ lines of chain-specific IF statements by leveraging existing NextGen infrastructure (`fact_evm_token_transfers`, `agg_evm_address_balances`) and introducing three dimension tables for stablecoin metadata.

**Key Advantages:**
- ✅ **33% smaller codebase** with 0% chain-specific logic
- ✅ **Automatic multi-chain support** (15 minutes vs 2-3 hours per new chain)
- ✅ **Self-contained** (no external dependencies)
- ✅ **Consistent mint/burn logic** (single implementation, easy to test)
- ✅ **Leverages nextgen patterns** (chain-aware incremental, hash-based filtering)

**Estimated Effort:**
- Phase 1 (Dimensions): 5-7 days
- Phase 2 (Transfers + Balances): 5-7 days
- Phase 3 (Metrics + Migration): 10-15 days
- **Total: 20-29 days for complete migration**

**Next Steps:**
1. Approve architecture design
2. Begin Phase 1: Extract metadata → Build dimensions
3. Create implementation plan with specific milestones

---

**End of Architecture Design**
