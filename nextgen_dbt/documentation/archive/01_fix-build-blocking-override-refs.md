# PR 01: Fix Build-Blocking Override Column References -- ✅ COMPLETED

**Risk Level:** HIGH (build failure)
**Estimated Effort:** Small (1-2 hours)
**Files Modified:** 2
**Dependencies:** None
**Blocks:** PR 09 (needs final column list for unified schema.yml)
**Status:** ✅ COMPLETED -- Override columns removed from Gold models and fact_evm_events. Override data now accessed via `additional_chain_metadata:decoded_event_data` VARIANT path in fact_evm_decoded_events (PR #3397).

---

## Context

During Sessions 27-31, override columns (`has_override`, `override_event_type`, `override_decoded_log`) were removed from all chain-level Gold event models. The data was moved to `additional_chain_metadata:decoded_event_data` (a VARIANT column). However, two unified/downstream models were not updated and still reference the removed columns, causing build failures.

The correct pattern is demonstrated in `silver_tempo_events.sql` (lines 89-96), where decoded event data is packed into `additional_chain_metadata:decoded_event_data` as a nested VARIANT object.

---

## Files Modified

1. `nextgen_dbt/models/chains/evm/all/fact_evm_events.sql` — Lines 82-84
2. `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql` — Lines 124-126, 224-226, 229-250

---

## Step-by-Step Implementation

### Step 1: Update `fact_evm_events.sql`

**File:** `nextgen_dbt/models/chains/evm/all/fact_evm_events.sql`

**What to change:** Remove the 3 stale override columns from the SELECT list (lines 82-84). The `additional_chain_metadata` column (already selected at line 55 equivalent in Gold models) carries this data via path notation.

**BEFORE (lines 60-93):**
```sql
select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_events.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    has_override,  -- Boolean flag: true when override_decoded_log is populated
    override_event_type,  -- Type of override (e.g., 'genesis_transfer', 'tip20_transfer')
    override_decoded_log,  -- Pre-computed decoded log (bypasses UDF when has_override is true)
    tx_to_address,  -- Transaction recipient address (for future investigations)
    tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, FORCED_FULL, FULL_REFRESH)
    _dbt_load_type
    -- Note: is_token_transfer flag computed downstream in fact_evm_decoded_events using event_name
    -- This allows for cleaner, more maintainable logic using dimension table event names
from unified_events
```

**AFTER:**
```sql
select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_arbitrum_events.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
    tx_to_address,  -- Transaction recipient address (for future investigations)
    additional_chain_metadata,  -- VARIANT: chain-specific data (e.g., decoded_event_data for Tempo TIP-20)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    chain,  -- Chain name for filtering
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Observability: Track how each row was loaded (NEW_CHAIN, INCREMENTAL, FORCED_FULL, FULL_REFRESH)
    _dbt_load_type
    -- Note: is_token_transfer flag computed downstream in fact_evm_decoded_events using event_name
    -- This allows for cleaner, more maintainable logic using dimension table event names
from unified_events
```

**Changes:**
1. **Removed** lines 82-84 (`has_override`, `override_event_type`, `override_decoded_log`)
2. **Added** `additional_chain_metadata` (VARIANT column already present in all Gold chain models)
3. **Reordered** `tx_from_address` and `tx_to_address` to match Gold chain model order (they come before `additional_chain_metadata` in Gold models)
4. **Updated comment** on line 61: changed `gold_ethereum_events.sql` to `gold_arbitrum_events.sql` (more representative reference)

### Step 2: Update `fact_evm_decoded_events.sql`

**File:** `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`

This file has 8 locations referencing override columns. The refactored logic uses `additional_chain_metadata:decoded_event_data` path notation instead.

#### Change 2a: `events` CTE (lines 124-126)

**BEFORE:**
```sql
        e.has_override,  -- Boolean flag for override presence
        e.override_event_type,  -- Type of override (e.g., 'genesis_transfer')
        e.override_decoded_log,  -- Pre-computed decoded log (bypasses UDF when has_override is true)
```

**AFTER:**
```sql
        -- Override data lives in additional_chain_metadata:decoded_event_data (VARIANT)
        -- NULL for most chains/events; populated for Tempo TIP-20 transfers, Celo epoch rewards, etc.
        e.additional_chain_metadata,
        e.additional_chain_metadata:decoded_event_data IS NOT NULL as has_override,
        e.additional_chain_metadata:decoded_event_data:event_type::varchar as override_event_type,
        e.additional_chain_metadata:decoded_event_data:decoded_log as override_decoded_log,
```

**Why:** Instead of reading 3 top-level columns that no longer exist, we derive the same 3 values from the `additional_chain_metadata` VARIANT using path notation. The downstream logic (`has_override`, IFF branches) continues to work unchanged.

#### Change 2b: `decoded_events` CTE (lines 224-226)

**BEFORE:**
```sql
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
```

**AFTER:**
```sql
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
```

**No change needed here.** These reference the derived columns from the `events` CTE (Change 2a), which now computes them from path notation. The column names are the same.

#### Change 2c: UDF branching logic (lines 229-250)

**No change needed.** The IFF branches reference `e.has_override`, `e.override_decoded_log`, which are computed in the `events` CTE. Since Change 2a preserves the same column names and semantics, lines 229-250 work as-is.

---

## Verification Checklist

1. **Compile both models:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s fact_evm_events
   dbt compile -s fact_evm_decoded_events
   ```
   Expected: Both compile without errors.

2. **Check column alignment:** Open `target/compiled/.../fact_evm_events.sql` and verify:
   - No references to `has_override`, `override_event_type`, `override_decoded_log` as direct columns
   - `additional_chain_metadata` is present in the SELECT list
   - Column order matches Gold chain models (e.g., `gold_arbitrum_events.sql`)

3. **Check decoded events compiled SQL:** Open `target/compiled/.../fact_evm_decoded_events.sql` and verify:
   - `has_override` is computed as `additional_chain_metadata:decoded_event_data IS NOT NULL`
   - `override_decoded_log` reads from `additional_chain_metadata:decoded_event_data:decoded_log`
   - IFF branches still use `has_override` (now a boolean derived column)

4. **Dry run on dev (optional but recommended):**
   ```bash
   dbt run -s fact_evm_events --full-refresh --vars '{"evm_chains_override": ["tempo"]}'
   ```
   Tempo is the only chain with actual `additional_chain_metadata:decoded_event_data` values (TIP-20 transfers). Verify that the VARIANT paths resolve correctly.

5. **Run downstream test:**
   ```bash
   dbt run -s fact_evm_decoded_events --vars '{"evm_chains_override": ["tempo"]}'
   ```
   Verify that Tempo TIP-20 events still get `has_override=true` and `decoded_log` is populated.

---

## What NOT To Do

1. **Do NOT add `additional_chain_metadata` to `merge_exclude_columns`** in `fact_evm_events.sql`. It is NOT part of the unique key and should be updated on merge.

2. **Do NOT remove `has_override` / `override_event_type` / `override_decoded_log` from `fact_evm_decoded_events.sql`'s downstream logic.** These are now *computed columns* derived from the VARIANT, and the downstream IFF branches depend on them. Only the *source* of the data changed (top-level column -> VARIANT path).

3. **Do NOT change the `source_row_hash` computation in `fact_evm_decoded_events.sql`** (lines 247-251). The hash already includes `override_decoded_log` via the IFF expression. Since the derived value is semantically identical, the hash remains stable.

4. **Do NOT modify any chain-level Gold event models.** They are already correct (override columns were removed in Sessions 27-29). This PR only fixes the unified/downstream consumers.

5. **Do NOT touch `silver_tempo_events.sql`.** It is the correct reference implementation. The `additional_chain_metadata:decoded_event_data` structure it produces is what this PR consumes.
