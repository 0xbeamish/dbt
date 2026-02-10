# Phase 2: Create Chain Assignment CTE Macro

**PR Title:** `refactor: extract chain_assignment CTE into reusable macro`
**Risk Level:** Low
**Estimated Effort:** 2-3 hours
**Files Modified:** 46 (1 new macro + 45 bronze models)

## Items Addressed
- TD-05: Chain assignment CTE duplicated across 45 bronze models

## Dependencies
- **Depends on:** Phase 1 (config fixes must be merged first)
- **Blocks:** Phase 3, Phase 4 (they modify the same bronze files)

---

## Current State

Every bronze model in `nextgen_dbt/models/chains/evm/` contains a copy-pasted `chain_assignment` CTE that selects three columns from `gold_chains_metadata` with a hardcoded chain name filter. The CTE is functionally identical across all 45 files. The only difference is the chain name string (e.g., `'ethereum'`, `'kaia'`, `'plasma'`).

There are minor cosmetic variations in comments between files (some include `-- surrogate key of chain and vm_type` on the `artemis_chain_id` line, some do not), and the Optimism genesis models use uppercase SQL keywords with comma-leading style. None of these differences affect the compiled SQL output.

One bronze model -- `bronze_tempo_tip20_transfers.sql` -- does **not** contain this CTE. It has a comment noting "Chain metadata join deferred to later implementation phase." This model is **excluded** from this refactor.

---

## New Macro

### File: `nextgen_dbt/macros/helpers/build_chain_assignment_cte.sql`

```sql
{% macro build_chain_assignment_cte(chain_name) %}
    {#-
        Generate the chain_assignment CTE for bronze models.

        Selects chain metadata (artemis_chain_id, chain, vm_type) from the
        gold_chains_metadata dimension table for a given chain.

        This is the single source of truth for how bronze models obtain
        chain identity. Every bronze model should use this macro instead
        of inlining the CTE.

        Args:
            chain_name: The chain identifier string (e.g., 'ethereum', 'kaia', 'plasma')

        Returns:
            SQL fragment for use as a CTE body (without the CTE name or parentheses)

        Usage:
            chain_assignment as (
                {{ build_chain_assignment_cte('ethereum') }}
            ),

        Compiled output:
            chain_assignment as (
                -- Chain metadata from dimension table (source of truth)
                select
                    artemis_chain_id,
                    chain,
                    vm_type
                from {{ ref("gold_chains_metadata") }}
                where chain = 'ethereum'
                    and is_current = true
            ),
    -#}
    -- Chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = '{{ chain_name }}'
        and is_current = true
{% endmacro %}
```

---

## Changes Per Model

### Before (example: `bronze_ethereum_blocks.sql`):

```sql
chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
),
```

### After (example: `bronze_ethereum_blocks.sql`):

```sql
chain_assignment as (
    {{ build_chain_assignment_cte('ethereum') }}
),
```

### Before (Optimism genesis variant, e.g., `bronze_optimism_genesis_dai_transfers.sql`):

```sql
, chain_assignment AS (
    SELECT
        artemis_chain_id
        , chain
        , vm_type
    FROM {{ ref("gold_chains_metadata") }}
    WHERE chain = 'optimism'
        AND is_current = TRUE
)
```

### After (Optimism genesis variant):

```sql
, chain_assignment AS (
    {{ build_chain_assignment_cte('optimism') }}
)
```

The macro call is style-agnostic. The compiled output will use the macro's formatting (lowercase keywords), which is consistent with the codebase majority. The surrounding CTE structure (comma position, `AS` keyword casing) is preserved in each file since it is outside the macro.

---

## Complete File List

### Abstract (Goldsky) -- 3 files
1. `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_blocks.sql` -- chain: `abstract`
2. `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_events.sql` -- chain: `abstract`
3. `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_transactions.sql` -- chain: `abstract`

### Avalanche (Flipside) -- 4 files
4. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_blocks.sql` -- chain: `avalanche`
5. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_events.sql` -- chain: `avalanche`
6. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_traces.sql` -- chain: `avalanche`
7. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_transactions.sql` -- chain: `avalanche`

### BSC (Flipside) -- 4 files
8. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_blocks.sql` -- chain: `bsc`
9. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_events.sql` -- chain: `bsc`
10. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_traces.sql` -- chain: `bsc`
11. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_transactions.sql` -- chain: `bsc`

### Ethereum (Flipside) -- 5 files
12. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql` -- chain: `ethereum`
13. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_events.sql` -- chain: `ethereum`
14. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_genesis_transactions.sql` -- chain: `ethereum`
15. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_traces.sql` -- chain: `ethereum`
16. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_transactions.sql` -- chain: `ethereum`

### HyperEVM (Goldsky) -- 6 files
17. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_backfill_events.sql` -- chain: `hyperevm`
18. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_blocks.sql` -- chain: `hyperevm`
19. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_events.sql` -- chain: `hyperevm`
20. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_missing_events.sql` -- chain: `hyperevm`
21. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_traces.sql` -- chain: `hyperevm`
22. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_transactions.sql` -- chain: `hyperevm`

### Kaia (Dune) -- 4 files
23. `models/chains/evm/kaia/dune/bronze/bronze_kaia_blocks.sql` -- chain: `kaia`
24. `models/chains/evm/kaia/dune/bronze/bronze_kaia_events.sql` -- chain: `kaia`
25. `models/chains/evm/kaia/dune/bronze/bronze_kaia_traces.sql` -- chain: `kaia`
26. `models/chains/evm/kaia/dune/bronze/bronze_kaia_transactions.sql` -- chain: `kaia`

### Optimism (Flipside) -- 9 files
27. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_blocks.sql` -- chain: `optimism`
28. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_events.sql` -- chain: `optimism`
29. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_dai_transfers.sql` -- chain: `optimism`
30. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_susd_transfers.sql` -- chain: `optimism`
31. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_usdce_transfers.sql` -- chain: `optimism`
32. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_usdt_transfers.sql` -- chain: `optimism`
33. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_traces.sql` -- chain: `optimism`
34. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_transactions.sql` -- chain: `optimism`

### Plasma (Goldsky) -- 4 files
35. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_blocks.sql` -- chain: `plasma`
36. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_events.sql` -- chain: `plasma`
37. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_traces.sql` -- chain: `plasma`
38. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_transactions.sql` -- chain: `plasma`

### Tempo (Goldsky) -- 3 files
39. `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_blocks.sql` -- chain: `tempo`
40. `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_events.sql` -- chain: `tempo`
41. `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_transactions.sql` -- chain: `tempo`

### Worldchain (Goldsky) -- 4 files
42. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_blocks.sql` -- chain: `worldchain`
43. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_events.sql` -- chain: `worldchain`
44. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_traces.sql` -- chain: `worldchain`
45. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_transactions.sql` -- chain: `worldchain`

### Excluded -- 1 file
- `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_tip20_transfers.sql` -- Does **not** contain a `chain_assignment` CTE. Has a comment: "Chain metadata join deferred to later implementation phase." Leave untouched.

---

## Step-by-Step Implementation

1. **Create the macro file.** Write `nextgen_dbt/macros/helpers/build_chain_assignment_cte.sql` with the exact macro code shown above.

2. **Verify the macro compiles in isolation.** Run:
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s bronze_ethereum_blocks
   ```
   Before making any model changes, confirm the project compiles successfully with the new macro file present (unused macros do not cause errors).

3. **Update Ethereum models first (5 files).** Replace the inline `chain_assignment` CTE body with `{{ build_chain_assignment_cte('ethereum') }}` in each of the 5 Ethereum bronze files listed above. Keep the CTE name (`chain_assignment as (`) and closing paren/comma intact.

4. **Compile and diff Ethereum.** For each modified Ethereum model, run:
   ```bash
   dbt compile -s bronze_ethereum_blocks
   dbt compile -s bronze_ethereum_events
   dbt compile -s bronze_ethereum_traces
   dbt compile -s bronze_ethereum_transactions
   dbt compile -s bronze_ethereum_genesis_transactions
   ```
   Open each compiled SQL file in `target/compiled/` and verify the `chain_assignment` CTE appears with `where chain = 'ethereum'` and `and is_current = true`. The compiled output should be functionally identical to the previous version (whitespace and comment differences are acceptable).

5. **Update remaining Flipside chains (13 files).** Apply the same replacement to Avalanche (4 files), BSC (4 files), and Optimism (9 files, including the 4 genesis models).

6. **Compile and spot-check Flipside chains.** Compile at least one model per chain:
   ```bash
   dbt compile -s bronze_avalanche_blocks
   dbt compile -s bronze_bsc_events
   dbt compile -s bronze_optimism_transactions
   dbt compile -s bronze_optimism_genesis_dai_transfers
   ```

7. **Update Dune chain (4 files).** Apply the replacement to all 4 Kaia bronze files.

8. **Compile and spot-check Dune chain.**
   ```bash
   dbt compile -s bronze_kaia_blocks
   ```

9. **Update Goldsky chains (23 files).** Apply the replacement to Abstract (3), HyperEVM (6), Plasma (4), Tempo (3), and Worldchain (4).

10. **Compile and spot-check Goldsky chains.** Compile at least one model per chain:
    ```bash
    dbt compile -s bronze_abstract_blocks
    dbt compile -s bronze_hyperevm_events
    dbt compile -s bronze_hyperevm_backfill_events
    dbt compile -s bronze_hyperevm_missing_events
    dbt compile -s bronze_plasma_traces
    dbt compile -s bronze_tempo_transactions
    dbt compile -s bronze_worldchain_blocks
    ```

11. **Run a full project compile.** Confirm zero compilation errors across the entire project:
    ```bash
    dbt compile
    ```

12. **Open the PR.** Title: `refactor: extract chain_assignment CTE into reusable macro`. Tag it with `tech-debt` and `nextgen-hardening`.

---

## Verification Checklist

- [ ] `dbt compile -s bronze_ethereum_blocks` succeeds and compiled SQL contains `chain_assignment` CTE with `where chain = 'ethereum' and is_current = true`
- [ ] `dbt compile -s bronze_kaia_blocks` succeeds and compiled SQL contains `where chain = 'kaia'`
- [ ] `dbt compile -s bronze_plasma_blocks` succeeds and compiled SQL contains `where chain = 'plasma'`
- [ ] `dbt compile -s bronze_optimism_genesis_dai_transfers` succeeds and compiled SQL contains `where chain = 'optimism'`
- [ ] `dbt compile -s bronze_hyperevm_backfill_events` succeeds and compiled SQL contains `where chain = 'hyperevm'`
- [ ] `dbt compile` (full project) completes with zero errors
- [ ] `grep -rn "chain_assignment as" nextgen_dbt/models/` returns 0 results containing the full inline CTE body (all instances now use the macro call)
- [ ] `grep -rn "build_chain_assignment_cte" nextgen_dbt/models/` returns exactly 45 results (one per modified bronze model)
- [ ] `grep -rn "build_chain_assignment_cte" nextgen_dbt/macros/` returns exactly 1 result (the macro definition)
- [ ] `bronze_tempo_tip20_transfers.sql` is unchanged (no `chain_assignment` CTE, no macro call)
- [ ] The macro file `macros/helpers/build_chain_assignment_cte.sql` exists and contains the docstring
- [ ] No downstream models were modified (silver, gold layers untouched)

---

## What NOT To Do

- Do NOT change the CTE column selection (`artemis_chain_id`, `chain`, `vm_type`) -- downstream models depend on these exact three columns by name.
- Do NOT change the `is_current = true` filter -- this ensures only the active chain metadata row is returned.
- Do NOT change the `from {{ ref("gold_chains_metadata") }}` reference -- this is the canonical dimension table.
- Do NOT rename the CTE from `chain_assignment` -- every bronze model's `SELECT` clause references it by this name.
- Do NOT add the macro to `bronze_tempo_tip20_transfers.sql` -- that model intentionally defers chain metadata to a later phase.
- Do NOT change any SQL outside the `chain_assignment` CTE in any model file -- the scope of this PR is strictly the CTE replacement.
- Do NOT modify the CTE delimiters (the `chain_assignment as (` line and the closing `)` or `),`) -- only replace the SQL body between them.
- Do NOT use `{% call %}` blocks or other advanced Jinja patterns -- a simple `{{ macro_name() }}` call is clearest for the team.
- Do NOT consolidate this PR with Phase 3 (row hash macros) -- keeping them separate minimizes review scope and isolates risk.

---

## Rollback Plan

If the PR causes unexpected issues after merge:

1. **Revert the PR.** The macro file can remain (unused macros are harmless), or be deleted.
2. **No data impact.** This is a pure refactor -- the compiled SQL is identical before and after. No `--full-refresh` is needed. No production data is affected.
3. **No downstream changes.** Silver and gold models are untouched by this PR.
