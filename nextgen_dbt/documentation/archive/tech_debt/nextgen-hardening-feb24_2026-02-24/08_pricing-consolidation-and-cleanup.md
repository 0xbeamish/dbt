# Phase 8: Pricing Consolidation and Cleanup

**PR Title:** `refactor: consolidate pricing logic and remove dead code`
**Risk Level:** High
**Estimated Effort:** Large (~10-16 hours)
**Files Modified:** ~15

## Items Addressed

| ID | Issue | Risk | Sub-Phase |
|----|-------|------|-----------|
| TD-12 | Pricing logic divergence (native vs token transfers) | High | 4 |
| TD-17 | Actionable TODO comments (7 locations) | Low-Medium | 3 |
| TD-18 | Commented-out code blocks (2 files) | Low | 1 |
| TD-19 | Disabled silver models undocumented (~65 models) | Low | 2 |

## Dependencies

- **Depends on:** Phase 1 must be complete (chain config fixes needed for pricing validation -- TD-01/TD-02 ensure all chains are properly registered, which affects the `gold_chains_metadata` dimension used in pricing joins)
- **Blocks:** None (final phase)

---

## Sub-Phase 1: Remove Dead Code Blocks (TD-18)

**Risk:** Zero -- removing commented-out code that can be recovered from git history.

### File 1: `models/equities/narratives/all/fact_equities_narratives.sql`

**Lines 145-191:** Remove 47 lines of commented-out LLM summary generation code. This block calls `PC_DBT_DB.PROD.CLAUDE_COMPLETE()` (a hardcoded production UDF reference -- also TD-03) and is wrapped in a `/* ... */` comment block.

**Current state (lines 142-193):**
```sql
    -- Placeholder when LLM generation is disabled
    NULL as summary_blob,

    /*
    -- Uncomment this block to enable LLM summary generation:
    PC_DBT_DB.PROD.CLAUDE_COMPLETE(
        '
## Context
You are extracting investment-relevant signals...
...
    ) as summary_blob,
    */

    chunk_sequence,
```

**Target state:**
```sql
    -- Placeholder when LLM generation is disabled
    -- See git history (commit before this PR) for the CLAUDE_COMPLETE() UDF implementation
    -- if LLM summary generation needs to be re-enabled
    NULL as summary_blob,

    chunk_sequence,
```

### File 2: `models/dimensions/coingecko_token_prices/raw/raw_coingecko_metrics_snapshots.sql`

**Lines 102-137:** Remove 36 lines of commented-out debug/analysis SQL. This is a diagnostic query for investigating duplicates in the CoinGecko JSON data -- useful during development but should not live in the model file permanently.

**Current state (lines 101-137):**
```sql
) = 1

-- -- NOTE: return here to discuss deduplication...
-- -- Query 2: Parse JSON and check for duplicates within each extraction_date
--   ...
--   LIMIT 100;
```

**Target state:**
```sql
) = 1
```

Remove the entire commented block (lines 102-137). The deduplication logic is already implemented in the `qualify` clause above it.

---

## Sub-Phase 2: Add Deprecation Comments to Silver Stubs (TD-19)

**Risk:** Zero -- adding comments to disabled models. No SQL logic changes.

### Scope

Approximately 65 disabled silver models contain the pattern:
```sql
{{ config(enabled=false) }}
select null as deprecated
```

These files are stub placeholders that exist for lineage visibility but have no explanation of why they are disabled or what replaced them.

### Target State

Add a standard deprecation header to each file:

```sql
{# DEPRECATED: Silver layer bypassed -- Bronze feeds Gold directly.
   See documentation/overview/ARCHITECTURE.md for medallion architecture details.
   This stub is retained for dbt lineage visibility and ref() resolution. #}
{{ config(enabled=false) }}
select null as deprecated
```

### File List

The full list of files can be generated with:
```bash
grep -rl "select null as deprecated" nextgen_dbt/models/chains/evm/*/silver/ | sort
```

Based on the audit, the affected files span these chains:

| Chain | Provider | Disabled Silver Models |
|-------|----------|----------------------|
| Ethereum | Flipside | blocks, events, traces |
| Polygon | Flipside | blocks, transactions, events, traces |
| Arbitrum | Flipside | blocks, transactions, events, traces |
| Gnosis | Flipside | blocks, transactions, events, traces |
| BSC | Flipside | blocks, transactions, events, traces |
| Avalanche | Flipside | blocks, transactions, events, traces |
| Optimism | Flipside | blocks, transactions, traces |
| Kaia | Dune | blocks, transactions, events, traces |
| Sei | Dune | blocks, transactions, events, traces |
| Abstract | Goldsky | blocks, transactions |
| Berachain | Goldsky | blocks, transactions |
| Plasma | Goldsky | blocks, transactions |
| Worldchain | Goldsky | blocks, transactions |
| Codex | Goldsky | blocks, transactions |
| Ink | Goldsky | blocks, transactions |
| Unichain | Goldsky | blocks, transactions |
| Story | Goldsky | blocks, transactions |
| Plume | Goldsky | blocks, transactions |
| Tempo | Goldsky | blocks, transactions |
| Linea | Goldsky | blocks |
| HyperEVM | Goldsky | blocks, transactions |
| Soneium | Goldsky | transactions |
| Celo | Goldsky | blocks |

**Estimated total: ~65 files.**

Note: Some silver models on Goldsky chains are NOT disabled (e.g., `silver_<chain>_events`, `silver_<chain>_traces` for chains that need tx_from/tx_to enrichment). Do NOT modify active silver models -- only touch files that contain the `select null as deprecated` pattern.

### Implementation approach

Use a find-and-replace across all matching files. Each file is small (2 lines), so the change is mechanical:

```bash
# Verify which files match (dry run)
grep -rl "select null as deprecated" nextgen_dbt/models/chains/evm/*/*/silver/

# The actual edit is: prepend the Jinja comment before {{ config(enabled=false) }}
```

---

## Sub-Phase 3: Address TODO Comments (TD-17)

**Risk:** Low to Medium per item. Each TODO is independent.

### TODO 1: Event registry orchestration duplication
**File:** `models/registries/int_evm_chain_event_registry.sql:26`
**TODO text:** `TODO: Move to orchestration-level management to eliminate duplication`
**Context:** The model's SELECT logic is duplicated in a post-hook macro (`update_evm_chain_event_registry`). The post-hook handles fast incremental updates after decoded_events runs; the model handles periodic full rebuilds.

**Action:** Convert to tracked issue. This is an architectural decision (orchestration-level management) that exceeds the scope of this PR. Replace the TODO with:
```sql
-- KNOWN DUPLICATION: SELECT logic is duplicated in post-hook macro (update_evm_chain_event_registry).
-- Post-hook handles incremental updates; this model handles periodic full refresh rebuilds.
-- Consolidation requires orchestration-level changes (tracked as future work).
```

### TODO 2: Address balances optimization
**File:** `models/core/evm/agg_evm_address_balances.sql:28`
**TODO text:** `TODO: OPTIMIZATION OPPORTUNITY - Consider calculating directly from fact_evm_transfers`
**Context:** Current pipeline is `fact_evm_transfers -> fact_evm_address_credits/debits (materialized) -> agg_evm_address_balances`. The TODO suggests eliminating the intermediate credits/debits tables.

**Action:** Convert to tracked issue. This is a significant architectural change that affects multiple downstream consumers. Replace the TODO with:
```sql
-- OPTIMIZATION NOTE: Current pipeline materializes credits/debits as intermediate tables.
-- Direct calculation from fact_evm_transfers could eliminate 2 materialized tables.
-- Trade-off: Credits/debits tables may have other consumers. Requires impact analysis.
-- Deferred to a dedicated optimization PR after core EVM models are enabled (TD-07).
```

### TODO 3: Native token contract address dimension
**File:** `models/core/evm/fact_evm_native_transfers.sql:52`
**TODO text:** `TODO/FUTURE: Consider using a dimension table (dim_chain_metadata) that stores native_token_contract_address per (chain, vm_type)`
**Context:** Native token addresses are currently constructed via string concatenation (`chain_id || ':native'`). The TODO suggests centralizing this in a dimension table.

**Action:** Resolve as "already addressed." The `gold_chains_metadata` dimension now contains `native_token_contract_address` and the model already uses it (line 73: `native_token_contract_address`). Update the comment to reflect current state:
```sql
-- 2. NATIVE TOKEN contract_address CONSTRUCTION:
--    - Uses native_token_contract_address from gold_chains_metadata dimension table
--    - Format: 'eip155:<chain_id>:native' (e.g., 'eip155:1:native' for Ethereum)
--    - Centralized in dimension table -- no hardcoded construction needed
```

### TODO 4: Pricing consolidation
**File:** `models/core/evm/fact_evm_native_transfers.sql:226`
**TODO text:** `TODO/FUTURE ENHANCEMENT: This pattern should be consolidated with fact_evm_token_transfers.sql pricing logic`
**Context:** This is the primary item for Sub-Phase 4. The TODO itself will be addressed when the pricing consolidation is implemented.

**Action:** If Sub-Phase 4 is implemented in this PR, remove the TODO. If Sub-Phase 4 is deferred (see discussion below), convert to a more specific tracked reference:
```sql
-- PRICING PATTERN: Uses coingecko_id via dim_chains -> daily_token_prices_by_chain.
-- Token transfers use a different join path (contract_address-based).
-- Consolidation tracked in tech debt plan Phase 8 (TD-12).
```

### TODO 5: CoinGecko hardcoded CASE statement
**File:** `models/dimensions/coingecko_token_contracts/bronze/bronze_chain_contract_addresses_coingecko.sql:46`
**TODO text:** `TODO: Replace hardcoded CASE with dim_chains lookup when available`
**Context:** A CASE statement maps CoinGecko chain names to internal chain names (e.g., `'binance-smart-chain' -> 'bsc'`, `'polygon-pos' -> 'polygon'`). The TODO suggests using a dimension table join instead.

**Action:** Evaluate whether `gold_chains_metadata` now has a `coingecko_chain_name` column that can replace this CASE. If yes, replace:
```sql
-- Before (hardcoded CASE):
case
    when r.chain_raw = 'binance-smart-chain' then 'bsc'
    when r.chain_raw = 'arbitrum-one' then 'arbitrum'
    ...
end as chain,

-- After (dimension join):
coalesce(cm.chain, r.chain_raw) as chain,
...
from {{ ref("raw_chain_contract_addresses_coingecko") }} r
left join {{ ref("gold_chains_metadata") }} cm
    on cm.coingecko_chain_name = r.chain_raw
    and cm.is_current = true
```

If `gold_chains_metadata` does NOT have `coingecko_chain_name`, update the TODO to explain what is needed:
```sql
-- HARDCODED MAPPING: CoinGecko chain names -> internal chain names.
-- Cannot use dim_chains yet: gold_chains_metadata lacks coingecko_chain_name column.
-- To resolve: Add coingecko_chain_name to chains_seed.csv, then replace this CASE with a join.
```

### TODO 6: Chain dimension test fix
**File:** `models/dimensions/chains/gold/tests.yml:30`
**TODO text:** `TODO: Fix expression_is_true test -- expression_is_true doesn't support nested {{ this }} references`
**Context:** A test for `settlement_chain_id` referential integrity is commented out because `dbt_utils.expression_is_true` cannot reference `{{ this }}` in a subquery.

**Action:** Create a custom test macro that handles self-referential validation, or document as a known limitation:
```yaml
      # KNOWN LIMITATION: dbt_utils.expression_is_true cannot reference {{ this }} in subqueries.
      # settlement_chain_id referential integrity is validated manually:
      #   SELECT s.* FROM gold_chains_metadata s
      #   LEFT JOIN gold_chains_metadata p ON p.chain_id_number = s.settlement_chain_id AND p.is_current = true
      #   WHERE s.is_current = true AND s.settlement_chain_id IS NOT NULL AND p.chain_id_number IS NULL;
      # Alternative: Create a custom test macro (test_self_referential_fk) that handles self-joins.
```

### TODO 7: Hash filter NOT EXISTS
**File:** `macros/incremental/build_hash_based_filter.sql:82`
**TODO text:** `TODO: NOT EXISTS would be preferable`
**Context:** The macro uses `NOT IN` for anti-join semantics. `NOT EXISTS` would be cleaner but requires renaming hash column aliases across 214+ models to avoid column resolution ambiguity.

**Action:** Do NOT address in this PR. This is TD-21 (P3 priority) and requires Phase 3 (row hash macros) as a prerequisite. Update the TODO comment to reference the tech debt tracking:
```
        Tracked as TD-21 (P3). Requires Phase 3 (row hash macros) to reduce blast radius
            by standardizing hash column aliases across all models. Deferred until 4-day
            window sizes exceed ~100M rows (currently Ethereum traces peaks at ~59M).
```

---

## Sub-Phase 4: Consolidate Pricing Logic (TD-12)

**Risk:** HIGH -- This sub-phase modifies core business logic that directly affects USD price calculations across all EVM chains.

### Current State

Two core models implement pricing enrichment with divergent patterns:

**`models/core/evm/fact_evm_native_transfers.sql`** (the only pricing file currently in nextgen):
- Uses `gold_chains_metadata` to get `gas_token_coingecko_id`
- Joins to `daily_token_prices_by_chain` on `coingecko_id`
- Pattern: transfers -> dim_chains -> prices via coingecko_id

**`fact_evm_token_transfers`** (not yet in nextgen -- exists in legacy or is planned):
- Joins on `(date, chain, contract_address)` to price tokens by their contract address
- Different join path because tokens are priced by contract_address, not chain-level coingecko_id

### Key Question: Is This Actually Divergence or Intentional Design?

Native tokens and ERC-20 tokens are priced fundamentally differently:
- **Native tokens** (ETH, AVAX, BNB): Priced by the chain's `coingecko_id` (one price per chain per day)
- **ERC-20 tokens** (USDC, WBTC, UNI): Priced by `contract_address` (one price per token per chain per day)

These are different join paths for a valid reason. The "consolidation" may be limited to:
1. Extracting the common CTE pattern (chain metadata lookup) into a shared macro
2. Ensuring both models use the same price table reference (`daily_token_prices_by_chain`)
3. Standardizing the output column names and types

### Approach Options

**Option A: Shared Pricing Macro (Conservative)**
Create a macro `build_pricing_cte(join_type)` that generates the pricing CTE for either native or token pricing:

```sql
-- For native transfers:
{{ build_pricing_cte(join_type='native') }}
-- Generates: JOIN daily_token_prices_by_chain ON coingecko_id = gas_token_coingecko_id

-- For token transfers:
{{ build_pricing_cte(join_type='token') }}
-- Generates: JOIN daily_token_prices_by_chain ON contract_address = token_contract_address AND chain = chain
```

**Option B: Intermediate Pricing Model (Moderate)**
Create a shared intermediate model `int_evm_daily_prices` that unions native and token prices into one table, then both fact models join to it.

**Option C: Defer Until Token Transfers Exists in Nextgen (Safest)**
Since `fact_evm_token_transfers` does not yet exist in nextgen, the divergence risk is theoretical. Defer the consolidation until token transfers is migrated, then ensure the new model uses a consistent pattern.

### Recommendation

**Start with Option C (defer).** The pricing "divergence" described in TD-12 refers to a model that does not yet exist in nextgen. The TODO at line 226 of `fact_evm_native_transfers.sql` is forward-looking guidance for whoever implements `fact_evm_token_transfers`. The safest approach is:

1. Update the TODO comment to be more specific about the target state (done in Sub-Phase 3, TODO 4)
2. When `fact_evm_token_transfers` is migrated to nextgen, implement the shared macro at that time
3. Do NOT refactor `fact_evm_native_transfers` pricing in isolation -- it is working correctly

If the team decides to proceed with Option A or B in this PR, the validation steps below MUST be followed.

### Validation (CRITICAL -- only if Sub-Phase 4 is implemented)

If pricing logic is changed, perform these validations BEFORE merging:

1. **Pre-refactor baseline:**
   ```sql
   -- Capture baseline for top 5 chains by volume
   SELECT
       chain,
       block_date,
       COUNT(*) as row_count,
       SUM(amount_usd) as total_usd,
       AVG(price_usd) as avg_price
   FROM PC_DBT_DB.PROD.FACT_EVM_NATIVE_TRANSFERS
   WHERE block_date >= CURRENT_DATE - 30
   GROUP BY chain, block_date
   ORDER BY chain, block_date
   LIMIT 1000;
   ```

2. **Post-refactor comparison:**
   Run the same query against the dev schema after `dbt run` and compare:
   - Row counts match within 0.01% per chain per day
   - `total_usd` matches within 0.1% per chain per day
   - `avg_price` matches within 0.1% per chain per day

3. **Null price analysis:**
   ```sql
   -- Check for new NULL prices introduced by refactoring
   SELECT chain, COUNT(*) as null_price_count
   FROM DEV_<USERNAME>.FACT_EVM_NATIVE_TRANSFERS
   WHERE price_usd IS NULL AND block_date >= CURRENT_DATE - 30
   GROUP BY chain
   ORDER BY null_price_count DESC
   LIMIT 20;
   ```
   Compare against production -- no new NULL prices should be introduced.

---

## Implementation Order

The sub-phases MUST be implemented in this order within the PR:

| Order | Sub-Phase | Risk | Commit Scope |
|-------|-----------|------|-------------|
| 1 | Remove dead code blocks (TD-18) | Zero | 2 files |
| 2 | Add deprecation comments to silver stubs (TD-19) | Zero | ~65 files |
| 3 | Address TODO comments (TD-17) | Low-Medium | 7 files |
| 4 | Consolidate pricing logic (TD-12) | HIGH | 1-3 files (if implemented) |

**Each sub-phase should be a separate commit** for easier review and rollback.

Recommended commit structure:
```
commit 1: "chore: remove commented-out code from narratives and coingecko models"
commit 2: "docs: add deprecation comments to disabled silver model stubs"
commit 3: "chore: resolve or document TODO comments across 7 files"
commit 4: "refactor: consolidate pricing logic" (only if Option A or B is chosen)
```

---

## Complete File List

### Sub-Phase 1 (Dead Code Removal)
| # | File | Action |
|---|------|--------|
| 1 | `models/equities/narratives/all/fact_equities_narratives.sql` | Remove lines 145-191 (commented LLM code) |
| 2 | `models/dimensions/coingecko_token_prices/raw/raw_coingecko_metrics_snapshots.sql` | Remove lines 102-137 (debug query) |

### Sub-Phase 2 (Silver Deprecation Comments)
| # | File Pattern | Action |
|---|-------------|--------|
| 3-67 | `models/chains/evm/*/*/silver/silver_*_{blocks,transactions,events,traces}.sql` | Add deprecation header (~65 files) |

### Sub-Phase 3 (TODO Resolution)
| # | File | TODO | Action |
|---|------|------|--------|
| 68 | `models/registries/int_evm_chain_event_registry.sql` | Orchestration duplication | Convert to documented note |
| 69 | `models/core/evm/agg_evm_address_balances.sql` | Optimization opportunity | Convert to documented note |
| 70 | `models/core/evm/fact_evm_native_transfers.sql:52` | Native token address dim | Resolve as already addressed |
| 71 | `models/core/evm/fact_evm_native_transfers.sql:226` | Pricing consolidation | Update reference or resolve via Sub-Phase 4 |
| 72 | `models/dimensions/coingecko_token_contracts/bronze/bronze_chain_contract_addresses_coingecko.sql` | Hardcoded CASE | Replace with dim join or document blockers |
| 73 | `models/dimensions/chains/gold/tests.yml` | expression_is_true fix | Document limitation + manual validation query |
| 74 | `macros/incremental/build_hash_based_filter.sql` | NOT EXISTS | Update tracking reference (deferred to TD-21/Phase 3) |

### Sub-Phase 4 (Pricing Consolidation -- if implemented)
| # | File | Action |
|---|------|--------|
| 75 | `macros/pricing/build_pricing_cte.sql` | New macro (if Option A) |
| 76 | `models/core/evm/fact_evm_native_transfers.sql` | Refactor pricing CTE to use macro |

---

## Verification Checklist

### Sub-Phase 1 (Dead Code)
- [ ] `dbt compile -s fact_equities_narratives` succeeds
- [ ] `dbt compile -s raw_coingecko_metrics_snapshots` succeeds
- [ ] No functional SQL was removed (only comments and commented-out code)
- [ ] `summary_blob` column still returns NULL (placeholder behavior unchanged)

### Sub-Phase 2 (Silver Comments)
- [ ] `dbt compile` succeeds for full project (comments do not break Jinja parsing)
- [ ] All modified files still have `config(enabled=false)` -- no accidental re-enabling
- [ ] Only files with `select null as deprecated` were modified
- [ ] Active silver models (events/traces with real SQL) were NOT modified

### Sub-Phase 3 (TODOs)
- [ ] `dbt compile` succeeds for all 7 modified files
- [ ] No TODO comments remain in modified files (either resolved or converted to documented notes)
- [ ] If CoinGecko CASE was replaced with dim join: verify the chain name mapping produces identical results
- [ ] `dbt test -s gold_chains_metadata` passes (if tests.yml was modified)

### Sub-Phase 4 (Pricing -- if implemented)
- [ ] `dbt run -s fact_evm_native_transfers` succeeds in dev
- [ ] Row counts match production within 0.01% for all chains
- [ ] Aggregate USD amounts match production within 0.1% for top 5 chains
- [ ] No new NULL `price_usd` values introduced
- [ ] `dbt test -s fact_evm_native_transfers` passes

---

## What NOT To Do

- **Do NOT consolidate pricing and remove dead code in the same commit.** Separate concerns for easier review and rollback. Dead code removal is zero-risk; pricing changes are high-risk.
- **Do NOT change the pricing join logic for token transfers** if it works differently for a valid reason. Native tokens and ERC-20 tokens fundamentally use different pricing keys (`coingecko_id` vs `contract_address`). The "divergence" may be intentional design, not technical debt.
- **Do NOT delete disabled silver models.** They serve as lineage markers even when disabled. The `ref()` graph needs these stubs for `dbt ls` and `dbt docs` to render correctly.
- **Do NOT remove TODO comments without either fixing the issue or documenting why it is deferred.** Bare removal hides tech debt instead of addressing it.
- **Do NOT attempt TD-21 (NOT IN to NOT EXISTS) in this PR.** It requires Phase 3 (row hash macros) as a prerequisite and is deferred to P3 priority. The current `NOT IN` approach works correctly with the `IS NOT NULL` guard.
- **Do NOT enable the disabled silver models** while adding deprecation comments. The `config(enabled=false)` must remain.
- **Do NOT modify the `compare_to_legacy` test macro** or any test YAML in this phase. Test changes belong to Phase 7.
- **Do NOT run pricing validation queries without a LIMIT clause.** The native transfers table is very large -- always constrain by `block_date` range and use `LIMIT`.

---

## Risk Assessment

| Sub-Phase | Risk | Blast Radius | Rollback Complexity |
|-----------|------|-------------|-------------------|
| 1 (Dead Code) | Zero | 2 files, no logic change | Trivial (git revert) |
| 2 (Silver Comments) | Zero | ~65 files, comments only | Trivial (git revert) |
| 3 (TODOs) | Low-Medium | 7 files, mostly comments; CoinGecko CASE change is the riskiest | Low (single commit revert) |
| 4 (Pricing) | HIGH | Core business logic, affects all chain USD calculations | Medium (requires re-run of affected models) |

**Overall PR risk is dominated by Sub-Phase 4.** If Sub-Phase 4 is deferred (recommended), the PR risk drops to Low.

---

## Ordering Notes

This is the final phase in the remediation plan. It should run AFTER Phase 1 (chain config fixes) is complete because:
1. Pricing validation requires all chains to be properly registered in `dbt_project.yml` and `gold_chains_metadata`
2. The CoinGecko hardcoded CASE resolution (TODO 5) depends on `gold_chains_metadata` having correct chain data

Sub-Phases 1-3 can be merged independently even if Sub-Phase 4 is deferred. Consider splitting into two PRs if Sub-Phase 4 is implemented:
- PR 8a: `chore: remove dead code and document deprecated silver models` (Sub-Phases 1 + 2)
- PR 8b: `refactor: resolve TODO comments and consolidate pricing logic` (Sub-Phases 3 + 4)
