# Kaia-Specific Conditionals in Legacy Macros

This document identifies all Kaia-specific conditionals found in legacy macros. These represent workarounds that should be eliminated in the nextgen implementation by standardizing data early in the pipeline.

## Executive Summary

**Total Kaia-Specific Conditionals Found:** 5 macros (native transfers is standard)

**Impact Level:** 🟡 **Medium** - Most are exclusion lists (Kaia doesn't get certain processing), which means we need to ensure our nextgen implementation handles these cases properly.

**✅ Native Token Transfers:** Completely standard - no conditionals needed for Kaia

**✅ Key Finding: Kaia Follows Standard Data Flow**

Kaia **DOES follow the standard data flow**: `events → decoded_events → token_transfers`

The conditionals exist for:
1. **Business logic** (premint addresses for stablecoins)
2. **Source selection** (using `token_transfers` vs `decoded_events` - both contain same data)
3. **Data quality workarounds** (native transfers exclusion in address credits/debits - but native transfers macro itself is standard)

**There are NO non-standard data flows for Kaia.** All conditionals are either business logic requirements or temporary workarounds that should be fixed in nextgen.

**✅ Native Token Transfers:** The `clean_dune_evm_native_token_transfers` macro has NO Kaia-specific conditionals and is completely standard. Kaia should follow general native processing from legacy, which is fully standardizable.

---

## 1. Address Credits/Debits: Native Transfers Exclusion

### Location
- `macros/address_balances/evm_address_credits.sql` (line 19)
- `macros/address_balances/evm_address_debits.sql` (line 19)

### Conditional
```sql
{% if chain not in ('linea', 'celo', 'sonic', 'codex', 'tron', 'kaia', 'plume', 'sei', 'hyperevm', 'katana', 'plasma', 'avalanche', 'near', 'monad', 'tempo_andantino') %}
    union all
    select ... from {{ref("fact_" ~ chain ~ "_native_token_transfers")}}
{% endif %}
```

### What It Does
- **Excludes Kaia** from including native token transfers in address credits/debits
- Only token transfers (from events) are included
- Native transfers are **skipped** for Kaia

### Why This Exists
Likely because:
1. Kaia's native transfers weren't properly ingested in legacy
2. Or there were data quality issues with native transfers
3. Or the native transfer model didn't exist for Kaia

### NextGen Impact
✅ **Should be fine** - In nextgen, we're ingesting traces and transactions properly, so native transfers should work. However, we need to verify:
- That `fact_kaia_native_token_transfers` (or equivalent) works correctly
- That native transfers are properly identified in traces/transactions
- That the transfer flags (`is_native_transfer_from_tx`, `is_native_transfer_from_trace`) work for Kaia

### Action Required
- Verify native transfers work in nextgen implementation
- Test address credits/debits include native transfers for Kaia
- If issues arise, investigate why Kaia was excluded (may indicate data quality problems)

---

## 2. Stablecoin Transfers: Token Transfers Source (Not Decoded Events)

### Location
- `macros/stablecoins/agg_chain_stablecoin_transfers.sql` (line 290)

### Conditional
```sql
{% elif chain in ("celo", "kaia", "aptos", 'sei', 'katana', 'near') %}
    select
        block_timestamp,
        block_timestamp::date as date,
        block_number,
        event_index as index,
        transaction_hash as tx_hash,
        from_address,
        to_address,
        from_address in ('0x0000000000000000000000000000000000000000', 'system')
            or lower(from_address) in (
                select distinct (lower(premint_address))
                from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
            )
        as is_mint,
        to_address in ('0x0000000000000000000000000000000000000000', 'system')
            or lower(to_address) in (
                select distinct (lower(premint_address))
                from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
            )
        as is_burn,
        ...
    from {{ ref("fact_" ~ chain ~ "_token_transfers") }}
    ...
```

### What It Does
- Uses `fact_kaia_token_transfers` as the source (not `fact_kaia_decoded_events`)
- Uses premint addresses to identify mints/burns (in addition to zero address)
- Different from standard chains that use `decoded_events` directly

### Data Flow Validation

**✅ Kaia DOES Follow Standard Flow:**
1. `fact_kaia_events` → `clean_dune_evm_events("kaia")` → Raw events
2. `fact_kaia_decoded_events` → `decode_artemis_events('kaia')` → References `fact_kaia_events`
3. `fact_kaia_token_transfers` → `token_transfer_events('kaia')` → References `fact_kaia_decoded_events`

**The Difference:**
- **Standard chains (Ethereum, etc.):** `decoded_events` → `stablecoin_transfers` (uses `decoded_log:from`, `decoded_log:to`)
- **Kaia (and celo, aptos, sei, katana, near):** `token_transfers` → `stablecoin_transfers` (uses `from_address`, `to_address`)

### Why This Exists

**Premint Address Logic:**
- Kaia stablecoins have **premint addresses** - addresses that received tokens before public launch
- These premint addresses are NOT the zero address (`0x0000...`)
- Standard mint/burn detection (zero address) doesn't work for Kaia
- Premint addresses represent tokens that were "pre-minted" before the public launch
- Transfers from premint addresses → regular addresses = mints (supply increase)
- Transfers from regular addresses → premint addresses = burns (supply decrease)

**Why Use `token_transfers` Instead of `decoded_events`:**
- `token_transfers` already has normalized `from_address` and `to_address` columns
- Easier to join with premint address table
- `decoded_events` would require extracting addresses from `decoded_log` JSON
- Both sources contain the same data, just different formats

**Note:** This is **NOT a non-standard data flow** - it's a **different source selection** for the same standardized data. The flow is still: events → decoded_events → token_transfers. The stablecoin macro just chooses to use `token_transfers` instead of `decoded_events` for Kaia.

### NextGen Impact
✅ **Should be fine** - In nextgen:
- We'll have both `decoded_events` and `token_transfers` available
- Can use either source (both contain the same data)
- Premint address logic should be maintained (business requirement)
- Can choose to use `decoded_events` if preferred, or continue with `token_transfers`

### Action Required
- Verify premint addresses are still needed for Kaia
- Decide whether to use `decoded_events` or `token_transfers` in nextgen
- Test stablecoin transfer identification logic with premint addresses
- Ensure premint address seed file is migrated to nextgen

---

## 3. Stablecoin Balances: Different Balance Calculation

### Location
- `macros/stablecoins/stablecoin_balances.sql` (line 23)

### Conditional
```sql
{% elif chain in ('celo', 'base', 'sonic', 'tron', 'kaia', 'aptos', 'ripple', 'stellar', 'sei', 'hyperevm', 'katana', 'linea', 'plasma', 'avalanche', 'near', 'monad') %}
    , balance_raw / pow(10, num_decimals) as stablecoin_supply_native
    from {{ ref("fact_"~chain~"_address_balances")}} t1
```

### What It Does
- Uses `fact_kaia_address_balances` (not `fact_kaia_address_balances_by_token`)
- Calculates supply from `balance_raw` divided by decimals
- Different from chains that use `balance_token` directly

### Why This Exists
- Kaia's address balances model structure is different
- Uses raw balances that need decimal adjustment
- Other chains may have pre-adjusted balances

### NextGen Impact
🟡 **Medium** - Need to ensure:
- Address balances model structure matches expected format
- Balance calculations are consistent
- Decimal handling is correct

### Action Required
- Verify address balances model structure
- Ensure balance calculations match legacy logic
- Test stablecoin supply calculations

---

## 4. Stablecoin Metrics: Premint Address Handling

### Location
- `macros/stablecoins/stablecoin_metrics_automatic_labels.sql` (line 31)

### Conditional
```sql
{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near') %}
    , case
        when
            lower(address) in (select lower(premint_address) from {{ref("fact_"~chain~"_stablecoin_premint_addresses")}}) then 0
        else stablecoin_supply
    end as stablecoin_supply
```

### What It Does
- **Excludes premint addresses** from stablecoin supply calculations
- Sets supply to 0 for premint addresses
- Different from other chains that have more complex premint logic

### Why This Exists
- Kaia has premint addresses that shouldn't count toward supply
- Simpler logic than some chains (like Ethereum which has specific address exclusions)

### NextGen Impact
✅ **Should be fine** - This is business logic that should be maintained:
- Premint addresses should still be excluded
- Logic is straightforward and can be replicated

### Action Required
- Ensure premint addresses are identified correctly
- Verify exclusion logic works in nextgen
- Test stablecoin supply calculations exclude premints

---

## 5. Contract Addresses: Dune Traces Source

### Location
- `macros/contracts/distinct_contract_addresses.sql` (line 83)

### Conditional
```sql
{% elif chain in ("mantle", "sonic", "kaia", "katana", "monad") %}
    select min(block_time) as block_timestamp, address_hex as contract_address, min(type) as type
    from zksync_dune.{{ chain }}.traces
    where type in ('create', 'create2')
        and address is not null
    group by contract_address
```

### What It Does
- Uses **Dune traces** directly (not Flipside)
- Queries `zksync_dune.kaia.traces` for CREATE/CREATE2 traces
- Extracts `address_hex` as contract address
- Different from Flipside chains that use `fact_traces` source

### Why This Exists
- Kaia uses Dune as data provider (not Flipside)
- Dune schema uses `address_hex` instead of `to_address`
- Dune uses lowercase `type` values ('create', 'create2') vs uppercase ('CREATE', 'CREATE2')

### NextGen Impact
✅ **Already Handled** - In nextgen:
- We're using Dune as the source (matches legacy)
- We'll have `raw_kaia_traces` that standardizes the schema
- Contract addresses will be extracted from standardized traces
- Type values will be normalized in bronze layer

### Action Required
- Ensure traces ingestion includes CREATE/CREATE2 types
- Verify contract address extraction works
- Test contract discovery logic

---

## 6. Native Token Transfers: Standard Processing (No Kaia-Specific Conditionals)

### Location
- `macros/dune/clean_dune_evm_native_token_transfers.sql`
- `models/staging/kaia/fact_kaia_native_token_transfers.sql`

### Key Finding
✅ **NO Kaia-Specific Conditionals** - The native token transfers macro is completely standard for Kaia.

### Conditional Analysis
The macro has only two conditionals, neither specific to Kaia:
1. **Line 32:** `{% if chain not in ('sonic') %}` - Excludes Sonic, NOT Kaia
2. **Lines 56-57, 61-62:** `{% if '{{chain}}' = 'ethereum' %}` - Ethereum-specific genesis transaction handling

### What This Means
- **Kaia follows standard native token transfer processing**
- Uses `coalesce(fee_payer_hex, from_hex)` for gas fee transfers (standard behavior)
- Processes traces and transactions identically to other chains
- No special handling needed for Kaia

### Legacy Implementation
```sql
-- models/staging/kaia/fact_kaia_native_token_transfers.sql
{{ clean_dune_evm_native_token_transfers("kaia", "kaia") }}
```

This works perfectly with the standard macro - no modifications needed.

### NextGen Impact
✅ **Fully Standardizable** - In nextgen:
- Native token transfers should work identically to other chains
- No special conditionals needed
- Can use standard processing from traces and transactions
- Fee payer logic works as expected

### Action Required
- ✅ **No special action needed** - Native transfers are standard
- Verify traces and transactions are properly ingested
- Test that native transfers are correctly identified
- Ensure fee payer logic works (should be standard)

---

## Models with Kaia-Specific Logic

### Direct Dune Source References

These models query Dune directly (not through macros):

1. **`fact_kaia_fees.sql`**
   - Queries `{{ source("KAIA_DUNE", "transactions") }}` directly
   - Hardcodes base fee: `25000000000` (25 Gwei)
   - **Issue:** Hardcoded base fee may not be accurate for all blocks
   - **NextGen:** Should use `base_fee_per_gas` from blocks/transactions

2. **`fact_kaia_supply_data.sql`**
   - Queries `{{ source("KAIA_DUNE", "blocks") }}` directly
   - Hardcodes emission rate: `9.6` KLAY per block
   - Hardcodes initial supply: `5856641747`
   - **Issue:** Hardcoded constants may need updating
   - **NextGen:** Should be configurable or sourced from chain metadata

3. **`fact_kaia_foundation_balance.sql`**
   - Queries `{{ source("KAIA_DUNE", "traces") }}` directly
   - Hardcodes foundation addresses:
     - `0xdd413c62b3882c4ea8398cb23714743d88fcead8`
     - `0x587e624a5e8d8b6064643eab18734245a9defcde`
   - Hardcodes emission rate: `4.8` KLAY per block
   - Hardcodes initial balance: `489879433`
   - **Issue:** Hardcoded addresses and constants
   - **NextGen:** Should be in seed/config files

4. **`fact_kaia_stablecoin_contracts.sql`**
   - Hardcoded contract addresses in VALUES clause
   - **Issue:** Not maintainable, should be in seed file
   - **NextGen:** Should migrate to contracts dimension seed

---

## Key Finding: Kaia Follows Standard Data Flow

**✅ IMPORTANT:** Kaia DOES follow the standard data flow pattern:

```
events → decoded_events → token_transfers
```

**Validation:**
1. `fact_kaia_events.sql` → Uses `clean_dune_evm_events("kaia")` → Creates raw events
2. `fact_kaia_decoded_events.sql` → Uses `decode_artemis_events('kaia')` → References `fact_kaia_events` (line 16)
3. `fact_kaia_token_transfers.sql` → Uses `token_transfer_events('kaia')` → References `fact_kaia_decoded_events` (line 22)

**The "Difference" in Stablecoin Transfers:**
- **Standard chains:** Use `decoded_events` directly in stablecoin macro (extracts from `decoded_log` JSON)
- **Kaia (and celo, aptos, sei, katana, near):** Use `token_transfers` in stablecoin macro (uses normalized `from_address`/`to_address`)
- **Both sources contain the same data** - just different formats
- **This is NOT a non-standard flow** - it's a different source selection within the same standardized pipeline

**Why Premint Logic Exists:**
- Kaia stablecoins have premint addresses (tokens distributed before public launch)
- These are NOT the zero address, so standard mint/burn detection doesn't work
- Premint addresses are business logic, not a data flow issue
- Ethereum also uses premint addresses (see `fact_ethereum_stablecoin_premint_addresses.sql`)

**Conclusion:** Kaia's data flow is **standardized**. The conditionals exist for **business logic reasons** (premint addresses) and **source selection preferences** (token_transfers vs decoded_events), not because of non-standardized data processing.

---

## Summary of Issues

### Critical Issues (Must Address)

1. **Hardcoded Constants in Business Logic Models**
   - `fact_kaia_fees.sql`: Hardcoded base fee `25000000000`
   - `fact_kaia_supply_data.sql`: Hardcoded emission rate `9.6`, initial supply `5856641747`
   - `fact_kaia_foundation_balance.sql`: Hardcoded addresses, emission rate `4.8`, initial balance `489879433`
   - **Impact:** Not maintainable, may become inaccurate over time
   - **Solution:** Move to seed files or `dim_chains` metadata

2. **Direct Dune Source Queries**
   - Multiple models query `{{ source("KAIA_DUNE", ...) }}` directly
   - Bypasses RAW → BRONZE → SILVER → GOLD pipeline
   - **Impact:** No standardization, no row hashing, no change detection
   - **Solution:** Route all queries through standardized pipeline

3. **Hardcoded Stablecoin Contracts**
   - `fact_kaia_stablecoin_contracts.sql`: Hardcoded VALUES clause
   - **Impact:** Not maintainable, requires code changes to add contracts
   - **Solution:** Move to contracts dimension seed file

### Medium Issues (Should Verify)

4. **Native Transfers Exclusion in Address Credits/Debits**
   - Kaia excluded from native transfers in address credits/debits macros
   - **Note:** Native token transfers macro itself is completely standard (no conditionals)
   - **Impact:** Address credits/debits don't include native transfers for Kaia
   - **Solution:** Remove exclusion in nextgen, verify native transfers work correctly

5. **Stablecoin Transfer Source Selection**
   - Uses `token_transfers` instead of `decoded_events` (but both are available)
   - **Impact:** None - both sources contain same data, just different formats
   - **Solution:** Can use either source in nextgen, maintain premint address logic

### Low Issues (Already Handled)

6. **Schema Differences**
   - Dune uses `address_hex`, lowercase `type`, etc.
   - **Impact:** Already handled in nextgen standardization
   - **Solution:** None needed - RAW/BRONZE layers handle this

---

## Key Findings

### 1. Native Transfers Exclusion
**Impact:** 🟡 Medium  
**Issue:** Kaia is excluded from native transfers in address credits/debits  
**Reason:** Likely data quality or missing model  
**Action:** Verify native transfers work in nextgen

### 2. Hardcoded Constants
**Impact:** 🔴 High  
**Issue:** Multiple hardcoded values (base fee, emission rates, addresses, supplies)  
**Reason:** Quick fixes instead of proper configuration  
**Action:** Move to seed files or chain metadata

### 3. Direct Dune Queries
**Impact:** 🟡 Medium  
**Issue:** Some models query Dune directly instead of using standardized models  
**Reason:** Legacy shortcuts  
**Action:** Route through RAW → BRONZE → SILVER → GOLD pipeline

### 4. Schema Differences
**Impact:** 🟢 Low  
**Issue:** Dune uses different column names (`address_hex` vs `to_address`, lowercase `type`)  
**Reason:** Different provider schema  
**Action:** Already handled in nextgen (standardized in RAW/BRONZE)

---

## Recommendations for NextGen Implementation

### 1. Verify Native Transfers
- ✅ **Native transfers macro is standard** - no special handling needed
- Test that native transfers are properly identified in traces/transactions
- Ensure transfer flags work correctly
- **Remove exclusion** in address credits/debits macros (Kaia was excluded in legacy)
- Verify address credits/debits include native transfers for Kaia

### 2. Move Hardcoded Values to Configuration
- Base fee: Use `base_fee_per_gas` from blocks (not hardcoded `25000000000`)
- Emission rates: Add to `dim_chains` or separate config (`9.6` and `4.8` KLAY per block)
- Foundation addresses: Add to seed file (currently hardcoded in SQL)
- Initial supplies: Add to chain metadata (`5856641747`, `489879433`)

### 3. Standardize All Data Sources
- Route all Dune queries through RAW layer
- No direct source queries in business logic models
- Use standardized column names throughout

### 4. Maintain Premint Address Logic
- **Premint addresses are business logic, not a workaround**
- Kaia stablecoins legitimately have premint addresses
- Migrate `fact_kaia_stablecoin_premint_addresses` to nextgen seed
- Can use either `decoded_events` or `token_transfers` as source (both work)
- Test stablecoin mint/burn identification with premint addresses

### 5. Contract Discovery
- Ensure CREATE/CREATE2 traces are captured
- Verify contract address extraction
- Test contract discovery matches legacy

---

## Migration Checklist

### Pre-Implementation
- [ ] Verify native transfers work in nextgen traces/transactions
- [ ] Document all hardcoded constants that need configuration
- [ ] Identify foundation addresses and add to seed/config
- [ ] Verify base fee is available in blocks data (not hardcoded)

### During Implementation
- [ ] ✅ **Native transfers are standard** - no special conditionals needed
- [ ] **Remove exclusion** in address credits/debits macros (Kaia was excluded in legacy)
- [ ] Test address credits/debits include native transfers for Kaia
- [ ] Decide on stablecoin source: `decoded_events` or `token_transfers` (both work)
- [ ] Migrate premint addresses to nextgen seed file
- [ ] Test premint address mint/burn identification logic
- [ ] Verify contract discovery from traces
- [ ] Test fee payer logic in gas fee transfers (should be standard)

### Post-Implementation
- [ ] Compare native transfer counts with legacy
- [ ] Verify stablecoin metrics match legacy
- [ ] Test contract discovery matches legacy
- [ ] Verify address balances calculations

---

## References

- Legacy Models: `models/staging/kaia/`
- Macros with Conditionals:
  - `macros/address_balances/evm_address_credits.sql`
  - `macros/address_balances/evm_address_debits.sql`
  - `macros/stablecoins/agg_chain_stablecoin_transfers.sql`
  - `macros/stablecoins/stablecoin_balances.sql`
  - `macros/stablecoins/stablecoin_metrics_automatic_labels.sql`
  - `macros/contracts/distinct_contract_addresses.sql`
  - `macros/dune/clean_dune_evm_native_token_transfers.sql`

---

**Document Version:** 1.0  
**Last Updated:** 2025-01-XX  
**Status:** Ready for Review

