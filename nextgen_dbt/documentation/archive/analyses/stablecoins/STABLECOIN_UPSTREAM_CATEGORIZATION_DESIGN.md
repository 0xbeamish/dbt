# Stablecoin Upstream Categorization Design

**Date:** 2026-01-10
**Goal**: Inject premint/bridge categorization upstream to enable generic filtering for stablecoin metrics

---

## TL;DR: The Design

### 1. Categorize at Token Transfer Level
Add flags to `fact_evm_token_transfers` that identify special address interactions

### 2. Calculate All Balances Generically
`agg_evm_address_balances` includes ALL addresses (users, premint, bridges)

### 3. Filter at Query Time
Circulating supply = `SUM(balance) WHERE address NOT IN (premint, bridge)`

---

## Understanding Legacy Supply Logic

### Total Supply vs Circulating Supply

**Total Supply** = All tokens ever minted - All tokens ever burned
```sql
-- From transfers: sum of all mints minus all burns
SELECT
    SUM(CASE WHEN is_mint THEN amount_native ELSE 0 END) -
    SUM(CASE WHEN is_burn THEN amount_native ELSE 0 END) as total_supply
FROM token_transfers
WHERE contract_address = '0x...' -- USDC
```

**Circulating Supply** = Total Supply - Reserve Holdings
```sql
-- From balances: exclude premint/bridge addresses
SELECT SUM(balance_native) as circulating_supply
FROM address_balances
WHERE contract_address = '0x...' -- USDC
  AND address NOT IN (
      SELECT contract_address FROM protocol_contracts
      WHERE contract_type IN ('treasury', 'bridge')
  )
```

### Key Insight: Premint/Bridge Are NOT Mints/Burns

**Premint address** (e.g., Tether Treasury):
- Holds **already minted** tokens in reserve
- Transfer FROM premint → user = **reserve release** (NOT a mint)
- Transfer FROM user → premint = **reserve deposit** (NOT a burn)
- **Balance in premint = tokens not in circulation**

**Bridge address** (e.g., Polygon Bridge):
- Holds tokens that are **bridged to L2**
- Transfer FROM bridge → user = **bridge return** (tokens back from L2)
- Transfer FROM user → bridge = **bridge deposit** (tokens going to L2)
- **Balance in bridge = tokens on other chain**

### What Legacy Does

**In Job 2 (stablecoin_transfers)**:
```sql
-- Ethereum example (line 356 of macro)
is_mint = from_address = '0x00...00'              -- Standard mint
       OR event_name = 'Issue'                     -- USDT Issue event
       OR from_address IN (premint_addresses)      -- ⚠️ WRONG: Release ≠ Mint
       OR from_address IN (bridge_addresses)       -- ⚠️ WRONG: Bridge ≠ Mint
```

**In Job 9 (combined metrics)**:
```sql
-- Exclude premint/bridge from supply calculations
CASE WHEN address IN (premint UNION bridge) THEN 0 ELSE supply END
```

**The Problem**: Legacy conflates "reserve release" with "mint" in transfers, then corrects it by zeroing balances in Job 9. This is confusing!

---

## Proposed Design: Clear Separation

### Principle: Distinguish Between Mint Types

**Three types of "mints"** (supply increases):
1. **True mint**: Tokens created from zero address
2. **Reserve release**: Pre-existing tokens released from treasury
3. **Bridge inflow**: Tokens returning from another chain

**Three types of "burns"** (supply decreases):
1. **True burn**: Tokens destroyed to zero address
2. **Reserve deposit**: Tokens moved into treasury
3. **Bridge outflow**: Tokens moving to another chain

---

## Implementation: Part 1 - Token Transfers

### Add Categorization Columns to `fact_evm_token_transfers`

```sql
-- File: nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql

with token_transfers_base as (
    -- Existing logic...
    select * from fact_evm_decoded_events
    where is_token_transfer = true
),

-- NEW: Classify from_address
from_address_classification as (
    select
        tt.*,
        pc_from.contract_type as from_address_type,
        pc_from.contract_subtype as from_address_subtype,
        -- Check if from_address is a special address for THIS token
        (
            pc_from.contract_address IS NOT NULL
            AND pc_from.parent_contract_address = tt.contract_address
            AND pc_from.contract_type IN ('treasury', 'bridge')
        ) as is_from_reserve_address
    from token_transfers_base tt
    left join {{ ref("gold_protocol_contracts") }} pc_from
        on tt.from_address = pc_from.contract_address
        and tt.artemis_chain_id = pc_from.artemis_chain_id
        and pc_from.is_current = true
),

-- NEW: Classify to_address
address_classification as (
    select
        tt.*,
        pc_to.contract_type as to_address_type,
        pc_to.contract_subtype as to_address_subtype,
        -- Check if to_address is a special address for THIS token
        (
            pc_to.contract_address IS NOT NULL
            AND pc_to.parent_contract_address = tt.contract_address
            AND pc_to.contract_type IN ('treasury', 'bridge')
        ) as is_to_reserve_address
    from from_address_classification tt
    left join {{ ref("gold_protocol_contracts") }} pc_to
        on tt.to_address = pc_to.contract_address
        and tt.artemis_chain_id = pc_to.artemis_chain_id
        and pc_to.is_current = true
)

select
    -- Existing columns...
    *,

    -- ============================================================================
    -- MINT/BURN CLASSIFICATION (ENHANCED)
    -- ============================================================================

    -- Standard mints/burns (already computed)
    is_mint,  -- From zero address OR Issue event
    is_burn,  -- To zero address OR Redeem event

    -- NEW: Reserve releases/deposits
    is_from_reserve_address,  -- Transfer FROM treasury/bridge
    is_to_reserve_address,    -- Transfer TO treasury/bridge

    -- NEW: Detailed classification
    CASE
        WHEN is_mint THEN 'mint'                              -- True mint (from zero)
        WHEN is_from_reserve_address
             AND from_address_type = 'treasury' THEN 'reserve_release'  -- From treasury
        WHEN is_from_reserve_address
             AND from_address_type = 'bridge' THEN 'bridge_inflow'      -- From bridge
        WHEN is_burn THEN 'burn'                              -- True burn (to zero)
        WHEN is_to_reserve_address
             AND to_address_type = 'treasury' THEN 'reserve_deposit'    -- To treasury
        WHEN is_to_reserve_address
             AND to_address_type = 'bridge' THEN 'bridge_outflow'       -- To bridge
        ELSE 'transfer'                                       -- Regular transfer
    END as transfer_classification,

    -- NEW: Supply impact flags (for metrics)
    (is_mint) as is_supply_increase_mint,            -- True mint
    (is_from_reserve_address) as is_supply_increase_release,  -- Reserve release
    (is_burn) as is_supply_decrease_burn,            -- True burn
    (is_to_reserve_address) as is_supply_decrease_deposit,    -- Reserve deposit

    -- NEW: Metadata about special addresses
    from_address_type,      -- 'treasury', 'bridge', 'token', NULL
    from_address_subtype,   -- 'reserve', 'canonical', 'wormhole', etc.
    to_address_type,
    to_address_subtype

from address_classification
```

### What This Gives Us

**6 types of transfers** (via `transfer_classification`):
1. `'mint'` - True mint (from zero address)
2. `'reserve_release'` - Tokens released from treasury reserve
3. `'bridge_inflow'` - Tokens returned from bridge (another chain)
4. `'burn'` - True burn (to zero address)
5. `'reserve_deposit'` - Tokens deposited to treasury reserve
6. `'bridge_outflow'` - Tokens sent to bridge (to another chain)
7. `'transfer'` - Regular user-to-user or user-to-contract transfer

**4 supply impact flags** (for easy aggregation):
- `is_supply_increase_mint` - True mints
- `is_supply_increase_release` - Reserve releases
- `is_supply_decrease_burn` - True burns
- `is_supply_decrease_deposit` - Reserve deposits

---

## Implementation: Part 2 - Address Balances

### Add Address Classification to `agg_evm_address_balances`

```sql
-- File: nextgen_dbt/models/core/evm/agg_evm_address_balances.sql

with balances_base as (
    -- Existing window function logic to calculate balances...
    select
        block_date,
        address,
        contract_address,
        SUM(flow_native) OVER (...) as balance_native,
        SUM(flow_usd) OVER (...) as balance_usd,
        artemis_chain_id,
        vm_type
    from credit_and_debit_and_latest_balances
),

-- NEW: Classify addresses
address_classification as (
    select
        b.*,
        pc.contract_type as address_type,          -- 'treasury', 'bridge', 'token', NULL
        pc.contract_subtype as address_subtype,    -- 'reserve', 'canonical', etc.
        pc.parent_contract_address,                -- Links reserve to its token
        -- Flag if this address is a reserve for THIS specific token
        (
            pc.contract_address IS NOT NULL
            AND pc.parent_contract_address = b.contract_address
            AND pc.contract_type IN ('treasury', 'bridge')
        ) as is_reserve_for_this_token
    from balances_base b
    left join {{ ref("gold_protocol_contracts") }} pc
        on b.address = pc.contract_address
        and b.artemis_chain_id = pc.artemis_chain_id
        and pc.is_current = true
)

select
    -- Existing columns
    block_date,
    address,
    contract_address,
    artemis_chain_id,
    vm_type,

    -- Existing balance columns (total balances)
    balance_native,
    balance_usd,

    -- NEW: Address classification
    address_type,          -- 'treasury', 'bridge', 'token', NULL (user)
    address_subtype,       -- More specific classification
    is_reserve_for_this_token,  -- TRUE if this address is a reserve for this token

    -- NEW: Circulating balance (excludes reserves)
    -- This is the key column for circulating supply calculations
    CASE
        WHEN is_reserve_for_this_token THEN 0
        ELSE balance_native
    END as balance_circulating_native,

    CASE
        WHEN is_reserve_for_this_token THEN 0
        ELSE balance_usd
    END as balance_circulating_usd

from address_classification
```

### Key Design Points

**1. Store BOTH total and circulating balances**:
- `balance_native` - Total balance (includes reserves) for auditing
- `balance_circulating_native` - Excludes reserves (for supply metrics)

**2. Address classification is generic**:
- Works for ALL tokens, not just stablecoins
- `is_reserve_for_this_token` ensures we only exclude reserves for the correct token
- Example: Tether Treasury holds USDT reserves → excluded from USDT supply
- But if Tether Treasury somehow holds USDC → NOT excluded from USDC supply (different token)

**3. Preserve audit trail**:
- Can see reserve balances: `WHERE address_type = 'treasury'`
- Can see circulating balances: Use `balance_circulating_native` column
- Can verify: `SUM(balance_native) = SUM(balance_circulating_native) + SUM(reserve_balances)`

---

## How to Calculate Supply Metrics

### Total Supply (All Mints - All Burns)

**Method 1: From Transfers**
```sql
-- Sum of all mints and burns (true mints/burns only, not reserves)
SELECT
    block_date,
    contract_address,
    SUM(CASE WHEN is_supply_increase_mint THEN amount_native ELSE 0 END) as total_minted,
    SUM(CASE WHEN is_supply_decrease_burn THEN amount_native ELSE 0 END) as total_burned,
    total_minted - total_burned as total_supply
FROM fact_evm_token_transfers
WHERE asset_class = 'stablecoin'  -- Filter from protocol_contracts
GROUP BY 1, 2;
```

**Method 2: From Balances (Should Match Method 1)**
```sql
-- Sum of all address balances (including reserves)
SELECT
    block_date,
    contract_address,
    SUM(balance_native) as total_supply
FROM agg_evm_address_balances
WHERE contract_address IN (
    SELECT contract_address FROM gold_protocol_contracts
    WHERE asset_class = 'stablecoin'
)
GROUP BY 1, 2;
```

### Circulating Supply (Excludes Reserves)

**Simple Query** (Recommended):
```sql
-- Use the circulating_balance column
SELECT
    block_date,
    contract_address,
    SUM(balance_circulating_native) as circulating_supply
FROM agg_evm_address_balances
WHERE contract_address IN (
    SELECT contract_address FROM gold_protocol_contracts
    WHERE asset_class = 'stablecoin'
)
GROUP BY 1, 2;
```

**Explicit Exclusion** (Same result, more explicit):
```sql
-- Exclude reserve addresses explicitly
SELECT
    block_date,
    contract_address,
    SUM(balance_native) as circulating_supply
FROM agg_evm_address_balances
WHERE contract_address IN (
    SELECT contract_address FROM gold_protocol_contracts
    WHERE asset_class = 'stablecoin'
)
  AND is_reserve_for_this_token = FALSE  -- Exclude reserves
GROUP BY 1, 2;
```

### Reserve Holdings

```sql
-- See how much is held in reserves
SELECT
    block_date,
    contract_address,
    address,
    address_type,
    address_subtype,
    balance_native as reserve_balance
FROM agg_evm_address_balances
WHERE contract_address IN (
    SELECT contract_address FROM gold_protocol_contracts
    WHERE asset_class = 'stablecoin'
)
  AND is_reserve_for_this_token = TRUE  -- Only reserves
ORDER BY block_date DESC, balance_native DESC;
```

---

## How Bridges Work in Supply Calculations

### Scenario: USDC on Ethereum vs Polygon

**Ethereum perspective**:
```
User sends 1000 USDC to Polygon Bridge
→ Transfer: user → bridge address (bridge_outflow)
→ Bridge address balance INCREASES by 1000
→ Ethereum circulating supply DECREASES by 1000 (bridge balance excluded)
```

**Polygon perspective**:
```
1000 USDC appears on Polygon (minted on L2)
→ Transfer: 0x000... → user (mint on Polygon)
→ Polygon circulating supply INCREASES by 1000
```

**Total cross-chain supply**:
```sql
-- Aggregate across chains
SELECT
    block_date,
    'USDC' as token,
    SUM(balance_circulating_native) as total_circulating_supply
FROM agg_evm_address_balances
WHERE contract_address IN (
    SELECT contract_address FROM gold_protocol_contracts
    WHERE protocol_code = 'circle' AND token_symbol = 'USDC'
)
GROUP BY 1, 2;

-- Bridge holdings are automatically excluded from circulating supply
-- But bridge balances on source chain = circulating supply on destination chain
```

### Why This Works

**Bridge address on Ethereum**:
- `contract_type = 'bridge'`
- `parent_contract_address = '0xa0b86991...'` (USDC on Ethereum)
- `is_reserve_for_this_token = TRUE`
- `balance_circulating_native = 0` (excluded from Ethereum supply)

**Regular address on Polygon**:
- `address_type = NULL` (regular user)
- `is_reserve_for_this_token = FALSE`
- `balance_circulating_native = balance_native` (counted in Polygon supply)

**Result**: Total cross-chain supply is correct! Bridge holdings on source chain offset by circulating supply on destination.

---

## Example Queries

### 1. USDC Circulating Supply by Chain

```sql
SELECT
    c.chain,
    ab.block_date,
    SUM(ab.balance_circulating_native) as circulating_supply,
    SUM(CASE WHEN ab.is_reserve_for_this_token
        THEN ab.balance_native ELSE 0 END) as reserve_holdings,
    SUM(ab.balance_native) as total_supply
FROM agg_evm_address_balances ab
JOIN gold_protocol_contracts pc
    ON ab.contract_address = pc.contract_address
    AND ab.artemis_chain_id = pc.artemis_chain_id
JOIN gold_chains_metadata c
    ON ab.artemis_chain_id = c.artemis_chain_id
WHERE pc.protocol_code = 'circle'
  AND pc.token_symbol = 'USDC'
  AND ab.block_date = CURRENT_DATE - 1
GROUP BY 1, 2
ORDER BY circulating_supply DESC;
```

### 2. Reserve Movements (Treasury Releases/Deposits)

```sql
SELECT
    block_date,
    contract_address,
    token_symbol,
    transfer_classification,
    SUM(amount_native) as amount,
    COUNT(*) as transfer_count
FROM fact_evm_token_transfers tt
JOIN gold_protocol_contracts pc
    ON tt.contract_address = pc.contract_address
WHERE pc.asset_class = 'stablecoin'
  AND transfer_classification IN ('reserve_release', 'reserve_deposit')
  AND block_date >= CURRENT_DATE - 30
GROUP BY 1, 2, 3, 4
ORDER BY block_date DESC;
```

### 3. Bridge Activity by Chain Pair

```sql
-- See USDC bridge flows
SELECT
    c.chain as source_chain,
    pc_to.destination_chain,
    tt.block_date,
    SUM(tt.amount_native) as bridged_amount,
    COUNT(*) as bridge_transfers
FROM fact_evm_token_transfers tt
JOIN gold_protocol_contracts pc_token
    ON tt.contract_address = pc_token.contract_address
JOIN gold_chains_metadata c
    ON tt.artemis_chain_id = c.artemis_chain_id
-- Join on to_address to get bridge destination
LEFT JOIN gold_protocol_contracts pc_to
    ON tt.to_address = pc_to.contract_address
    AND pc_to.contract_type = 'bridge'
WHERE pc_token.protocol_code = 'circle'
  AND pc_token.token_symbol = 'USDC'
  AND tt.transfer_classification = 'bridge_outflow'
  AND tt.block_date >= CURRENT_DATE - 7
GROUP BY 1, 2, 3
ORDER BY tt.block_date DESC, bridged_amount DESC;
```

### 4. Stablecoin Balances for an Address (Generic Query)

```sql
-- Get all stablecoin balances for address 0xabc...
SELECT
    ab.block_date,
    c.chain,
    pc.token_symbol,
    ab.balance_native,
    ab.balance_usd
FROM agg_evm_address_balances ab
JOIN gold_protocol_contracts pc
    ON ab.contract_address = pc.contract_address
    AND ab.artemis_chain_id = pc.artemis_chain_id
JOIN gold_chains_metadata c
    ON ab.artemis_chain_id = c.artemis_chain_id
WHERE ab.address = '0xabc...'
  AND pc.asset_class = 'stablecoin'  -- Just filter to stablecoins
  AND ab.block_date = CURRENT_DATE - 1
ORDER BY ab.balance_usd DESC;
```

---

## Summary: The Two-Column Approach

### In `agg_evm_address_balances`:

| Column | What It Represents | When to Use |
|--------|-------------------|-------------|
| `balance_native` | **Total balance** (includes reserves) | Auditing, verification, seeing what reserves hold |
| `balance_circulating_native` | **Circulating balance** (excludes reserves) | Supply metrics, market cap calculations |

### Simple Rule:

- **Circulating supply** = `SUM(balance_circulating_native)`
- **Total supply** = `SUM(balance_native)` OR cumulative mints - burns
- **Reserve holdings** = `SUM(balance_native) WHERE is_reserve_for_this_token = TRUE`

### Verification:

```sql
-- These should always balance
SELECT
    contract_address,
    SUM(balance_native) as total,
    SUM(balance_circulating_native) as circulating,
    SUM(CASE WHEN is_reserve_for_this_token THEN balance_native ELSE 0 END) as reserves,
    -- Should equal: total = circulating + reserves
    total - (circulating + reserves) as difference  -- Should be 0
FROM agg_evm_address_balances
WHERE asset_class = 'stablecoin'
GROUP BY 1;
```

---

## Migration Impact

### What Changes in Existing Tables:

**`fact_evm_token_transfers` - NEW COLUMNS**:
- `is_from_reserve_address` (BOOLEAN)
- `is_to_reserve_address` (BOOLEAN)
- `transfer_classification` (VARCHAR)
- `is_supply_increase_mint` (BOOLEAN)
- `is_supply_increase_release` (BOOLEAN)
- `is_supply_decrease_burn` (BOOLEAN)
- `is_supply_decrease_deposit` (BOOLEAN)
- `from_address_type` (VARCHAR)
- `from_address_subtype` (VARCHAR)
- `to_address_type` (VARCHAR)
- `to_address_subtype` (VARCHAR)

**`agg_evm_address_balances` - NEW COLUMNS**:
- `address_type` (VARCHAR)
- `address_subtype` (VARCHAR)
- `is_reserve_for_this_token` (BOOLEAN)
- `balance_circulating_native` (FLOAT)
- `balance_circulating_usd` (FLOAT)

### Backward Compatibility:

- ✅ All existing columns unchanged
- ✅ New columns are additional (not breaking changes)
- ✅ Existing queries continue to work
- ✅ New queries can use enhanced columns

---

## Testing Plan

### Test 1: Verify Reserve Classification

```sql
-- Check that Tether Treasury is classified correctly
SELECT
    tt.transaction_hash,
    tt.from_address,
    tt.to_address,
    tt.amount_native,
    tt.is_mint,
    tt.is_from_reserve_address,
    tt.transfer_classification
FROM fact_evm_token_transfers tt
WHERE tt.contract_address = '0xdac17f958d2ee523a2206206994597c13d831ec7'  -- USDT
  AND (
      tt.from_address = '0x5754284f345afc66a98fbb0a0afe71e0f007b949'  -- Tether Treasury
      OR tt.to_address = '0x5754284f345afc66a98fbb0a0afe71e0f007b949'
  )
LIMIT 100;

-- Expected:
-- is_mint = FALSE (not from zero address)
-- is_from_reserve_address = TRUE (from treasury)
-- transfer_classification = 'reserve_release'
```

### Test 2: Verify Supply Calculations

```sql
-- Compare methods for USDC on Ethereum
WITH method1 as (
    -- From transfers
    SELECT
        SUM(CASE WHEN is_supply_increase_mint THEN amount_native ELSE 0 END) -
        SUM(CASE WHEN is_supply_decrease_burn THEN amount_native ELSE 0 END) as supply
    FROM fact_evm_token_transfers
    WHERE contract_address = '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'  -- USDC
      AND artemis_chain_id = 'eip155:1'
),
method2 as (
    -- From balances (total)
    SELECT SUM(balance_native) as supply
    FROM agg_evm_address_balances
    WHERE contract_address = '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'
      AND artemis_chain_id = 'eip155:1'
      AND block_date = CURRENT_DATE - 1
),
method3 as (
    -- From balances (circulating)
    SELECT SUM(balance_circulating_native) as supply
    FROM agg_evm_address_balances
    WHERE contract_address = '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'
      AND artemis_chain_id = 'eip155:1'
      AND block_date = CURRENT_DATE - 1
)
SELECT
    method1.supply as transfers_supply,
    method2.supply as total_balance_supply,
    method3.supply as circulating_supply,
    method1.supply - method2.supply as diff_1_2,  -- Should be ~0
    method2.supply - method3.supply as reserve_balance  -- Should match reserve holdings
FROM method1, method2, method3;
```

### Test 3: Verify Bridge Exclusion

```sql
-- Check bridge balances are excluded
SELECT
    ab.address,
    ab.address_type,
    ab.is_reserve_for_this_token,
    ab.balance_native,
    ab.balance_circulating_native
FROM agg_evm_address_balances ab
WHERE ab.contract_address = '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'  -- USDC
  AND ab.artemis_chain_id = 'eip155:1'
  AND ab.address_type = 'bridge'
  AND ab.block_date = CURRENT_DATE - 1;

-- Expected:
-- balance_native > 0 (bridge holds tokens)
-- balance_circulating_native = 0 (excluded from circulating supply)
-- is_reserve_for_this_token = TRUE
```

---

## Next Steps

1. **Update `fact_evm_token_transfers`** with classification columns
2. **Update `agg_evm_address_balances`** with address type and circulating balance columns
3. **Test on sample data** (Ethereum USDC/USDT for one day)
4. **Validate supply calculations** match expected values
5. **Document query patterns** for consumers

---

**Last Updated:** 2026-01-10
