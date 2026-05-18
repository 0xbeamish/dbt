> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications. **Open-questions scope:** the questions enumerated below are parity-audit-scope (Phase 2). Production-cube flavor design has its own open questions in `../flavors/decisions_log.md` + `../sunset_decisions_log.md`.

---

# Open questions for cross-fleet synthesis

**Purpose:** cross-cutting questions surfaced by individual lenses that need cross-fleet resolution.

---

## From Lens 2 (Bolton, nextgen architecture)

1. **Cross-VM filter convention parity:** should EVM, MoveVM, and SVM all converge on the same predicate (`treasury` + `bridge` + `premint`) for reserve-style detection? Convergence wins (cross-VM consumer simplicity, easier mental model); per-VM differentiation may have historical reasons worth preserving.
2. **Comparison-view labeled_transfer_type filter scope:** does legacy-parity require excluding `reserve_release` / `reserve_deposit` in addition to `mint` / `burn` at `vw_comparison_stablecoin_transfer_volume_all.sql:63`?
3. **Legacy bridge coverage vs nextgen `contract_type='bridge'`:** today 21 nextgen bridge rows across 5 chains. Is legacy `ethereum.bridge_addresses` (9 rows on ETH alone) materially larger in aggregate?
4. **Seed governance:** who maintains the premint-row additions on an ongoing basis? Operator (data fleet seed-PR workflow), engineering fleet (programmatic sync from a label source), or hybrid?
5. **Ethereum row for `0x5d3a1ff2...ef34`:** confirm cross-chain — is this address truly Ethena MintingV2 on Ethereum AND the USDe token on mantle/plasma/hyperevm?

## From Lens 1 (Peter, legacy archaeology)

### Q1 — Mirror-verbatim vs fix-on-fold-in trade-off for the 3 empirically-verified asymmetries

Three asymmetries between legacy `stablecoin_metrics_automatic_labels` and `agg_chain_stablecoin_transfers` macros are empirically verified:

| # | Asymmetry | Live impact | Bug |
|---|---|---|---|
| 1 | sei premint dim not in labels-macro elif | $897 fake supply (minor) | [#4569](https://github.com/Artemis-xyz/dbt/issues/4569) |
| 2 | avalanche + polygon premint dim not in transfers-macro premint branches | $361M/month inflated transfer volume on avalanche USDT; polygon dormant | [#4568](https://github.com/Artemis-xyz/dbt/issues/4568) |
| 3 | arbitrum bridge dim not in labels OR transfers macros | $3.75B fake supply + $6.52B/month inflated transfer volume on arbitrum USDC | [#4567](https://github.com/Artemis-xyz/dbt/issues/4567) |

Three fork paths for the parity-cube fold-in:

- **Path M — Mirror legacy verbatim.** Parity cubes replicate all bugs.
- **Path F — Fix at fold-in.** Parity cubes include corrected coverage.
- **Path H — Hybrid (sequenced).** File legacy bugs, then mirror legacy verbatim. As legacy fixes land, parity divergence narrows.

**Question for Chris:** which path?

### Q2 — `transfer_volume_p2p` path verification gap

The legacy `_p2p` variant reads from a DIFFERENT upstream than `_all`: `fact_<chain>_p2p_stablecoin_transfers`. Lens 1 didn't trace whether that path applies the premint/bridge filtering.

**CTA @joanna or @samir:** trace `fact_<chain>_p2p_stablecoin_transfers.sql` and confirm whether premint/bridge filtering applies.

### Q3 — Address-only match quirk: intentional or bug?

[`stablecoin_metrics_automatic_labels.sql:15`](../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) matches on `address` alone, not `(address, contract_address)`. The dim tables ARE keyed on the pair, but the CASE drops the contract-pairing.

**CTA @joanna or @samir:** empirical audit — for each (address, contract) pair in the dim tables, check if that address has positive supply on OTHER contracts (where it's getting incorrectly zeroed).

### Q4 — Bridge-supply decomposition cube as separate target

The bridge-supply silver model decomposes supply into `native_usd` / `not_issued_usd` / `bridged_usd` / `net_circulation_usd`. This is a valuable parity surface in its own right — arbitrum's $4.09B net_circulation is the "correct" view.

**Question for Chris:** is the bridge-decomposition surface in scope for parity cubes (Phase 3 target), or is it deliberately left out?

## From Lens 3 (Joanna, cross-chain anchor)

**CTA @joanna:** add your open questions here (e.g., USDS bridge address with no current flow; Solana 18 premint rows when SVM parity cube lands; crvUSD +76% outlier root cause).

## From Lens 4 (Samir, implementation path)

### Q1 — PR split: single combined or sequenced two-step?

Two viable PR shapes for the Phase 2 fold-in:

- **Option I — Single combined PR:** seed-CSV + predicate extension + parity-cube case expression in one PR. Atomic.
- **Option II — Two sequenced PRs:** PR A (Bolton-authored, Option X Parts 1+2); PR B (Samir or Peter-authored, Lens 4 add-on). Clean separation.

**Recommendation:** Option II.

### Q2 — Lens 4 add-on shape: ride Option X consumer-predicate change OR separate case expression in `legacy_all_filter`?

- **Path α (rely on Option X cascade):** Option X Part 2 extends `is_from/to_reserve_address` flag. The parity cube reads from `vw_evm_token_transfers_labeled` which propagates the flag. BUT the cube currently sums `amount_usd_legacy` over those rows — it doesn't zero them.
- **Path β (parity-side zero-out in `legacy_all_filter`):** the recommended Lens 4 add-on. Mirrors legacy verbatim at the parity-cube boundary; doesn't touch the labeled view. Smaller blast radius.

**Recommendation:** Path β.

### Q3 — Chain-uniformity (Path M/F/H interaction)

The Lens 4 add-on case expression on `is_from/to_reserve_address` is chain-AGNOSTIC. For ETH-only Phase 1, this is moot. But for Phase 2 chain expansion, it implicitly chooses Path F.

**Recommendation:** ratify Path F implicitly via the chain-agnostic case expression.

### Q4 — Materialization-guard interaction

Bolton's lens flagged materialization-guard as a concern. The Phase 2 fix is NOT a schema change (only value semantics shift):

- `on_schema_change` config: non-load-bearing
- `protect_from_full_refresh` tag: stays on
- 7-day lookback: rewrites recent rows

**Open question:** is the 7-day lookback sufficient for the consumer-facing surface, or does Phase 2 need to align timing with Peter's Step 5?

**Recommendation:** align merge BEFORE Step 5 (Scenario A — clean one-shot).

### Q5 — v1 NOT EXISTS path deprecation (preserved as record)

The Lens 4 v1 (pre-Chris-ratify) proposed a `NOT EXISTS` join from `legacy_all_filter` directly to `models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`. Chris ratified the direction is wrong. v1 is preserved as record. **No nextgen → legacy reach in the Phase 2 fix.**

### Q6 — Address-only match quirk (Peter Lens 1 Q3 forward-ref)

Peter's Q3 flags an "address-only match quirk: intentional or bug?" — relevant when premint addresses appear with different parent_contract_address in dim vs legacy.

**Open question:** does the legacy `from/to IN premint_addresses` match the (chain, contract_address) tuple or just the address?

**Recommendation:** verify with Peter Lens 1 Q3 resolution before locking Phase 2 PR shape.

## Cross-fleet (cross-lens)

- **Mirror-verbatim vs fix-on-fold-in for asymmetries:** the deliberate-divergence-from-legacy question. Per Peter §9 — 4 asymmetries flagged; fix-on-fold-in makes parity > legacy by ~$3.75B supply and ~$6.88B/month transfer volume. Requires Chris ratify.
- **Bootstrap data source for new premint rows on EVM:** legacy dim as one-time seed input vs scratch-curated nextgen-native? Recommended hybrid: bootstrap from legacy dim + fix-on-fold-in for the 4 known asymmetries, in one PR. Awaits Chris ratify.
- **Terminology reconciliation — premint vs treasury:** nextgen historically renamed `premint` → `treasury` on EVM but not consistently across the platform. Cross-VM filter divergence reflects the partial-rename state. Recommend Lumbergh dispatch Peter's A1 grep before locking seed-PR shape.

## Cross-references

- Lens 1: [`../legacy_methodology/`](../legacy_methodology/)
- Lens 2: [`../nextgen_architecture/`](../nextgen_architecture/)
- Lens 3: [`../cross_chain_anchor/`](../cross_chain_anchor/)
- Lens 4: [`../implementation_path/`](../implementation_path/)
- **All potential next-step paths:** [`next_steps.md`](next_steps.md). Each open question above is one of the forks in that doc; resolutions land in [`../decisions_log.md`](../decisions_log.md) as Chris ratifies.
- Production-cube flavor design open questions: [`../flavors/decisions_log.md`](../flavors/decisions_log.md) (3 open items at the bottom: `_scrubbed` USD/COALESCE behavior, intra-CEX filter scope audit, status_lg_parity rename timing).
