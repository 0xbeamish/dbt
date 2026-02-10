# Phase 8: Consolidate Pricing Logic

**PR Title:** `refactor: consolidate pricing join patterns between native and token transfers`
**Risk Level:** High
**Estimated Effort:** 4-6 hours
**Files Modified:** 2-3 models

## Items Addressed
- TD-15: Pricing logic duplicated in native/token transfers with divergent join strategies

## Dependencies
- **Depends on:** Phase 1 (Tempo chain must be configured correctly in `chains_seed.csv`; Tempo uses `usd-coin` as both `coingecko_id` and `gas_token_coingecko_id`, which exercises the L2-style pricing path)
- **Blocks:** Nothing

---

## Current State Analysis

Both `fact_evm_native_transfers.sql` and `fact_evm_enriched_token_transfers.sql` source pricing from the **same upstream table** -- `daily_token_prices_by_chain` -- but they resolve the join key through fundamentally different paths:

### Native Transfers Pricing (`fact_evm_native_transfers.sql`)

**File:** `/Users/chris/Projects/dbt/nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

The pricing resolution follows a two-hop pattern: **transfers -> dim_chains (gas_token_coingecko_id) -> prices (via coingecko_id)**

**Step 1 -- Chain metadata CTE (lines 59-79):**
```sql
chain_metadata as (
    select
        artemis_chain_id,
        legacy_chain_agnostic_id,
        gas_token_coingecko_id as coingecko_id_for_pricing,
        native_token_contract_address,
        gas_token_symbol as native_token_symbol,
        gas_token_decimals as native_token_decimals
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),
```

**Step 2 -- Price lookup CTE (lines 234-252):**
```sql
native_prices as (
    select
        p.date,
        c.artemis_chain_id,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        on p.coingecko_id = c.coingecko_id_for_pricing
    where c.coingecko_id_for_pricing is not null
        and p.date < to_date(sysdate())
),
```

**Step 3 -- Final join (lines 315-318):**
```sql
from pre_filtered_transfers nt
left join native_prices np
    on nt.block_date = np.date
    and nt.artemis_chain_id = np.artemis_chain_id
```

Key characteristics:
- Uses `gas_token_coingecko_id` from `gold_chains_metadata` (the **gas token** identity, critical for L2s)
- Joins to `daily_token_prices_by_chain` on `coingecko_id` (not `contract_address`)
- The `native_prices` CTE fans out to one row per `(date, artemis_chain_id)` -- one price per chain per day
- No `contract_address` in the join at all -- native tokens have synthetic addresses like `eip155:1:native` that do not exist in the pricing table
- Decimals come from `gold_chains_metadata` (`gas_token_decimals`), not from the pricing table
- Symbol comes from `gold_chains_metadata` (`gas_token_symbol`), not from the pricing table
- Has a `fallback_price` COALESCE for genesis transactions (line 290): `coalesce(np.price, nt.fallback_price, 0)`

### Token Transfers Pricing (`fact_evm_enriched_token_transfers.sql`)

**File:** `/Users/chris/Projects/dbt/nextgen_dbt/models/core/evm/fact_evm_enriched_token_transfers.sql`

The pricing resolution follows a different two-hop pattern: **transfers -> dim_chains (coingecko_id) -> prices (via coingecko_id) -> final join on contract_address**

**Step 1 -- Chain metadata CTE (lines 69-76):**
```sql
chain_metadata as (
    select
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),
```

**Step 2 -- Price lookup CTE (lines 78-91):**
```sql
prices as (
    select
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        on p.coingecko_id = c.chain_ecosystem_id
),
```

**Step 3 -- Final join (lines 153-157):**
```sql
from classified_transfers ct
left join prices p
    on ct.block_date = p.date
    and lower(ct.contract_address) = lower(p.contract_address)
    and ct.artemis_chain_id = p.artemis_chain_id
```

Key characteristics:
- Uses `coingecko_id` from `gold_chains_metadata` (the **chain ecosystem** identity)
- Joins to `daily_token_prices_by_chain` on `coingecko_id`, then joins to transfers on `contract_address`
- The `prices` CTE fans out to many rows per `(date, artemis_chain_id)` -- one per token contract
- `contract_address` is the discriminating join key (many tokens per chain)
- Decimals come from the **pricing table** (`p.decimals`), not from chain metadata
- Symbol comes from the **pricing table** (`p.symbol`), not from chain metadata
- No `fallback_price` mechanism -- unpriced tokens get `COALESCE(p.price, 0)` = 0
- Uses `lower()` on `contract_address` comparison (defensive casing)

### Differences

| Aspect | Native Transfers | Token Transfers |
|--------|-----------------|-----------------|
| **File** | `fact_evm_native_transfers.sql` | `fact_evm_enriched_token_transfers.sql` |
| **coingecko_id source** | `gas_token_coingecko_id` (gas token) | `coingecko_id` (chain ecosystem) |
| **dim_chains column alias** | `coingecko_id_for_pricing` | `chain_ecosystem_id` |
| **Price table** | `daily_token_prices_by_chain` | `daily_token_prices_by_chain` |
| **Price table join key** | `p.coingecko_id = c.coingecko_id_for_pricing` | `p.coingecko_id = c.chain_ecosystem_id` |
| **Final join columns** | `(block_date, artemis_chain_id)` | `(block_date, contract_address, artemis_chain_id)` |
| **contract_address in join** | No (native tokens have synthetic addresses) | Yes (token-level granularity) |
| **Decimals source** | `gold_chains_metadata.gas_token_decimals` | `daily_token_prices_by_chain.decimals` |
| **Symbol source** | `gold_chains_metadata.gas_token_symbol` | `daily_token_prices_by_chain.symbol` |
| **Fallback pricing** | Yes (`fallback_price` for genesis txs) | No (defaults to 0) |
| **Date exclusion** | `p.date < to_date(sysdate())` in CTE | None in CTE (applied in final filter) |
| **Null guard** | `coingecko_id_for_pricing is not null` | None |

### Why The Difference Is Intentional (Partially)

The core difference -- `gas_token_coingecko_id` vs `coingecko_id` -- is **intentionally correct for L2 chains**:

- **Native transfers on L2s price gas in ETH.** An Optimism native transfer should be priced using `ethereum` (the gas token), not `optimism` (which has no separate L1 token -- its `coingecko_id` is also `ethereum`). For chains like Abstract, `coingecko_id = 'ethereum'` and `gas_token_coingecko_id = 'ethereum'`, so they happen to match. But the semantic intent is different.

- **Token transfers on L2s price ERC-20 tokens by their chain ecosystem.** A USDC transfer on Optimism should find the USDC contract in the `ethereum` ecosystem prices (since Optimism's `coingecko_id = 'ethereum'`). This is correct.

Currently, for all chains in `chains_seed.csv`, `coingecko_id` equals `gas_token_coingecko_id`. The distinction only matters if a chain is added where these differ (e.g., an L2 with its own governance token as `coingecko_id` but ETH as `gas_token_coingecko_id`).

### What Is Actually Divergent (The Problem)

The TODO at line 226 suggests making token transfers use `coingecko_id` as the primary join key (like native transfers). But this **misdiagnoses the problem**. The actual issues are:

1. **Inconsistent CTE structure** -- Both models build a `chain_metadata` CTE and a `prices` CTE from the same tables, but with different column selections, aliases, and filter logic. This is duplicated boilerplate.

2. **Inconsistent defensive coding** -- Native transfers has `coingecko_id_for_pricing is not null` guard; token transfers does not. Native transfers has `p.date < to_date(sysdate())` in the price CTE; token transfers does not.

3. **The TODO's suggestion is wrong for token transfers** -- Token transfers **must** join on `contract_address` because there are many tokens per chain. You cannot replace `(date, contract_address, artemis_chain_id)` with just `(date, coingecko_id)` -- that would return one price per chain per day instead of one price per token per chain per day. The native model joins on coingecko_id because there is only ONE native token per chain.

---

## Proposed Consolidation

### Option A: Extract a Shared Pricing Macro

Create a dbt macro that encapsulates the `chain_metadata -> daily_token_prices_by_chain` join pattern. Both models call the macro with different parameters.

```sql
-- macro: get_pricing_cte(coingecko_id_column, include_contract_address=false)
-- Returns a CTE with (date, artemis_chain_id, price, [contract_address, decimals, symbol])
```

**Pros:** DRY, single source of truth for the dim_chains -> prices join logic.
**Cons:** Macro-based CTEs are harder to read and debug. The two use cases are different enough (one needs `contract_address`, one does not) that the macro would need conditional logic, reducing clarity.

### Option B: Standardize CTE Structure and Defensive Patterns In-Place

Keep the pricing logic in each model (because native vs token pricing are structurally different), but:
1. Standardize the `chain_metadata` CTE naming and column selection pattern
2. Standardize defensive filters (`is not null`, date exclusion)
3. Add inline comments cross-referencing the other model
4. Update the TODO to document **why** the patterns must remain different

**Pros:** Simple, low-risk, each model stays self-contained and readable.
**Cons:** Still two copies of similar (but not identical) boilerplate.

### Option C: Create a Shared Intermediate Pricing Model

Create a new dbt model `int_evm_chain_prices` that materializes the dim_chains -> daily_token_prices_by_chain join once:

```sql
-- int_evm_chain_prices.sql
-- Keyed by (date, artemis_chain_id, contract_address)
-- Includes: price, decimals, symbol, coingecko_id
-- Both native and token transfer models ref() this instead of daily_token_prices_by_chain
```

Native transfers would join on `(date, artemis_chain_id)` with a filter for native token rows.
Token transfers would join on `(date, artemis_chain_id, contract_address)`.

**Pros:** Single materialized join eliminates the dim_chains lookup in both models. Cleaner lineage.
**Cons:** Adds a new intermediate model to the DAG. Must include both native token rows AND all ERC-20 token rows, which changes the current architecture.

### Recommendation: Option B (Standardize In-Place)

**Option B is the correct choice for this phase** because:

1. **The pricing patterns are structurally different by necessity.** Native transfers have one price per chain (keyed by `gas_token_coingecko_id`). Token transfers have one price per contract per chain (keyed by `contract_address`). These are fundamentally different join cardinalities. Forcing them into a shared abstraction creates false unification.

2. **The risk/reward ratio favors minimal changes.** Both models currently produce correct pricing. The TODO's suggestion to make token transfers use `coingecko_id` as the primary join key would actually **break** token pricing (loss of contract_address granularity). The real value is in standardizing the defensive patterns and documentation.

3. **Option C adds DAG complexity for marginal benefit.** An intermediate model means another incremental table to maintain, another full-refresh to worry about, and more warehouse cost. The current pattern where each model owns its pricing join is simpler operationally.

---

## Changes

### File 1: `fact_evm_native_transfers.sql`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/core/evm/fact_evm_native_transfers.sql`

#### Change 1: Update the TODO comment (lines 226-233)

**Before:**
```sql
-- TODO/FUTURE ENHANCEMENT: This pattern (transfers -> dim_chains -> prices via coingecko_id) should be
--   consolidated with fact_evm_token_transfers.sql pricing logic. The token_transfers model currently
--   joins on (date, chain, contract_address), but should be refactored to use coingecko_id as the primary
--   join key (like this native_transfers model does). This would provide:
--     - More direct relationship (coingecko_id is the natural key for token prices)
--     - Better alignment with pricing data organization
--     - Potentially more performant joins
--     - Consistent pattern across both transfer types
```

**After:**
```sql
-- DESIGN NOTE (TD-15 resolved): Native and token transfer pricing intentionally use different join
--   strategies because the cardinalities differ:
--   - Native transfers: ONE price per chain per day (join via gas_token_coingecko_id from dim_chains)
--   - Token transfers: ONE price per TOKEN per chain per day (join via contract_address)
--   Both models source from daily_token_prices_by_chain but resolve the coingecko_id differently:
--   - Native: gas_token_coingecko_id (prices gas fees in the gas token, e.g., ETH for L2s)
--   - Token: coingecko_id (chain ecosystem identity, to find all tokens on that chain)
--   See also: fact_evm_enriched_token_transfers.sql (Tier 3 pricing)
```

#### Change 2: Add `p.date < to_date(sysdate())` comment clarification (no code change needed)

The native prices CTE already has `p.date < to_date(sysdate())` at line 251. No change needed here -- this is already correct. We will add the same guard to the token transfers model.

### File 2: `fact_evm_enriched_token_transfers.sql`

**Path:** `/Users/chris/Projects/dbt/nextgen_dbt/models/core/evm/fact_evm_enriched_token_transfers.sql`

#### Change 1: Add null guard and date exclusion to the prices CTE (lines 78-91)

**Before:**
```sql
prices as (
    -- Join using the ecosystem ID (not gas token ID)
    select
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        -- Join using the ecosystem ID
        on p.coingecko_id = c.chain_ecosystem_id
),
```

**After:**
```sql
prices as (
    -- Join using the ecosystem ID (not gas token ID)
    -- NOTE: Token pricing uses coingecko_id (chain ecosystem identity) to find all tokens on this chain
    --   This differs from native pricing which uses gas_token_coingecko_id (gas token identity)
    --   See also: fact_evm_native_transfers.sql (native_prices CTE)
    select
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        on p.coingecko_id = c.chain_ecosystem_id
    where c.chain_ecosystem_id is not null  -- Only include chains with valid coingecko_id (mirrors native_prices guard)
        and p.date < to_date(sysdate())  -- Exclude today (incomplete pricing data, mirrors native_prices guard)
),
```

#### Change 2: Add cross-reference to the chain_metadata CTE (lines 69-76)

**Before:**
```sql
chain_metadata as (
    -- L2 ARCHITECTURE: Use Chain Identity ID (coingecko_id) for finding ecosystem tokens
    select
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id  -- Use Chain Identity ID for ecosystem tokens
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),
```

**After:**
```sql
chain_metadata as (
    -- L2 ARCHITECTURE: Use Chain Identity ID (coingecko_id) for finding ecosystem tokens
    -- NOTE: This uses coingecko_id (chain ecosystem), NOT gas_token_coingecko_id (gas token)
    --   For L1s these are the same. For L2s they may differ.
    --   Native transfers use gas_token_coingecko_id instead (see fact_evm_native_transfers.sql)
    select
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id  -- Use Chain Identity ID for ecosystem tokens
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),
```

---

## Validation Strategy

This is a **high-risk change** because any regression in pricing logic will produce incorrect `amount_usd` and `price_usd` values across ALL chains and ALL historical data. The changes above are primarily defensive guards and documentation, but the new `WHERE` clauses in the token transfers prices CTE could theoretically filter out rows that previously matched.

### Pre-Change Baseline Queries

Run these BEFORE making any changes. Save the results.

**Query 1: Token transfers pricing coverage by chain (run in Snowflake):**
```sql
-- Baseline: pricing coverage per chain (token transfers)
SELECT
    artemis_chain_id,
    COUNT(*) as total_rows,
    SUM(CASE WHEN price_usd > 0 THEN 1 ELSE 0 END) as priced_rows,
    ROUND(SUM(CASE WHEN price_usd > 0 THEN 1 ELSE 0 END)::FLOAT / COUNT(*), 4) as priced_pct,
    SUM(amount_usd) as total_usd
FROM CORE.EVM.ENRICHED_TOKEN_TRANSFERS
WHERE block_date >= DATEADD(day, -7, CURRENT_DATE())
    AND block_date < CURRENT_DATE()
GROUP BY artemis_chain_id
ORDER BY total_usd DESC
LIMIT 50;
```

**Query 2: Native transfers pricing coverage by chain (run in Snowflake):**
```sql
-- Baseline: pricing coverage per chain (native transfers)
SELECT
    artemis_chain_id,
    COUNT(*) as total_rows,
    SUM(CASE WHEN price_usd > 0 THEN 1 ELSE 0 END) as priced_rows,
    ROUND(SUM(CASE WHEN price_usd > 0 THEN 1 ELSE 0 END)::FLOAT / COUNT(*), 4) as priced_pct,
    SUM(amount_usd) as total_usd
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE block_date >= DATEADD(day, -7, CURRENT_DATE())
    AND block_date < CURRENT_DATE()
GROUP BY artemis_chain_id
ORDER BY total_usd DESC
LIMIT 50;
```

**Query 3: Row counts per chain (unified transfers):**
```sql
-- Baseline: unified transfers row counts
SELECT
    transfer_type,
    artemis_chain_id,
    COUNT(*) as row_count,
    SUM(amount_usd) as total_usd
FROM CORE.EVM.TRANSFERS
WHERE block_date >= DATEADD(day, -7, CURRENT_DATE())
    AND block_date < CURRENT_DATE()
GROUP BY transfer_type, artemis_chain_id
ORDER BY transfer_type, total_usd DESC
LIMIT 100;
```

### Post-Change Validation Queries

After deploying changes, run the same three queries and compare:

1. **Row counts must be identical** for every `(artemis_chain_id, transfer_type)` combination.
2. **`priced_pct` must be identical or higher** (the new `is not null` guard should not remove any chain that currently has a valid `coingecko_id`).
3. **`total_usd` must match within floating-point tolerance** (< 0.01% difference).

### Spot-Check Specific Known Transfers

Pick 3-5 well-known transactions and verify pricing is unchanged:

```sql
-- Spot-check: Pick a known high-value ETH transfer on Ethereum
SELECT transaction_hash, amount_raw, amount_native, amount_usd, price_usd
FROM CORE.EVM.NATIVE_TRANSFERS
WHERE artemis_chain_id = 'ethereum'
    AND block_date = '2025-01-15'
    AND amount_usd > 100000
LIMIT 5;

-- Spot-check: Pick a known USDC transfer on Optimism
SELECT transaction_hash, contract_address, amount_raw, amount_native, amount_usd, price_usd
FROM CORE.EVM.ENRICHED_TOKEN_TRANSFERS
WHERE artemis_chain_id = 'optimism'
    AND block_date = '2025-01-15'
    AND lower(contract_address) = '0x0b2c639c533813f4aa9d7837caf62653d097ff85'  -- USDC on Optimism
LIMIT 5;
```

### Edge Case: Today's Date Exclusion

The new `p.date < to_date(sysdate())` filter in token transfers could theoretically remove today's prices that were previously included. Verify this does not matter:

```sql
-- Check if any token transfers for today exist in current production
SELECT COUNT(*) as today_rows
FROM CORE.EVM.ENRICHED_TOKEN_TRANSFERS
WHERE block_date = CURRENT_DATE();
-- Expected: 0 or very few (today's data is typically excluded elsewhere)
```

---

## Step-by-Step Implementation

1. **Run baseline validation queries.** Save results to a spreadsheet or text file. These are your ground truth.

2. **Create a feature branch:**
   ```bash
   git checkout -b refactor/consolidate-pricing-logic
   ```

3. **Edit `fact_evm_native_transfers.sql`:**
   - Replace the TODO comment at lines 226-233 with the DESIGN NOTE (see Changes section above).
   - No other code changes in this file.

4. **Edit `fact_evm_enriched_token_transfers.sql`:**
   - Add cross-reference comments to the `chain_metadata` CTE (lines 69-76).
   - Add `where` clause guards to the `prices` CTE (lines 78-91): `c.chain_ecosystem_id is not null` and `p.date < to_date(sysdate())`.

5. **Compile both models to verify no syntax errors:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s fact_evm_native_transfers
   dbt compile -s fact_evm_enriched_token_transfers
   ```

6. **Clone production tables into dev schema for testing:**
   ```bash
   python dbt_scripts/clone_object_into_dev_schema.py fact_evm_enriched_token_transfers fact_evm_native_transfers
   ```

7. **Run both models incrementally in dev (3-day lookback):**
   ```bash
   dbt run -s fact_evm_enriched_token_transfers
   dbt run -s fact_evm_native_transfers
   ```

8. **Run post-change validation queries against dev schema.** Compare row counts and `total_usd` with baseline. They must match.

9. **Run dbt tests:**
   ```bash
   dbt test -s fact_evm_enriched_token_transfers fact_evm_native_transfers
   ```

10. **Open PR, request review, merge.**

11. **After merge -- monitor production build.** Verify the next scheduled production run completes without errors and downstream `fact_evm_transfers` is unaffected.

---

## Verification Checklist

- [ ] Baseline validation queries run and results saved BEFORE any changes
- [ ] TODO comment at line 226 of `fact_evm_native_transfers.sql` replaced with DESIGN NOTE
- [ ] Cross-reference comments added to `fact_evm_enriched_token_transfers.sql` chain_metadata CTE
- [ ] `where c.chain_ecosystem_id is not null` guard added to token transfers prices CTE
- [ ] `and p.date < to_date(sysdate())` guard added to token transfers prices CTE
- [ ] `dbt compile` succeeds for both models with no errors
- [ ] `dbt run` succeeds for both models in dev schema (incremental)
- [ ] Post-change row counts match baseline exactly per `(artemis_chain_id, transfer_type)`
- [ ] Post-change `total_usd` matches baseline within 0.01% tolerance per chain
- [ ] Post-change `priced_pct` is identical or higher (never lower) per chain
- [ ] Spot-check transactions show identical `price_usd` and `amount_usd` values
- [ ] `dbt test` passes for both models
- [ ] No rows exist for `block_date = CURRENT_DATE()` in either model (today exclusion working)
- [ ] PR reviewed by at least one team member familiar with the pricing pipeline

---

## What NOT To Do

- **Do NOT change the join key for token transfers to use `coingecko_id` instead of `contract_address`.** The TODO at line 226 suggests this, but it would collapse all token prices to a single price per chain per day, losing per-token granularity. Token transfers MUST join on `(date, contract_address, artemis_chain_id)`.

- **Do NOT change `gas_token_coingecko_id` to `coingecko_id` in native transfers.** These happen to be equal for all current chains, but the semantic distinction matters. If an L2 is ever added with a separate governance token (where `coingecko_id != gas_token_coingecko_id`), native transfer gas fees must still price in the gas token.

- **Do NOT remove the `fallback_price` COALESCE in native transfers.** The `coalesce(np.price, nt.fallback_price, 0)` pattern at line 290-291 exists specifically for Ethereum genesis transactions (pre-CoinGecko pricing), where `fallback_price = $0.31` is set in the bronze layer. Removing this would zero out genesis transaction pricing.

- **Do NOT add `fallback_price` to token transfers "for consistency."** Token transfers do not have genesis-era edge cases. Adding unused fallback logic would create confusion.

- **Do NOT remove the `lower()` comparison on `contract_address` in the token transfers join** (line 156). Even though addresses should already be lowercased upstream, this is a defensive guard that prevents silent pricing failures if any upstream model regresses on casing.

- **Do NOT deploy without running the baseline AND post-change validation queries.** Pricing regressions are invisible in dbt test output -- the models will build successfully with wrong numbers. Only the validation queries catch silent numerical drift.

- **Do NOT change pricing for any chain that is currently working correctly.** The goal of this phase is to standardize defensive patterns and documentation, not to re-architect the pricing join strategy.
