# Gold Blocks Schema Refactor — Overview

## Session Context

- **Session:** `blocks_schema_refactor_for_macro`
- **Date:** 2026-02-19
- **Branch:** `akhil/nextgen-god-branch` (PR #3079)
- **Scope:** 21 Gold blocks models + 21 Bronze blocks models across all EVM chains
- **Goal:** Adopt `gold_columns('evm', 'blocks')` macro for blocks, completing macro coverage across all 4 fact types (transactions, events, traces already done)
- **Blocker:** Gold blocks models contain chain-specific NULL-padding, hardcoded builder defaults, and computed expressions that prevent direct macro adoption

## Background

The `gold_columns()` macro was adopted for transactions (22 models), events (22 models), and traces (17 models) — totaling 61 Gold models. Blocks (21 models) were deferred because Gold blocks has chain-specific expressions (NULL-padding, builder defaults) that a column-name-only macro cannot handle.

Analysis using the "earn its place" framework (same test applied to `l1_fee`) determined that 17 of 42 block columns are chain/era-specific and NULL or hardcoded for the majority of chains. These should move to `additional_chain_metadata` at Bronze, leaving Gold as a clean passthrough that the macro can handle.

## Phase Docs

| # | Phase | Impact | Effort | Risk | Dependency |
|---|-------|--------|--------|------|------------|
| 01 | Define slim Gold blocks schema | High | Low | Low | None |
| 02 | Refactor Bronze blocks to pack non-universal columns into `additional_chain_metadata` | High | Medium | Medium | Phase 01 |
| 03 | Update Gold blocks to use `gold_columns('evm', 'blocks')` macro | High | Low | Low | Phase 02 |
| 04 | Update unified `fact_evm_blocks` and downstream consumers | Medium | Low | Medium | Phase 03 |

## Dependency Graph

```
Phase 01: Define slim schema (config only, no model changes)
    ↓
Phase 02: Refactor Bronze blocks (21 models — bulk of the work)
    ↓
Phase 03: Update Gold blocks to macro (21 models — mechanical, like tx/events/traces)
    ↓
Phase 04: Update unified layer + downstream (1-2 models)
```

Phases 01 and 02 can be developed together as a single PR. Phase 03 is a clean follow-up. Phase 04 depends on Phase 03 but may be deferred if the unified blocks model needs broader schema alignment (same issue as unified transactions).

## Effort Estimate

| Phase | Models Touched | Complexity | Estimated Effort |
|-------|---------------|------------|-----------------|
| 01 | 1 (gold_schema.sql) | Config edit | Trivial |
| 02 | 21 Bronze blocks models | Mechanical but chain-specific | Medium — each model needs per-chain review of which columns are real vs NULL-padded |
| 03 | 21 Gold blocks models | Mechanical (same as tx/events/traces) | Low — subagent can batch |
| 04 | 1-2 unified models | Schema alignment | Low-Medium |

## Key Decisions Made

These decisions were made during the 2026-02-19 session and are documented in:
- [`l1_fee_gold_schema_analysis.md`](../migration_validation_reports/l1_fee_gold_schema_analysis.md)
- [`unified_evm_architecture_evaluation.md`](../migration_validation_reports/unified_evm_architecture_evaluation.md)

1. **"Earn its place" test:** If a column is NULL/hardcoded for the majority of chains and consumers can't aggregate it meaningfully across the unified table, it doesn't belong as a top-level Gold column. It moves to `additional_chain_metadata` VARIANT.

2. **Bronze owns the packing.** Chain-specific data is packed into `additional_chain_metadata` at Bronze. Gold passes the VARIANT through. Analytics layer unpacks per chain type.

3. **No promoted extractions.** Gold does not destructively extract fields from `additional_chain_metadata` (this was the `l1_fee` anti-pattern).

4. **Config-driven schema.** `macros/config/gold_schema.sql` is the single source of truth for Gold column lists. Per-chain Gold models reference the macro.

### Challenge Round Decisions (2026-02-19)

5. **Unified `consensus` domain.** PoW fields (difficulty, mix_hash, sha3_uncles, uncle_blocks, total_difficulty) and PoS fields (withdrawals, withdrawals_root, parent_beacon_block_root, requests_hash) are grouped under a single `consensus` domain. Both eras relate to the consensus mechanism — semantic grouping by meaning, not by data type or era.

6. **No synthetic builder defaults.** `builder_enrichment` domain only exists for Ethereum (real MEV builder data from `ethereum_builder_tags` seed). All other 20 chains omit the domain entirely — no fake `'Unknown'` / `'Non-Censoring'` / `'Block Proposer'` values.

7. **`requests_hash` only where provider sends it.** Only ETH, BSC, Gnosis have this field from providers. Other 18 chains omit the key. When Prague (EIP-7685) activates, real data flows in automatically.

8. **Monad confirmed.** Monad Bronze + Gold blocks models exist (22 total, not 21).

9. **Domain hierarchy.** EVM-standard domains (`blobs`, `consensus`, `builder_enrichment`) contain fields any EVM chain could have. Chain-specific domains (`sequencer_data`, `c_chain_data`) contain proprietary client extensions. All domains are peers at the top level of the VARIANT.

## Risk Assessment

| Risk | Likelihood | Impact | Mitigation |
|------|-----------|--------|------------|
| Bronze packing breaks existing incremental data | Medium | High | NULL-padded columns moving to VARIANT changes the source_row_hash. Requires `--full-refresh` on Bronze after refactor. Gold inherits new hash automatically. |
| Downstream models reference removed columns | Low | Medium | Unified blocks model (`fact_evm_blocks`) references specific columns. Phase 04 addresses this. No other downstream consumers of per-chain Gold blocks currently. |
| Chain-specific columns lost | None | None | All columns preserved in `additional_chain_metadata` VARIANT — accessible via path extraction. Nothing is deleted, just relocated. |
| Schema.yml drift | Low | Low | Update schema.yml alongside model changes. Include in each phase's checklist. |
