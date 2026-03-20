# Phase 2: Extract chain_assignment CTE into Reusable Macro

**PR Title:** `refactor: extract chain_assignment CTE into reusable macro`
**Risk:** Low | **Effort:** Medium | **Files Modified:** ~82 (1 new macro + ~81 bronze models modified)
**Tech Debt ID:** TD-08

## Dependencies

- **Depends on:** Phase 1 (plume and worldchain must have config entries in `dbt_project.yml` before their bronze models can be compiled)
- **Blocks:** Phase 3 (row hash macro extraction touches the same bronze files)

---

## Current State

Every bronze model in `nextgen_dbt/models/chains/evm/` contains a copy-pasted `chain_assignment` CTE that selects three columns from `gold_chains_metadata` with a hardcoded chain name filter. Across the entire codebase, **99 bronze SQL files** contain this CTE. The CTE is functionally identical in every file -- only the chain name string differs.

The canonical form (used in the majority of files):

```sql
chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
),
```

There are minor cosmetic variations:
- Some files include an inline comment: `vm_type  -- Chain-defined attribute from dimension table`
- Some files include: `artemis_chain_id  -- surrogate key of chain and vm_type`
- The Optimism genesis models use uppercase SQL keywords with comma-leading style (`SELECT`, `FROM`, `WHERE`, `AND`, `TRUE`)
- Some files omit the leading comment `-- Get chain metadata from dimension table (source of truth)`

None of these differences affect the compiled SQL output or the downstream column contract.

### Excluded Files

The following bronze files do **not** contain a `chain_assignment` CTE and are excluded from this refactor:

- `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_tip20_transfers.sql` -- Has a comment: "Chain metadata join deferred to later implementation phase." This is intentional; leave untouched.

---

## New Macro

### File: `nextgen_dbt/macros/helpers/build_chain_assignment_cte.sql`

```sql
{% macro build_chain_assignment_cte(chain_name) %}
    {#-
        Generate the chain_assignment CTE body for bronze models.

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
                from <gold_chains_metadata ref>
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

### Before (standard form, e.g., `bronze_ethereum_blocks.sql`):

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

### After (standard form):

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

The macro call is style-agnostic. The compiled output uses the macro's formatting (lowercase keywords), which is consistent with the codebase majority. The surrounding CTE structure (comma position, `AS` keyword casing, trailing comma or not) is preserved in each file since it is outside the macro.

---

## Complete File List

99 bronze files contain the `chain_assignment` CTE. Grouped by chain and provider:

### Abstract (Goldsky) -- 3 files
1. `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_blocks.sql` -- chain: `abstract`
2. `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_events.sql` -- chain: `abstract`
3. `models/chains/evm/abstract/goldsky/bronze/bronze_abstract_transactions.sql` -- chain: `abstract`

### Arbitrum (Flipside) -- 4 files
4. `models/chains/evm/arbitrum/flipside/bronze/bronze_arbitrum_blocks.sql` -- chain: `arbitrum`
5. `models/chains/evm/arbitrum/flipside/bronze/bronze_arbitrum_events.sql` -- chain: `arbitrum`
6. `models/chains/evm/arbitrum/flipside/bronze/bronze_arbitrum_traces.sql` -- chain: `arbitrum`
7. `models/chains/evm/arbitrum/flipside/bronze/bronze_arbitrum_transactions.sql` -- chain: `arbitrum`

### Avalanche (Flipside) -- 4 files
8. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_blocks.sql` -- chain: `avalanche`
9. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_events.sql` -- chain: `avalanche`
10. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_traces.sql` -- chain: `avalanche`
11. `models/chains/evm/avalanche/flipside/bronze/bronze_avalanche_transactions.sql` -- chain: `avalanche`

### Berachain (Goldsky) -- 3 files
12. `models/chains/evm/berachain/goldsky/bronze/bronze_berachain_blocks.sql` -- chain: `berachain`
13. `models/chains/evm/berachain/goldsky/bronze/bronze_berachain_events.sql` -- chain: `berachain`
14. `models/chains/evm/berachain/goldsky/bronze/bronze_berachain_transactions.sql` -- chain: `berachain`

### BSC (Flipside) -- 4 files
15. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_blocks.sql` -- chain: `bsc`
16. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_events.sql` -- chain: `bsc`
17. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_traces.sql` -- chain: `bsc`
18. `models/chains/evm/bsc/flipside/bronze/bronze_bsc_transactions.sql` -- chain: `bsc`

### Celo (Goldsky) -- 6 files
19. `models/chains/evm/celo/goldsky/bronze/bronze_celo_blocks.sql` -- chain: `celo`
20. `models/chains/evm/celo/goldsky/bronze/bronze_celo_epoch_reward_events.sql` -- chain: `celo`
21. `models/chains/evm/celo/goldsky/bronze/bronze_celo_events.sql` -- chain: `celo`
22. `models/chains/evm/celo/goldsky/bronze/bronze_celo_l1_transactions.sql` -- chain: `celo`
23. `models/chains/evm/celo/goldsky/bronze/bronze_celo_traces.sql` -- chain: `celo`
24. `models/chains/evm/celo/goldsky/bronze/bronze_celo_transactions.sql` -- chain: `celo`

### Codex (Goldsky) -- 4 files
25. `models/chains/evm/codex/goldsky/bronze/bronze_codex_blocks.sql` -- chain: `codex`
26. `models/chains/evm/codex/goldsky/bronze/bronze_codex_events.sql` -- chain: `codex`
27. `models/chains/evm/codex/goldsky/bronze/bronze_codex_traces.sql` -- chain: `codex`
28. `models/chains/evm/codex/goldsky/bronze/bronze_codex_transactions.sql` -- chain: `codex`

### Ethereum (Flipside) -- 5 files
29. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_blocks.sql` -- chain: `ethereum`
30. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_events.sql` -- chain: `ethereum`
31. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_genesis_transactions.sql` -- chain: `ethereum`
32. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_traces.sql` -- chain: `ethereum`
33. `models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_transactions.sql` -- chain: `ethereum`

### Gnosis (Flipside) -- 4 files
34. `models/chains/evm/gnosis/flipside/bronze/bronze_gnosis_blocks.sql` -- chain: `gnosis`
35. `models/chains/evm/gnosis/flipside/bronze/bronze_gnosis_events.sql` -- chain: `gnosis`
36. `models/chains/evm/gnosis/flipside/bronze/bronze_gnosis_traces.sql` -- chain: `gnosis`
37. `models/chains/evm/gnosis/flipside/bronze/bronze_gnosis_transactions.sql` -- chain: `gnosis`

### HyperEVM (Goldsky) -- 6 files
38. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_backfill_events.sql` -- chain: `hyperevm`
39. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_blocks.sql` -- chain: `hyperevm`
40. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_events.sql` -- chain: `hyperevm`
41. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_missing_events.sql` -- chain: `hyperevm`
42. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_traces.sql` -- chain: `hyperevm`
43. `models/chains/evm/hyperevm/goldsky/bronze/bronze_hyperevm_transactions.sql` -- chain: `hyperevm`

### Ink (Goldsky) -- 4 files
44. `models/chains/evm/ink/goldsky/bronze/bronze_ink_blocks.sql` -- chain: `ink`
45. `models/chains/evm/ink/goldsky/bronze/bronze_ink_events.sql` -- chain: `ink`
46. `models/chains/evm/ink/goldsky/bronze/bronze_ink_traces.sql` -- chain: `ink`
47. `models/chains/evm/ink/goldsky/bronze/bronze_ink_transactions.sql` -- chain: `ink`

### Kaia (Dune) -- 4 files
48. `models/chains/evm/kaia/dune/bronze/bronze_kaia_blocks.sql` -- chain: `kaia`
49. `models/chains/evm/kaia/dune/bronze/bronze_kaia_events.sql` -- chain: `kaia`
50. `models/chains/evm/kaia/dune/bronze/bronze_kaia_traces.sql` -- chain: `kaia`
51. `models/chains/evm/kaia/dune/bronze/bronze_kaia_transactions.sql` -- chain: `kaia`

### Linea (Goldsky) -- 5 files
52. `models/chains/evm/linea/goldsky/bronze/bronze_linea_blocks.sql` -- chain: `linea`
53. `models/chains/evm/linea/goldsky/bronze/bronze_linea_events.sql` -- chain: `linea`
54. `models/chains/evm/linea/goldsky/bronze/bronze_linea_receipts.sql` -- chain: `linea`
55. `models/chains/evm/linea/goldsky/bronze/bronze_linea_traces.sql` -- chain: `linea`
56. `models/chains/evm/linea/goldsky/bronze/bronze_linea_transactions.sql` -- chain: `linea`

### Monad (Dune) -- 4 files
57. `models/chains/evm/monad/dune/bronze/bronze_monad_blocks.sql` -- chain: `monad`
58. `models/chains/evm/monad/dune/bronze/bronze_monad_events.sql` -- chain: `monad`
59. `models/chains/evm/monad/dune/bronze/bronze_monad_traces.sql` -- chain: `monad`
60. `models/chains/evm/monad/dune/bronze/bronze_monad_transactions.sql` -- chain: `monad`

### Optimism (Flipside) -- 8 files
61. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_blocks.sql` -- chain: `optimism`
62. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_events.sql` -- chain: `optimism`
63. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_dai_transfers.sql` -- chain: `optimism`
64. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_susd_transfers.sql` -- chain: `optimism`
65. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_usdce_transfers.sql` -- chain: `optimism`
66. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_genesis_usdt_transfers.sql` -- chain: `optimism`
67. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_traces.sql` -- chain: `optimism`
68. `models/chains/evm/optimism/flipside/bronze/bronze_optimism_transactions.sql` -- chain: `optimism`

### Plasma (Goldsky) -- 4 files
69. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_blocks.sql` -- chain: `plasma`
70. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_events.sql` -- chain: `plasma`
71. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_traces.sql` -- chain: `plasma`
72. `models/chains/evm/plasma/goldsky/bronze/bronze_plasma_transactions.sql` -- chain: `plasma`

### Plume (Goldsky) -- 3 files
73. `models/chains/evm/plume/goldsky/bronze/bronze_plume_blocks.sql` -- chain: `plume`
74. `models/chains/evm/plume/goldsky/bronze/bronze_plume_events.sql` -- chain: `plume`
75. `models/chains/evm/plume/goldsky/bronze/bronze_plume_transactions.sql` -- chain: `plume`

### Polygon (Flipside) -- 4 files
76. `models/chains/evm/polygon/flipside/bronze/bronze_polygon_blocks.sql` -- chain: `polygon`
77. `models/chains/evm/polygon/flipside/bronze/bronze_polygon_events.sql` -- chain: `polygon`
78. `models/chains/evm/polygon/flipside/bronze/bronze_polygon_traces.sql` -- chain: `polygon`
79. `models/chains/evm/polygon/flipside/bronze/bronze_polygon_transactions.sql` -- chain: `polygon`

### Sei (Dune) -- 4 files
80. `models/chains/evm/sei/dune/bronze/bronze_sei_blocks.sql` -- chain: `sei`
81. `models/chains/evm/sei/dune/bronze/bronze_sei_events.sql` -- chain: `sei`
82. `models/chains/evm/sei/dune/bronze/bronze_sei_traces.sql` -- chain: `sei`
83. `models/chains/evm/sei/dune/bronze/bronze_sei_transactions.sql` -- chain: `sei`

### Soneium (Goldsky) -- 2 files
84. `models/chains/evm/soneium/goldsky/bronze/bronze_soneium_events.sql` -- chain: `soneium`
85. `models/chains/evm/soneium/goldsky/bronze/bronze_soneium_transactions.sql` -- chain: `soneium`

### Story (Goldsky) -- 3 files
86. `models/chains/evm/story/goldsky/bronze/bronze_story_blocks.sql` -- chain: `story`
87. `models/chains/evm/story/goldsky/bronze/bronze_story_events.sql` -- chain: `story`
88. `models/chains/evm/story/goldsky/bronze/bronze_story_transactions.sql` -- chain: `story`

### Tempo (Goldsky) -- 3 files
89. `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_blocks.sql` -- chain: `tempo`
90. `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_events.sql` -- chain: `tempo`
91. `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_transactions.sql` -- chain: `tempo`

### Unichain (Goldsky) -- 4 files
92. `models/chains/evm/unichain/goldsky/bronze/bronze_unichain_blocks.sql` -- chain: `unichain`
93. `models/chains/evm/unichain/goldsky/bronze/bronze_unichain_events.sql` -- chain: `unichain`
94. `models/chains/evm/unichain/goldsky/bronze/bronze_unichain_traces.sql` -- chain: `unichain`
95. `models/chains/evm/unichain/goldsky/bronze/bronze_unichain_transactions.sql` -- chain: `unichain`

### Worldchain (Goldsky) -- 4 files
96. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_blocks.sql` -- chain: `worldchain`
97. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_events.sql` -- chain: `worldchain`
98. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_traces.sql` -- chain: `worldchain`
99. `models/chains/evm/worldchain/goldsky/bronze/bronze_worldchain_transactions.sql` -- chain: `worldchain`

### Excluded -- 1 file
- `models/chains/evm/tempo/goldsky/bronze/bronze_tempo_tip20_transfers.sql` -- Does **not** contain a `chain_assignment` CTE. Has a comment noting chain metadata join is deferred. Leave untouched.

### Summary by Provider

| Provider | Chains | Files |
|----------|--------|-------|
| Flipside | arbitrum, avalanche, bsc, ethereum, gnosis, optimism, polygon | 37 |
| Goldsky | abstract, berachain, celo, codex, hyperevm, ink, linea, plasma, plume, soneium, story, tempo, unichain, worldchain | 49 |
| Dune | kaia, monad, sei | 12 |
| **Total** | **24 chains** | **99 files** (98 modified + 1 excluded) |

**Note:** Berachain and Gnosis are `+enabled: false` in `dbt_project.yml`. Linea is also `+enabled: false`. Their bronze files still contain the CTE and should be updated for consistency. The macro will compile correctly regardless of the enabled flag.

---

## Step-by-Step Implementation

1. **Create the macro file.** Write `nextgen_dbt/macros/helpers/build_chain_assignment_cte.sql` with the exact macro code shown above.

2. **Verify the macro compiles in isolation.** Run:
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s bronze_ethereum_blocks
   ```
   Before making any model changes, confirm the project compiles successfully with the new macro file present (unused macros do not cause errors).

3. **Update Ethereum models first (5 files).** Replace the inline `chain_assignment` CTE body with `{{ build_chain_assignment_cte('ethereum') }}` in each of the 5 Ethereum bronze files. Keep the CTE name (`chain_assignment as (`) and closing paren/comma intact.

4. **Compile and diff Ethereum.** For each modified Ethereum model:
   ```bash
   dbt compile -s bronze_ethereum_blocks
   dbt compile -s bronze_ethereum_events
   dbt compile -s bronze_ethereum_traces
   dbt compile -s bronze_ethereum_transactions
   dbt compile -s bronze_ethereum_genesis_transactions
   ```
   Open each compiled SQL file in `target/compiled/` and verify the `chain_assignment` CTE appears with `where chain = 'ethereum'` and `and is_current = true`. The compiled output should be functionally identical to the previous version (whitespace and comment differences are acceptable).

5. **Update remaining Flipside chains (32 files).** Apply the same replacement to Arbitrum (4), Avalanche (4), BSC (4), Gnosis (4), Optimism (8, including the 4 genesis models), and Polygon (4).

6. **Compile and spot-check Flipside chains:**
   ```bash
   dbt compile -s bronze_arbitrum_blocks
   dbt compile -s bronze_avalanche_events
   dbt compile -s bronze_bsc_traces
   dbt compile -s bronze_optimism_transactions
   dbt compile -s bronze_optimism_genesis_dai_transfers
   dbt compile -s bronze_polygon_events
   ```

7. **Update Dune chains (12 files).** Apply the replacement to Kaia (4), Monad (4), and Sei (4).

8. **Compile and spot-check Dune chains:**
   ```bash
   dbt compile -s bronze_kaia_blocks
   dbt compile -s bronze_monad_events
   dbt compile -s bronze_sei_transactions
   ```

9. **Update Goldsky chains (49 files).** Apply the replacement to Abstract (3), Berachain (3), Celo (6), Codex (4), HyperEVM (6), Ink (4), Linea (5), Plasma (4), Plume (3), Soneium (2), Story (3), Tempo (3), Unichain (4), and Worldchain (4).

10. **Compile and spot-check Goldsky chains:**
    ```bash
    dbt compile -s bronze_abstract_blocks
    dbt compile -s bronze_celo_epoch_reward_events
    dbt compile -s bronze_codex_traces
    dbt compile -s bronze_hyperevm_backfill_events
    dbt compile -s bronze_hyperevm_missing_events
    dbt compile -s bronze_ink_events
    dbt compile -s bronze_linea_receipts
    dbt compile -s bronze_plasma_traces
    dbt compile -s bronze_plume_transactions
    dbt compile -s bronze_soneium_events
    dbt compile -s bronze_story_blocks
    dbt compile -s bronze_tempo_transactions
    dbt compile -s bronze_unichain_traces
    dbt compile -s bronze_worldchain_blocks
    ```

11. **Run a full project parse.** Confirm zero errors across the entire project:
    ```bash
    dbt parse
    ```

12. **Open the PR.** Title: `refactor: extract chain_assignment CTE into reusable macro`. Tag it with `tech-debt` and `nextgen-hardening`.

---

## Verification Checklist

- [ ] `dbt compile -s bronze_ethereum_blocks` succeeds; compiled SQL contains `chain_assignment` CTE with `where chain = 'ethereum' and is_current = true`
- [ ] `dbt compile -s bronze_kaia_blocks` succeeds; compiled SQL contains `where chain = 'kaia'`
- [ ] `dbt compile -s bronze_plasma_blocks` succeeds; compiled SQL contains `where chain = 'plasma'`
- [ ] `dbt compile -s bronze_optimism_genesis_dai_transfers` succeeds; compiled SQL contains `where chain = 'optimism'`
- [ ] `dbt compile -s bronze_hyperevm_backfill_events` succeeds; compiled SQL contains `where chain = 'hyperevm'`
- [ ] `dbt compile -s bronze_celo_epoch_reward_events` succeeds; compiled SQL contains `where chain = 'celo'`
- [ ] `dbt compile -s bronze_linea_receipts` succeeds; compiled SQL contains `where chain = 'linea'`
- [ ] `dbt compile -s bronze_soneium_events` succeeds; compiled SQL contains `where chain = 'soneium'`
- [ ] `dbt parse` completes with zero errors
- [ ] `grep -rn "build_chain_assignment_cte" nextgen_dbt/models/` returns exactly 99 results (one per modified bronze model) -- but see note below about excluded files reducing this to 98
- [ ] `grep -rn "build_chain_assignment_cte" nextgen_dbt/macros/` returns exactly 1 result (the macro definition)
- [ ] `bronze_tempo_tip20_transfers.sql` is unchanged (no `chain_assignment` CTE, no macro call)
- [ ] The macro file `macros/helpers/build_chain_assignment_cte.sql` exists and contains the docstring
- [ ] No downstream models were modified (silver, gold layers untouched)
- [ ] No non-bronze files were modified (raw, silver, gold layers untouched)

**Refined count:** 98 bronze files will be modified (99 files have the CTE, minus the 1 excluded `bronze_tempo_tip20_transfers.sql` which does not have the CTE and was already excluded from the 99 count). So the macro call will appear in exactly 99 files -- wait, let me clarify: 99 files have the CTE. `bronze_tempo_tip20_transfers.sql` does NOT have the CTE and is NOT in the 99. All 99 files with the CTE will be modified to use the macro. The `grep` check should return 99 results.

---

## What NOT To Do

- **Don't change the CTE column selection** (`artemis_chain_id`, `chain`, `vm_type`). Downstream models depend on these exact three columns by name.
- **Don't change the `is_current = true` filter.** This ensures only the active chain metadata row is returned.
- **Don't change the `from {{ ref("gold_chains_metadata") }}` reference.** This is the canonical dimension table.
- **Don't rename the CTE from `chain_assignment`.** Every bronze model's `SELECT` clause references it by this name via `CROSS JOIN chain_assignment`.
- **Don't add the macro to `bronze_tempo_tip20_transfers.sql`.** That model intentionally defers chain metadata to a later phase.
- **Don't change any SQL outside the `chain_assignment` CTE in any model file.** The scope of this PR is strictly the CTE replacement.
- **Don't modify the CTE delimiters** (the `chain_assignment as (` line and the closing `)` or `),`). Only replace the SQL body between them.
- **Don't try to derive chain_name automatically from the model name.** Explicit is better than implicit. The chain name string is the contract between the model and the dimension table.
- **Don't use `{% call %}` blocks or other advanced Jinja patterns.** A simple `{{ macro_name() }}` call is clearest for the team.
- **Don't consolidate this PR with Phase 3 (row hash macros).** Keeping them separate minimizes review scope and isolates risk. Reviewers can verify compiled SQL equivalence for this PR alone.
- **Don't change the surrounding CTE style** (comma position, keyword casing) in existing files. The Optimism genesis models use comma-leading uppercase; leave that as-is.

---

## Rollback Plan

If the PR causes unexpected issues after merge:

1. **Revert the PR.** The macro file can remain (unused macros are harmless), or be deleted.
2. **No data impact.** This is a pure refactor -- the compiled SQL is identical before and after. No `--full-refresh` is needed. No production data is affected.
3. **No downstream changes.** Silver and gold models are untouched by this PR.
4. **No schema changes.** The incremental tables retain their existing schema. The merge key, cluster key, and all column names are unchanged.
