> **⛔ SUPERSEDED:** This document captures the original Lens 2 "Option X" 3-part recommendation. It has been **replaced by Phase 3 Option B two-filter anti-join** (PR #4804 + ratification chronology at [`../decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md`](../decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md)). The actual implementation went beyond Option X in three ways:
>
> 1. **5-value exclusion list, not 3.** `scrubbed_exclusion_contract_types()` macro at `nextgen_dbt/macros/comparison/scrubbed_exclusion_contract_types.sql` resolves to `('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')`.
> 2. **Two-filter anti-join, not single predicate.** Paired with `scrubbed_exclusion_relationship_types()` against the new `gold_protocol_contracts_token_relationships` junction crosswalk.
> 3. **`_scrubbed` flavor at the labeled-view layer.** The parity-cube approach was retired; row-level `is_*_circulating` flags on `vw_evm_token_transfers_enriched.sql` drive both the production cube's `_scrubbed` aggregations and downstream QH parity.
>
> Read this doc only for Phase 2 historical context. For the canonical design, start at [`../flavors/`](../flavors/) and [`../decisions/`](../decisions/).

---

# Option X — recommended nextgen fix shape (HISTORICAL — superseded by Phase 3 Option B)

**Purpose:** the 3-part fix recommendation from Lens 2. Schema is NOT the gap; the fix is data + consumer-predicate alignment, not a column add.

**Source:** Bolton Lens 2 — refined Option X.

---

## Option matrix (4 lenses)

Three options were evaluated:

### Option X (RECOMMEND): use existing `contract_type='premint'` + extend EVM consumer

| Lens | Verdict |
|---|---|
| Best-practice | ✓ — uses existing schema; aligns with documented enum intent; doesn't introduce new columns |
| Future-proof | ✓ — premint classification scales naturally to other EVM chains + other VMs; no per-chain leaf tables |
| Elegant | ✓ — one classification dimension (`contract_type`) covers premint, bridge, treasury, etc.; consumers filter on the same column |
| Codebase-pattern consistency | ✓ — matches MoveVM/SVM convention of `('treasury', 'premint')` predicate; brings EVM in line |

### Option Y (REJECT): new `is_premint_address` / `is_bridge_address` boolean columns

- Pros: allows multi-tag (a contract could be premint AND something else).
- Cons: redundant with `contract_type` enum; schema bloat; consumers have to filter on multiple columns. Doesn't fit the existing "Level 1 classification" design.

### Option Z (REJECT): new `legacy_mint_burn_role` column

- Pros: pure legacy-mirror semantic; explicit "this row should be treated as legacy treats it."
- Cons: legacy-coupling in nextgen schema. Anti-pattern for a "nextgen-new diverges by design" architecture. Encodes a transition-state in the canonical dim.

---

## Option X — three parts

### Part 1 — DATA: populate `contract_type='premint'` for EVM mint-burn modules

Seed-PR additions to [`../../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`](../../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv):

- Initial single-row remediation: Ethena MintingV2 (`0x5d3a1ff2. .ef34`) on Ethereum (see [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md)).
- Full sweep: replicate legacy `ethereum.premint_addresses` (17 rows per Lens 1 + Lens 3 — see [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md)).
- Per-row attribute: correct `protocol_code`, `contract_type='premint'`, `contract_subtype='minter'` (or matching enum value per `gold/schema.yml:96`).
- Ethereum first; extend to other EVM chains by mirroring legacy's per-chain premint tables (Lens 3 inventory in [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)).

Estimated LOC: ~20-50 seed-CSV additions for ETH initial scope.

### Part 2 — CONSUMER UPDATE: extend EVM enriched view predicates

Five sites in EVM models to update from `IN ('treasury', 'bridge')` → `IN ('treasury', 'bridge', 'premint')`:

| File | Lines | Predicate sites |
|---|---|---|
| [`../../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../../models/core/evm/vw_evm_token_transfers_enriched.sql) | 87, 96, 123, 129 | 4 |
| [`../../../models/core/evm/vw_evm_address_balances_enriched.sql`](../../../models/core/evm/vw_evm_address_balances_enriched.sql) | 64 | 1 |

Effect: when FROM/TO is a premint address, `is_supply_increase_release` / `is_supply_decrease_deposit` become TRUE → labeled_transfer_type downstream emits `reserve_release` / `reserve_deposit` (or similar) → consumer-side classifier behavior aligns with MoveVM/SVM convention.

Estimated LOC: ~10 LOC across 2 files.

### Part 3 (OPTIONAL — cross-fleet sync needed) — COMPARISON-VIEW UPDATE

Whether legacy-parity on `stablecoin_transfer_volume_all` requires extending the comparison view's `labeled_transfer_type NOT IN ('mint', 'burn')` filter to also exclude `reserve_release` / `reserve_deposit` is a cross-fleet decision.

Sites that would change if pursued:

- [`../../../models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql`](../../../models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql) line 63 — `labeled_transfer_type NOT IN ('mint', 'burn')` → potentially `NOT IN ('mint', 'burn', 'reserve_release', 'reserve_deposit')`.
- Sibling comparison views (transfer_count, transfer_volume_p2p) — same predicate question.

Out of scope for Lens 2. Samir's implementation-path lens + Joanna's row-level lens resolve the exact labeled_transfer_type values + parity-target filter.

Estimated LOC if pursued: ~5 LOC at the comparison view.

---

## Phasing

| Phase | Scope | Estimated PR size |
|---|---|---|
| Phase 1 | Parts 1 + 2 (seed-data + EVM consumer predicate) | 1-2 PRs, ~30-60 LOC total |
| Phase 2 | Sweep legacy premint coverage; mirror non-ETH legacy tables into nextgen seed | 1-2 PRs per chain group (10 chains with premint-only + 8 EVM no-coverage chains) |
| Phase 3 (optional) | Comparison-view filter update for legacy-parity | 1 PR, ~5 LOC |

---

## Downstream impact (cross-cube)

| Consumer | Filter on `contract_type` | Impact of Option X |
|---|---|---|
| `vw_evm_token_transfers_enriched` | `('treasury', 'bridge')` today | Predicate extension to `('treasury', 'bridge', 'premint')` — additive |
| `vw_movevm_*` enriched | `('treasury', 'premint')` already | No change (consistent) |
| `vw_svm_*` enriched | `('treasury', 'premint')` already | No change (consistent) |
| `vw_evm_address_balances_enriched` | `('treasury', 'bridge')` today | Predicate extension recommended for consistency |
| `vw_comparison_*` (quality_hub) | filter on `labeled_transfer_type` (not `contract_type` directly) | Downstream effect via labeled_transfer_type cascade |
| `agg_daily_evm_token_transfer_metrics` (production cube) | reads labeled view | Downstream effect — premint rows newly get `reserve_release`/`reserve_deposit` labeling; cube preserves `labeled_transfer_type` in grain |
| `parity_agg_daily_evm_token_transfer_metrics` (parity cube) | reads labeled view + applies `legacy_all_filter` macro | Same effect — preserves labeled_transfer_type in grain |
| External consumers (gokustats backend, Lens UI) | unknown — operator-side query | Need cross-fleet sync if any external SQL filters on `contract_type` |

**No contract violation.** `gold_protocol_contracts` is contract-enforced; adding rows doesn't change schema. Extending an enum is additive (existing values still accepted). No contract-strict consumer break.

## Cross-references

- Schema: [`schema.md`](schema.md)
- Data coverage gap: [`data_coverage_gaps.md`](data_coverage_gaps.md)
- Anchor case: [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md)
- Cross-VM inconsistency: [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md)
- Legacy methodology (for fold-in target): [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Implementation path (for ingestion lane): [`../implementation_path/`](../implementation_path/)
- Bolton SCD2 retire-flag pattern: [`../../../models/dimensions/CLAUDE.md`](../../../models/dimensions/CLAUDE.md)
