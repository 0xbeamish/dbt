# Phase 2 — Export script + operator step seed CSV

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4797 (export script), #4801 (operator-step seed CSV + multi-bridge starters)
**Related:** [Phase 1 junction crosswalk schema](2026-05-19-phase1-junction-crosswalk-schema.md), [Phase 3 Option B two-filter anti-join](2026-05-19-phase3-option-b-two-filter-antijoin.md), [MakerDAO USDC PSM intentional-current](2026-05-19-makerdao-usdc-psm-intentional-current.md)

## Decision

Phase 2 backfills the `protocol_contracts_token_relationships` crosswalk seed from the
existing single-value `parent_contract_address` column on `gold_protocol_contracts`, via
a **seed-based** (not runtime-MERGE) migration. Two-PR landing:

1. **#4797 — Export script.** Python script at
   `nextgen_dbt/dbt_scripts/export_protocol_contracts_token_relationships_seed.py`. Reads
   `GOLD.PROTOCOLS_METADATA.protocol_contracts WHERE parent_contract_address IS NOT NULL
   AND contract_type IN ('treasury', 'premint', 'pegkeeper', 'peg_stability_mechanism', 'bridge')
   AND is_current = TRUE`. Maps `contract_type` → `relationship_type` per the v1 vocabulary:

   | Source `contract_type` | Target `relationship_type` |
   |---|---|
   | `treasury` | `token_issuer_held` |
   | `premint` | `token_issuer_held` |
   | `pegkeeper` / `peg_stability_mechanism` | `token_issuer_held` |
   | `bridge` | `token_bridge_lock` |

2. **#4801 — Operator-step CSV + manual starter rows.** Operator runs the script,
   reviews output, commits the generated 61-row CSV alongside 6 manually-authored
   multi-bridge starter rows that the legacy single-value column could not express:

   | Address | Linked token | Relationship | Rationale |
   |---|---|---|---|
   | Polygon Matic Bridge | DAI | `token_bridge_lock` | Multi-token bridge; legacy parent held USDT only |
   | Polygon Matic Bridge | USDC | `token_bridge_lock` | Multi-token bridge; legacy parent held USDT only |
   | Wormhole bridge | USDC | `token_bridge_lock` | Multi-token bridge; legacy parent held USDT only |
   | Optimism Standard L1 Bridge | USDC | `token_bridge_lock` | Multi-token bridge; legacy parent held USDT only |
   | Arbitrum L1 Gateway Router | USDC | `token_bridge_lock` | Router serves multiple tokens; no legacy parent |
   | MakerDAO USDC PSM | USDC | `token_collateral_circulating` | Third-party collateral, analytically circulating |

   2 auto-migrated rows REMOVED:
   - MakerDAO PSM → USDC `token_issuer_held` — replaced by the manual
     `token_collateral_circulating` row (correct per-pair semantic; script's
     `pegkeeper → token_issuer_held` mapping was wrong for this address specifically).
   - Polygon PoS Ether Bridge `0x8484ef72…` — `linked_token_address` carried the
     DESCRIPTION text instead of an address (upstream data quality issue in
     `gold_protocol_contracts`). Flagged for separate follow-up; emitting a non-address
     `linked_token_address` would corrupt the crosswalk.

   Total seed shape: 67 rows (61 auto-migrated + 6 multi-bridge starters), 0 duplicates
   on the 6-column NK.

## Rationale

**Seed-based, not runtime-MERGE.** Per the iteration #5 reframe of the prior "live MERGE
migration" Blocker 3, Phase 2 commits a CSV that becomes the source of truth. dbt's
seed-load semantics make subsequent re-runs idempotent by construction — reloading
replaces table state. No need for a once-only MERGE migration that would have to be
manually skipped on re-runs.

**Export-then-review, not export-then-commit.** Splitting the export script (PR #4797)
from the CSV commit (PR #4801) lets reviewers verify the script logic independently of
the data it produces. Operators get a chance to review the generated CSV against the
manually-authored multi-bridge starters before the merged state changes.

**Multi-bridge starter rows added at Phase 2** (not deferred to Phase 4). The 5
multi-token bridges + MakerDAO USDC PSM `token_collateral_circulating` row are the
load-bearing test cases for the Phase 3 derivation rewrite — without them, the empirical
verification (Joanna's 10-stablecoin × 30-day diff) would not surface the multi-bridge
divergence pattern that proves the schema change is needed.

**Uniform `active_from='1970-01-01'`** for migration rows per design §2.A.ii epoch-sentinel
default. The original `COALESCE(pc.effective_start_ts::DATE, ...)` in the export script
was a Porter Blocker 2 fix — backdating to the parent dim's SCD2 start would have created
verification confusion (whether a row's `active_from` reflects the relationship lifecycle
or the dim row's history).

## Alternatives considered

- **Single PR (script + CSV in one landing).** Considered atomic-landing but split for
  reviewer ergonomics — script-correctness review is mechanical (Python), CSV-content
  review is semantic (per-row analyst judgment on relationship_type assignment).
- **Defer multi-bridge starter rows to Phase 4.** Rejected — without them in Phase 2,
  Phase 3 verification cannot demonstrate the multi-bridge divergence that justifies
  the schema change. The 6 starter rows are the smallest set that proves the model.
- **Backdate `active_from` to `pc.effective_start_ts`** (the original export logic).
  Rejected — the relationship lifecycle is conceptually distinct from the dim row's
  history. Uniform epoch sentinel for migration rows + per-row `active_from` for newly
  observed relationships in Phase 4+ keeps the temporal semantic clean.

## Implementation

- **Phase 2 export script** (#4797) — Python; reads PROD via `snow sql`; writes CSV.
  Two folded fixes:
  - JSON key case (`snow sql --format json` returns UPPERCASE keys; the CSV writer's
    lowercase headers would have silently produced an all-empty CSV).
  - Uniform `active_from='1970-01-01'` per design contract.
- **Phase 2 operator step** (#4801) — operator runs the script, appends multi-bridge
  starter rows by hand, commits both seed files (`protocol_contracts_token_relationships_seed.csv` +
  `protocol_contracts_seed.csv` re-add for MakerDAO USDC PSM under the new
  `peg_stability_mechanism` umbrella).
- **Export-script fixes** folded into #4801 after end-to-end run surfaced four issues:
  1. FQN was wrong — `PC_DBT_DB.PROD.gold_protocol_contracts` corrected to
     `GOLD.PROTOCOLS_METADATA.protocol_contracts`.
  2. Source column was wrong — `pc.notes` corrected to `pc.description`.
  3. Zero-row guard — script exits non-zero rather than writing a header-only CSV that
     would silently wipe the seed under `--full-refresh`.
  4. Display-path crash on relative `--output` paths.

## Notes / Caveats

- **Polygon PoS Ether Bridge data quality issue** still open after #4801. The row
  `0x8484ef72…` has the description text leaked into `parent_contract_address` in
  `gold_protocol_contracts`. Tracked for follow-up; downstream gold rebuild required
  after fix.
- **Sky DssLitePsm → USDC `token_collateral_circulating` smoke-test row** from Phase 1
  is no longer present in the crosswalk seed (script's `--output` wipes existing CSV).
  Auto-migration emits Sky DssLitePsm → DAI `token_issuer_held` (Sky as DAI's issuer) —
  the structural relationship. If `_scrubbed` correctness on Sky's USDC backing requires
  the third-party-collateral row, it's a 1-row follow-up. See
  [Sky DssLitePsm row preserved](2026-05-19-sky-dsslitepsm-row-preserved.md).
- **Re-running the script idempotency.** The MakerDAO USDC PSM `parent_contract_address`
  is now NULL in the re-added `protocol_contracts_seed.csv` row — future export-script
  re-runs will skip it and not emit a duplicate-conflicting `token_issuer_held` row.
