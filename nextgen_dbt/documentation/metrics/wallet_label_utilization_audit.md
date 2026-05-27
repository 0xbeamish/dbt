# `is_wallet` + Wallet-Dependent Label Utilization Audit

**Status:** ratified empirical audit per ratified design (2026-05-18). Self-contained per the durable-source-of-truth rule.

**Supersedes:** my earlier eoa_addresses verdicts in `sunset_decisions_log.md` (ratify: KEEP all 6 — wrong reasoning; ratify: correction — also wrong-reasoned about supply cubes). The canonical eoa-join verdict now lives in [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" (per PR #4736 from a parallel engineer). This doc layers on top: given that the 4 KEEP labeled-view joins emit 8 wallet-dependent labels, should those LABELS themselves also sunset?

## Why this audit exists

Chris's framing: we're sunsetting `_p2p` + `_artemis` metric flavors because we don't trust our wallet tagging. The same trust concern applies to ANY column derived from `is_wallet`. The 4 KEEP labeled-view joins (per [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment") emit `is_wallet` flags that feed 8 of 14 `labeled_transfer_type` values via the `classify_labeled_transfer_type` macro. Should those 8 labels also sunset until wallet tagging is rebuilt more robustly?

## The 8 wallet-dependent labels

Source: `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87`. Per-branch wallet dependency:

| Label | Macro line | Wallet check | Notes |
|---|---|---|---|
| `p2p` | 76 | BOTH-side wallet check (from + to are wallets) | Sunset with `_p2p` metric per ratified design |
| `cex_deposit` | 59-61 | ONE-side wallet check (from=wallet, to=CEX contract) | Wallet → CEX flow |
| `cex_withdrawal` | 61-63 | ONE-side wallet check (from=CEX contract, to=wallet) | CEX → wallet flow |
| `cex_internal` | 63-64 | ONE-side wallet check (neither is wallet, both are CEX-sub-category contracts) | Intra-CEX settlement |
| `defi_deposit` | 69-71 | ONE-side wallet check (from=wallet, to=DeFi contract) | Wallet → DeFi flow |
| `defi_withdrawal` | 71-72 | ONE-side wallet check (from=DeFi contract, to=wallet) | DeFi → wallet flow |
| `wallet_to_contract` | 82-83 | ONE-side wallet check (from=wallet, to=unclassified contract) | Catch-all wallet → contract |
| `contract_to_wallet` | 84-85 | ONE-side wallet check (from=unclassified contract, to=wallet) | Catch-all contract → wallet |

The other 6 `labeled_transfer_type` values (`mint`, `burn`, `bridge_transfer`, `defi_internal`, `contract_to_contract`, `uncategorized`) do NOT depend on `is_wallet`.

## Per-label downstream consumer counts

Grep of `nextgen_dbt/` (models + macros + tests + schema.yml + seeds):

| Label | Total refs | Direct cube/view consumers | Test consumers | Documentation refs |
|---|---:|---|---|---|
| `p2p` | varies | `vw_evm_p2p_transfer_metrics.sql` (still present, pending cleanup); `metrics_parity_index.yml`. Historical: `vw_comparison_stablecoin_transfer_volume_p2p.sql` + `vw_migration_validation_three_way_token_transfer.sql` were referenced before they were deleted. | `test_classify_labeled_transfer_type.sql`; per-chain `compare_*_stablecoin_volume.sql` | schema.yml accepted_values |
| `cex_deposit` + `cex_withdrawal` + `cex_internal` | combined | `metric_catalog_seed.csv` (6 `p2p_stablecoin_*` + 4 `artemis_stablecoin_*` route via filter — pending Option C cleanup); `metrics_parity_index.yml` (nextgen-only metrics) | `test_classify_labeled_transfer_type.sql` | schema.yml accepted_values |
| `defi_deposit` + `defi_withdrawal` | 12 combined | none direct (catalog routes only) | `test_classify_labeled_transfer_type.sql` (lines 117-146) | schema.yml accepted_values |
| `wallet_to_contract` + `contract_to_wallet` | 28 combined | none direct (preserved in labeled_transfer_type grain via production cube) | `test_classify_labeled_transfer_type.sql` validation | schema.yml accepted_values (lines 130-131, 379-380, 848-849, 1018-1019) |

## Classification — critical / convenience / dead-code

| Consumer | Classification | Reasoning |
|---|---|---|
| `classify_labeled_transfer_type` macro itself | **Critical** | Emission point; refactoring impacts all 7 labeled views across all VMs |
| `agg_daily_evm_token_metrics_chain_transfer_type` cube | **Critical** | Grain includes `labeled_transfer_type`; all 14 values materialized; downstream consumers query specific labels |
| `agg_daily_evm_token_transfer_metrics` (production cube / `_raw` flavor) | **Critical** | Grain includes `labeled_transfer_type`; `_raw` semantic preserves all 14 enum values |
| `vw_comparison_stablecoin_transfer_volume_p2p.sql` + migration_validation 3-way view | **DELETED** | Already retired with the `_p2p` flavor sunset; both views no longer in repo |
| `vw_evm_p2p_transfer_metrics.sql` | **Convenience** — retire with `_p2p` flavor sunset (still present, pending) | Filters on `labeled_transfer_type='p2p'` |
| `metric_catalog_seed.csv` p2p/artemis entries | **Dead-code post-sunset** | 6 `p2p_stablecoin_*` + 4 `artemis_stablecoin_*` entries become orphaned (still present, pending Option C cleanup) |
| Per-chain `compare_*_stablecoin_volume.sql` tests | **Convenience** — simplify post-sunset | Each invokes branch macro per branch; reduces to 1 invocation post-sunset |
| Production cube schema.yml accepted_values (~75 entries) | **Convenience** | Mostly documentation; would shrink to the surviving labels |

**No downstream `ez_*` models** in nextgen_dbt consume the wallet-dependent labels (the 26 `ez_<chain>_stablecoin_metrics_by_address_with_labels` models are LEGACY tree consumers of legacy facts; not affected by nextgen label sunset).

## Sunset migration cost matrix

Three sunset scopes, in order of blast radius:

### Option C — Sunset metric-facing only (LOW BLAST)

Keep all 8 labels emitting (preserves taxonomy in `_raw`). Drop only the metric-tier consumers that aggregate on wallet-dependent labels.

- Files to delete: `vw_comparison_stablecoin_transfer_volume_p2p.sql`, `vw_evm_p2p_transfer_metrics.sql` (2 files)
- Files to refactor: `compare_stablecoin_volume_for_branch.sql` (drop `_p2p` branch dispatch), `metrics_parity_index.yml` (drop `p2p_stablecoin_*` entries), `metric_catalog_seed.csv` (drop p2p/artemis routings)
- Test files to update: 27 per-chain `compare_*_stablecoin_volume.sql`
- Total: ~5 file changes + 27 test file simplifications
- **PR count:** 2-3
- **`eoa_addresses` join status:** STAYS (4 labeled-view joins remain for label emission)

### Option B — Sunset 8 wallet-dependent labels entirely (MEDIUM BLAST)

Drop `is_wallet` flag emission from labeled views. Replace the 8 wallet-dependent labels with a single `unclassified_wallet_dependent` catch-all OR emit `uncategorized` for all 8 cases.

- Files to refactor: 4 labeled views (`vw_evm_token_transfers_labeled.sql`, `vw_evm_native_transfers_labeled.sql`, `vw_evm_transactions_labeled.sql`, `vw_evm_address_balances_labeled.sql`)
- `classify_labeled_transfer_type` macro: rewrite CASE (drop 8 branches, retain 6)
- Cube models to refactor (drop wallet labels from accepted_values + grain): 13 cubes that include `labeled_transfer_type` in grain
- schema.yml entries: ~75 to remove
- Tests: `test_classify_labeled_transfer_type.sql` (drop 8 test branches), 27 per-chain compare tests
- Total: 4 views + 1 macro + 13 cubes + 75 schema entries + 28 test files = ~50 files
- **PR count:** 4-5
- **`eoa_addresses` join status:** DROPPABLE from 4 labeled views

### Option A — Keep all (NO BLAST)

Leave the 8 labels emit; mark them "low-trust" in schema.yml; rebuild wallet tagging in a separate Phase N effort; until then, downstream consumers query the labels at their own risk.

- Files to update: schema.yml accepted_values descriptions (add "low-trust pending wallet tagging rebuild" note); ~75 entries
- Files to delete: 0
- **PR count:** 1 (docs-only)
- **`eoa_addresses` join status:** STAYS

## Recommendation

**Recommend Option C (metric-facing only sunset)** — lowest blast radius that addresses the trust concern at the metric layer (no consumer reads aggregated wallet-dependent metrics) while preserving the labeled-view taxonomy (consumers querying labeled_transfer_type continue to get all 14 values; they're free to filter on them at their own risk).

**Rebuild path:** when wallet tagging is more robust (e.g., `eoa_addresses` dim regenerated from a higher-trust source — Etherscan tags, on-chain heuristics, third-party labeling service), re-introduce metric-tier consumers (parity tests, comparison views, P2P metrics) per the standard PR flow. Labels themselves don't need to be recreated; they've been continuously emitted by the labeled views throughout.

**Alternative — Option B (full label sunset):** justified ONLY if the labels themselves are deemed actively misleading (not just low-trust). 50-file refactor is meaningful churn; only do it if Chris is convinced the labels should not exist at all until rebuilt.

**NOT recommended — Option A:** leaves untrusted metrics consumable. If we've decided not to trust wallet tagging, we shouldn't leave consumer-facing metrics aggregating on it.

## Independence question — can `_p2p` retire without touching the other 7 labels?

No — the 8 wallet-dependent labels are emitted by a single CASE structure in `classify_labeled_transfer_type` (lines 54-87). Removing JUST `p2p` (line 76) would require rewriting the entire CASE tree; the wallet-check logic is shared across the 8 branches.

However, **Option C does NOT require touching the macro** — the macro continues emitting all 8 labels; only the downstream metric-tier consumers (2 views + per-chain tests + catalog entries) are removed.

**Option B requires** macro refactor + 4 labeled view updates + 13 cube grain changes — the atomic coupling makes label-by-label sunset expensive.

## Open questions for Chris ratify

1. **Option A vs B vs C.** Recommend C. Awaiting Chris ratify.
2. **If C: do we keep the `defi_*` / `cex_*` / `wallet_to_contract` / `contract_to_wallet` labels in schema.yml accepted_values, or mark them deprecated?** Recommend: mark as "low-trust" with a documentation note; keep in enum.
3. **Rebuild trigger:** what's the criterion for rebuilding wallet-dependent metrics? Recommend: when `eoa_addresses` regeneration plan ships with documented audit trail (per-address source attribution) — trigger an audit pass + new ratify.
4. **Cross-VM consistency:** out of scope (nextgen Phase 2 is EVM-only).

## Cross-references (in-repo only)

- [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical eoa-join verdict (PR #4736)
- [`sunset_decisions_log.md`](sunset_decisions_log.md) — chronological decisions log (the prior wallet-trace verdicts noted as SUPERSEDED by #4736)
- [`flavors/filtered.md`](flavors/filtered.md) — `_filtered` filter set (confirms no `is_wallet` dependency)
- [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) — `_p2p`/`_artemis` consumption inventory
- `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87` — the 8-label emission macro
- PR #4736 (Artemis-xyz/dbt) — supply-cube EOA drop implementation
