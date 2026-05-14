# Open questions for cross-fleet synthesis

**Purpose:** cross-cutting questions surfaced by individual lenses that need cross-fleet resolution.

**Status:** SEEDED with Lens 2 (Bolton) questions. Lens 1 + 3 + 4 to add theirs.

---

## From Lens 2 (Bolton, nextgen architecture)

Source: `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-nextgen-architecture-bolton.md` §10.

1. **Cross-VM filter convention parity:** should EVM, MoveVM, and SVM all converge on the same predicate (`treasury` + `bridge` + `premint`) for reserve-style detection, or is per-VM differentiation legitimate?
   - My read: convergence wins (cross-VM consumer simplicity, easier mental model); per-VM differentiation may have historical reasons worth preserving.
2. **Comparison-view labeled_transfer_type filter scope:** does legacy-parity require excluding `reserve_release` / `reserve_deposit` (or whatever labeled_transfer_type values premint rows emit) in addition to `mint` / `burn` at `vw_comparison_stablecoin_transfer_volume_all.sql:63`?
   - Joanna + Samir lenses resolve via exact labeled_transfer_type emit values.
3. **Legacy bridge coverage vs nextgen `contract_type='bridge'`:** today 21 nextgen bridge rows across 5 chains. Is legacy `ethereum.bridge_addresses` (9 rows on ETH alone) materially larger in aggregate? Bridge-coverage gap may parallel premint-coverage gap.
4. **Seed governance:** who maintains the premint-row additions on an ongoing basis? Operator (data fleet seed-PR workflow), engineering fleet (programmatic sync from a label source), or hybrid? Samir's implementation-path lens.
5. **Ethereum row for `0x5d3a1ff2...ef34`:** confirm cross-chain — is this address truly Ethena MintingV2 on Ethereum AND the USDe token on mantle/plasma/hyperevm? Or is one row wrong? Joanna's row-level trace likely resolves; out of scope for Lens 2.

## From Lens 1 (Peter, legacy archaeology)

Source: `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-legacy-archaeology-peter.md` §9.

### Q1 — Mirror-verbatim vs fix-on-fold-in trade-off for the 3 empirically-verified asymmetries

Three asymmetries between legacy `stablecoin_metrics_automatic_labels` and `agg_chain_stablecoin_transfers` macros are empirically verified (full detail in [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)):

| # | Asymmetry | Live impact | Bug |
|---|---|---|---|
| 1 | sei premint dim not in labels-macro elif | $897 fake supply (minor) | [#4569](https://github.com/Artemis-xyz/dbt/issues/4569) |
| 2 | avalanche + polygon premint dim not in transfers-macro premint branches | $361M/month inflated transfer volume on avalanche USDT (live); polygon dormant | [#4568](https://github.com/Artemis-xyz/dbt/issues/4568) |
| 3 | arbitrum bridge dim not in labels OR transfers macros | $3.75B fake supply + $6.52B/month inflated transfer volume on arbitrum USDC | [#4567](https://github.com/Artemis-xyz/dbt/issues/4567) |

Three fork paths for the parity-cube fold-in:

- **Path M — Mirror legacy verbatim.** Parity cubes replicate all bugs. Parity ≈ legacy on all chains/contracts. Pros: ratifies parity-verbatim principle. Cons: parity inherits ~$3.75B + $6.88B/month of fake numbers.
- **Path F — Fix at fold-in.** Parity cubes include corrected coverage. Parity DIVERGES from legacy by ~−$3.75B supply, ~−$6.88B/month transfer volume. Pros: parity is correct; closes Joanna's structural drift findings with a sustainable fix. Cons: requires Chris ratify; "parity" no longer means "matches legacy" for affected chains.
- **Path H — Hybrid (sequenced).** File legacy bugs (done), then mirror legacy verbatim in parity for seed fold-in. As legacy fixes land, parity divergence narrows naturally to 0. Pros: clean separation; legacy and parity reviewers see independent changes. Cons: temporary period where both surfaces carry the bug.

**Question for Chris:** which path? Recommendation per Lens 1: Path H gives the cleanest separation but Path F gives the fastest path to a correct parity surface. M is the path Chris explicitly asked for ("mirror legacy verbatim into parity cubes" per tg 3479) — but that ratify was BEFORE the empirical asymmetry verification surfaced the $3.75B+$6.52B/month arbitrum scale. Worth re-ratifying with the dollar-impact context now.

### Q2 — `transfer_volume_p2p` path verification gap

The legacy `_p2p` variant reads from a DIFFERENT upstream than `_all`: `fact_<chain>_p2p_stablecoin_transfers` (via [`macros/stablecoins/stablecoin_metrics_p2p.sql:6-27`](../../../../macros/stablecoins/stablecoin_metrics_p2p.sql)). Lens 1 didn't trace whether that path applies the premint/bridge filtering. If it does, the parity-cube fold-in needs to cover both `_all` and `_p2p`. If it doesn't, the `_p2p` variant has a different legacy semantic that the fold-in needs to NOT replicate.

**CTA @joanna or @samir:** trace `fact_<chain>_p2p_stablecoin_transfers.sql` and confirm whether premint/bridge filtering applies. Block on this for `transfer_volume_p2p` parity-cube fold-in.

### Q3 — Address-only match quirk: intentional or bug?

[`stablecoin_metrics_automatic_labels.sql:15`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) matches on `address` alone, not `(address, contract_address)`. The dim tables ARE keyed on the pair, but the CASE drops the contract-pairing. Consequence: an address registered as premint for contract A gets its holdings zeroed on contract B too.

The hardcoded BSC-USD1 exemption at `:25-27` IS a pair-match — suggesting the legacy team knew the address-only match was overbroad for at least one case and patched it via the exemption. But the systemic question remains: are there OTHER (address, contract) pairs where this overbroad match is silently misclassifying circulating supply?

**CTA @joanna or @samir:** empirical audit — for each (address, contract) pair in the dim tables, check if that address has positive supply on OTHER contracts (where it's getting incorrectly zeroed). If yes, that's a hidden bug. If no, the address-only-match is benign.

**Fold-in implication:** Path F could fix this systematically by switching to `(address, contract_address)` pair-match (with the exemption preserved). Path M replicates the overbroad match.

### Q4 — Bridge-supply decomposition cube as separate target

The bridge-supply silver model ([`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql)) decomposes supply into `native_usd` / `not_issued_usd` / `bridged_usd` / `net_circulation_usd`. This is a valuable parity surface in its own right — arbitrum's $4.09B net_circulation is the "correct" view that the comparison-view legacy source doesn't see.

**Question for Chris:** is the bridge-decomposition surface in scope for parity cubes (Phase 3 target), or is it deliberately left out of the comparison-view parity path? My read: worth scoping as a separate cube; it's the cleanest way to surface bridge-aware supply.

## From Lens 3 (Joanna, cross-chain anchor)

Source: `~/farm-artemis-data/lumbergh/planning/2026-05-14-cross-chain-premint-bridge-audit-joanna.md` §7.

**CTA @joanna:** add your open questions here (e.g., USDS bridge address with no current flow; Solana 18 premint rows when SVM parity cube lands; crvUSD +76% outlier root cause).

## From Lens 4 (Samir, implementation path)

Source: `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-implementation-samir.md` §1, §3, §5.

### Q1 — PR split: single combined or sequenced two-step?

Two viable PR shapes for the Phase 2 fold-in (detailed in [`../implementation_path/cross_fleet_sync.md`](../implementation_path/cross_fleet_sync.md) §2):

- **Option I — Single combined PR:** seed-CSV + predicate extension + parity-cube case expression in one PR. Atomic; can't deploy half-state. Larger blast radius + review split across multiple expertises.
- **Option II — Two sequenced PRs:** PR A (Bolton-authored, Option X Parts 1+2 — seed + enriched-view predicate); PR B (Samir or Peter-authored, Lens 4 add-on — `legacy_all_filter` case expression). Clean separation; reviewer-domain-aligned; intermediate state is harmless.

**Recommendation:** Option II. Surface for Lumbergh sequencing call.

### Q2 — Lens 4 add-on shape: ride Option X consumer-predicate change OR separate case expression in `legacy_all_filter`?

The parity-cube zero-out can be achieved two ways:

- **Path α (rely on Option X cascade):** Option X Part 2 extends `is_from/to_reserve_address` flag to include `contract_type='premint'`. The parity cube reads from `vw_evm_token_transfers_labeled` which propagates the flag. BUT the cube currently sums `amount_usd_legacy` over those rows — it doesn't zero them. To close the loop, `vw_evm_token_transfers_labeled` would need to ALSO map `is_from/to_reserve_address` rows to `labeled_transfer_type='mint'/'burn'` so the comparison view's `NOT IN ('mint','burn')` filter catches them. That's a labeled-view transformation change (Joanna's Path B in the row-level trace — rejected for breaking canonical IERC20 mint/burn semantic for downstream non-parity consumers).
- **Path β (parity-side zero-out in `legacy_all_filter`):** my recommended Lens 4 add-on. Mirrors legacy verbatim at the parity-cube boundary; doesn't touch the labeled view. Smaller blast radius.

**Recommendation:** Path β. Surface to Bolton + Porter for ratify.

### Q3 — Chain-uniformity (Path M/F/H interaction)

The Lens 4 add-on case expression on `is_from/to_reserve_address` is chain-AGNOSTIC. **For ETH-only Phase 1, this is moot.** But for Phase 2 chain expansion, it implicitly chooses Path F (fix at fold-in — uniform classification across all chains). Path M (mirror verbatim) requires chain-aware case logic that replicates legacy's per-chain dispatch (ETH=premint-only, Tron=premint+bridge, arbitrum=bridge-only, etc.).

**Recommendation:** ratify Path F implicitly via the chain-agnostic case expression. If Path M is required per Peter Lens 1 Q1 ratify, the case expression needs a chain-aware variant.

### Q4 — Materialization-guard interaction

Bolton's lens flagged materialization-guard as a concern. The Phase 2 fix is NOT a schema change (only value semantics shift), so:

- `on_schema_change` config: non-load-bearing
- `protect_from_full_refresh` tag: stays on
- 7-day lookback: rewrites recent rows; historical residue closes via Peter's Step 5 ETH parity-cube rebuild OR a one-time full-refresh (Chris ratify gate)

**Open question:** is the 7-day lookback sufficient for the consumer-facing surface, or does Phase 2 need to align timing with Peter's Step 5 to clear historical residue in one shot?

**Recommendation per [`../implementation_path/sequencing.md`](../implementation_path/sequencing.md) §3:** align merge BEFORE Step 5 (Scenario A — clean one-shot).

### Q5 — v1 NOT EXISTS path deprecation (preserved as record)

My Lens 4 v1 (pre-Chris-tg-3505) proposed a `NOT EXISTS` join from `legacy_all_filter` directly to `models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`. Chris ratified the direction is wrong [tg 3505]. v1 is preserved in `lumbergh/planning/2026-05-14-phase2-implementation-samir.md` as record. **No nextgen → legacy reach in the Phase 2 fix.**

This generalizes — see [`../../legacy_nextgen_mapping.md`](../../legacy_nextgen_mapping.md) §15 for the cross-fleet methodology mapping convention (added 2026-05-14): when a parity-drift item turns out to be "legacy reads dim X, nextgen labeled view doesn't," check `gold_protocol_contracts.contract_type` first for an equivalent nextgen categorization before introducing a new ref or dim.

### Q6 — Address-only match quirk (Peter Lens 1 Q3 forward-ref)

Peter's Q3 flags an "address-only match quirk: intentional or bug?" — relevant when premint addresses appear with different parent_contract_address in dim vs legacy. If Joanna's row-level trace surfaces premint rows where the legacy match is address-only (ignoring contract_address parent), the Lens 4 add-on's parent-aware `is_from/to_reserve_address` flag would NOT TRUE-up for those rows.

**Open question:** does the legacy `from/to IN premint_addresses` match the (chain, contract_address) tuple or just the address? If just the address, the Lens 4 add-on under-corrects vs legacy.

**Recommendation:** verify with Peter Lens 1 Q3 resolution before locking Phase 2 PR shape.

## Cross-fleet (cross-lens)

- **Mirror-verbatim vs fix-on-fold-in for asymmetries:** the deliberate-divergence-from-legacy question. Per Peter §9 — 4 asymmetries flagged; fix-on-fold-in makes parity > legacy by ~$3.75B supply and ~$6.88B/month transfer volume. Requires Chris ratify.

- **Bootstrap data source for new premint rows on EVM** (per Chris tg 3509 + Bolton refined Option X): legacy dim as one-time seed input vs scratch-curated nextgen-native? Trade-off in [`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md) §5. Recommended hybrid: bootstrap from legacy dim + fix-on-fold-in for the 4 known asymmetries Peter identified, in one PR. Awaits Chris ratify before locking seed-PR scope.

- **Terminology reconciliation — premint vs treasury** (per Chris tg 3510): nextgen historically renamed `premint` → `treasury` on EVM but not consistently across the platform. Cross-VM filter divergence (EVM uses `treasury`, MoveVM/SVM use `premint`) reflects the partial-rename state. Pending audit (3 action items: A1 grep legacy for `treasury` usage; A2 decide in/out/union of terminology; A3 design schema disambiguation if both exist with different semantics). Full detail in [`../nextgen_architecture/rename_history_audit_pending.md`](../nextgen_architecture/rename_history_audit_pending.md). **Blocks the bootstrap-data-source decision above** — A2 outcome determines whether the migration is a pure label change (cheap) or a schema-disambiguation exercise (expensive). Recommend Lumbergh dispatch Peter's A1 grep before locking seed-PR shape.

## Cross-references

- Lens 1: [`../legacy_methodology/`](../legacy_methodology/)
- Lens 2: [`../nextgen_architecture/`](../nextgen_architecture/)
- Lens 3: [`../cross_chain_anchor/`](../cross_chain_anchor/)
- Lens 4: [`../implementation_path/`](../implementation_path/)
- Synthesis (resolution): [`PLACEHOLDER.md`](PLACEHOLDER.md)
- **All potential next-step paths (Chris tg 3521 — Fork A/B/C/D enumeration):** [`next_steps.md`](next_steps.md). Each open question above is one of the forks in that doc; resolutions land in [`../decisions_log.md`](../decisions_log.md) as Chris ratifies.
