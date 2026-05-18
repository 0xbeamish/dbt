> **📍 Scope note:** This document is part of the legacy→parity audit (Phase 2 context). The **current ratified production-flavor design** lives at [`../flavors/`](../flavors/) — start there for the canonical view. Navigation: [`../INDEX.md`](../INDEX.md). Summary: parity ≡ legacy `_all` filter recreation; nextgen `_raw` is a new unfiltered cut; **we ship both `_raw` + `_scrubbed`**. `_artemis` and `_p2p` are marked for retirement from QH/production consumption (legacy facts retained for historical reference). Related PRs: #4724 (D1), #4727 (bootstrap), #4733 (flavor docs), #4731 (skill). See [`../sunset_decisions_log.md`](../sunset_decisions_log.md) for chronological ratifications. **Fork enumeration scope:** Forks A/B/C/D enumerated here are parity-audit decision forks (Phase 2). Production-cube flavor design has its own fork taxonomy tracked in `../flavors/decisions_log.md`.

---

# Next steps — all potential paths post-Phase 2 audit

**Purpose:** enumerate ALL POTENTIAL next steps for the legacy → parity methodology audit. Awaiting Chris ratify on which to fire.

**Source:** the four-lens BOTREPORTs (Peter Lens 1, Bolton Lens 2, Joanna Lens 3, Samir Lens 4) + cross-fleet conversations.

This doc is **append + ratify-evolving** — as Chris locks each fork, the locked path is bolded; the rejected options stay listed for audit; rationale moves to [`../decisions_log.md`](../decisions_log.md).

---

## §1 — Implementation forks

Four forks. Fork B (bootstrap source) depends on Fork C (terminology audit) outcome.

### Fork A — M/F/H synthesis (Mirror / Fix-on-Fold-in / Hybrid)

| Option | Shape | Status |
|---|---|---|
| **(M) Mirror Verbatim** | parity cube JOINs legacy dim at runtime; legacy semantics replicated bit-for-bit including known asymmetries. | **REJECTED** — couples nextgen runtime to legacy dim; preserves legacy bugs |
| **(F) Fix-on-Fold-in** | seed-PR migration from legacy dim → nextgen `gold_protocol_contracts`; cube applies via dim JOIN; nextgen-native; 4 known asymmetries fixed in the migration step. | **PRIMARY PATH** — Bolton refined Option X operationalizes this |
| **(H) Hybrid** | ship parity_v1 mirroring legacy verbatim FIRST, then deprecate legacy + migrate to F-shape. | **HOLD OPEN** — not the primary path but not foreclosed |

Fork A is locked: M is out, F is in, H is parked.

### Fork B — Bootstrap data source (open)

How do the EVM premint/bridge rows get populated in `gold_protocol_contracts`?

| Option | Shape | Pros | Cons |
|---|---|---|---|
| **(B1) Legacy dim as one-time seed input** | sweep the 19 legacy `fact_<chain>_stablecoin_*_addresses` tables → bulk migration into `protocol_contracts_seed.csv` | Fast bootstrap; captures existing legacy coverage in one sweep | Inherits legacy's asymmetries |
| **(B2) Scratch-curate nextgen-native** | operator curates each premint/bridge row in nextgen seed based on current on-chain + protocol knowledge | Clean architecture; no legacy coupling | Slow bootstrap; per-protocol research overhead |
| **(B3) Hybrid — bootstrap from legacy + fix-on-fold-in for the 4 known asymmetries** | seed-PR migrates from legacy dim + corrects sei/avalanche/polygon/arbitrum during the migration commit | Fast bootstrap + clean architecture in one PR | Marginally more PR review attention than B1 |

**Lumbergh's lean:** B3.

Fork B sequencing dependency: **Fork C (terminology audit) must resolve first.**

### Fork C — Terminology audit

Chris recalled renaming `premint` → `treasury` historically on nextgen; cross-VM filter divergence reflects partial-rename state.

| Option | Shape | Pros | Cons |
|---|---|---|---|
| **(C1) Functionally equivalent for parity, keep enum distinct in schema** | leave `treasury` + `premint` + `bridge` all valid; consumer predicate treats them uniformly | Lean (no schema change); preserves analyst-facing semantic information | Doesn't resolve post-rename ambiguity |
| **(C2) Consolidate to single `contract_type` value** | drop one of `premint` / `treasury` from the enum | Eliminates ambiguity | Information loss |
| **(C3) Schema disambiguation — new value or new column** | add `premint_treasury` hybrid value OR use `contract_subtype` to encode the sub-semantic | Most semantic precision | Most work |

**Sequencing:** Peter A1 grep of legacy SQL for `'treasury'` usage gates this fork.

### Fork D — Phase 1 implementation scope

How wide is the first migration?

| Option | Shape | Trade-off |
|---|---|---|
| **(D1) ETH-only first** | Phase 1 covers Ethena MintingV2 + 17 ethereum premint addresses + USDT bridges (9 bridge addresses); other chains follow in Phase 2 | Tightest blast radius; fastest dispatch |
| **(D2) ETH + arbitrum (biggest non-ETH single-asymmetry impact)** | Phase 1 + 1a covers ETH AND arbitrum bridge ($3.75B fake supply, $6.52B/mo fake transfer on USDC) | Captures the biggest discrete asymmetry win |
| **(D3) ETH + all 17 chains in one shot** | full migration in Phase 1 | Largest blast radius |

**Lumbergh's lean:** D1.

---

## §2 — Concrete implementation PRs (post-ratify dispatch list)

Given Fork A=F (locked), the implementation work decomposes into 3 PRs per chain. Below shows the ETH-first shape (Fork D1).

### PR 1 — Seed migration (Fork B implementation)

- **File:** [`../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`](../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv)
- **Scope:** add 17 ethereum premint rows + 9 ethereum bridge rows. Plus the Ethena MintingV2 single-row reclassification.
- **Estimated LOC:** ~30-50.
- **Reviewer routing:** Porter (dbt logic); Joanna optional spot-review.
- **Conditional on Fork C:** if C1 → use `contract_type='premint'` for premint rows + `'bridge'` for bridge rows. If C2 → use `contract_type='treasury'` for both.

### PR 2 — Consumer predicate extension (Fork F operationalize)

- **Files:**
  - [`../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../models/core/evm/vw_evm_token_transfers_enriched.sql) — 4 sites at lines 87, 96, 123, 129.
  - [`../../models/core/evm/vw_evm_address_balances_enriched.sql`](../../models/core/evm/vw_evm_address_balances_enriched.sql) — 1 site at line 64.
- **Scope:** extend EVM enriched view predicate from `IN ('treasury', 'bridge')` to `IN ('treasury', 'bridge', 'premint')` at the 5 sites.
- **Estimated LOC:** ~10 across 2 files.
- **Reviewer routing:** Porter; Joanna optional sanity.

### PR 3 — Parity cube fold-in (Fork F core)

- **Files:**
  - [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql)
  - [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_address_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_address_metrics.sql)
  - [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain_token.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain_token.sql)
- **Scope:** add a CASE-WHEN supply-zeroing layer + transfer mint/burn tagging that JOINs to `gold_protocol_contracts` and treats `contract_type IN ('treasury', 'bridge', 'premint')` as the predicate.
- **Estimated LOC:** ~60-100 across 3 cubes.
- **Reviewer routing:** Porter + Peter + Bolton.
- **Cross-fleet implications:** comparison-view consumers will see drift reduction post-fold-in.

### PR 4 (Phase 1a, optional) — arbitrum bridge correction

- **Scope:** add arbitrum bridge row to seed (single contract `0xaf88d065e77c8cc2239327c5edb3a432268e5831` / bridge address `0x2df1c51e09aecf9cacb7bc98cb1742757f163df7`).
- **Reason:** captures the biggest discrete asymmetry win ($3.75B fake supply, $6.52B/mo fake transfer).
- **Trigger:** Chris ratify on Fork D2.

### PR 5 (Phase 2, follow-up) — non-ETH chain sweep

- **Scope:** sweep the 16 non-ETH chains.
- **Sequencing:** after Phase 1 ETH ships clean and validates.

---

## §3 — Adjacent legacy bug fixes (already filed, await ratify)

Three dbt issues filed by Peter's Lens 1 asymmetry verification.

| Issue | Asymmetry | Impact | Fix-or-not (per Fork A) |
|---|---|---|---|
| **dbt#4567** | arbitrum bridge dim only consumed by bridge-supply silver | **$3.75B fake supply + $6.52B/mo fake transfer volume on USDC** | If F → fix in parity cube only. If H → fix legacy AND parity. |
| **dbt#4568** | avalanche + polygon premint dim in labels-macro elif but not transfers-macro elif | ~$361M/mo fake transfer volume on avalanche USDT; latent on polygon | Same dispatch logic; smaller dollar impact than #4567 |
| **dbt#4569** | sei premint dim not in labels-macro elif | $897 fake supply (minor) | Same |

---

## §4 — Cross-fleet asks

### To Erlich-fleet (hub backend + UI)

- **Pre-warn on parity value shifts:** post-Fork F merge, parity-side stablecoin_transfer_volume_all drops by structural ~+12% on USDe / +4% on crvUSD / +2-10% on USDT.
- **Materialization-guard scoping:** parity-cube refresh interactions with the proposed `cube_materialization_watermark` table.
- **Cache invalidation (Gilfoyle PR #245):** umbrella `CORE_QUALITY_HUB_TAG` flush layer is independent from this work.

### To gokustats-back-end fleet

- **Active-window hypothesis (gokustats#5564):** separate ingest-side concern.
- **dbt_parity double-fire (gokustats#5562):** independent observation.

---

## §5 — Sequencing recommendation

| Step | Owner | Dispatch shape |
|---|---|---|
| 1 | Chris | Ratify Fork A (H-or-not), Fork B (B1/B2/B3), Fork C (C1/C2/C3), Fork D (D1/D2/D3) |
| 2 | Peter | A1 grep legacy SQL for `'treasury'` usage (gates Fork C resolution) |
| 3 | Bolton (or Peter) | PR 1 — seed migration |
| 4 | Peter (or Samir) | PR 2 — consumer predicate extension on EVM enriched views |
| 5 | Peter / Samir / Bolton | PR 3 — parity cube fold-in. Tri-reviewer routing. |
| 6 | Lumbergh ↔ Erlich-fleet | cross-fleet handshake on hub backend implications |
| 7 | Chris | Phase 1 ETH ratify → Phase 2 expand to other chains |

---

## §6 — Open questions still pending Chris ratify

1. **Fork A** — H option (Hybrid mirror parity_v1 then deprecate legacy) — keep open or close?
2. **Fork B** — B1 vs B2 vs B3 — bootstrap source.
3. **Fork C** — C1 vs C2 vs C3 — terminology consolidation; gated by Peter A1 grep.
4. **Fork D** — D1 vs D2 vs D3 — Phase 1 scope.
5. **Legacy bug fixes** — fix dbt#4567/#4568/#4569 on legacy AND parity, or parity-only (Fork F)?
6. **Cross-VM filter convention parity** — should MoveVM/SVM converge on EVM's post-rename `treasury` convention?
7. **Materialization-guard integration** — does Phase 1 parity cube fold-in coincide with the cube_materialization_watermark layer?

---

## §7 — What this doc DOESN'T cover (out of scope)

- Production-cube methodology decisions (see [`../flavors/`](../flavors/) for `_raw` + `_scrubbed`).
- Per-chain rollout sequencing for non-ETH chains beyond Phase 2 enumeration.
- Active-window ingest investigation.
- Materialization-guard implementation.

---

## §8 — Cross-references

- **[`../rollout_playbook.md`](../rollout_playbook.md)** — operational follow-on for Forks A/B/C/D once ratified.
- [`open_questions.md`](open_questions.md) — open questions register.
- [`../decisions_log.md`](../decisions_log.md) — append-only log.
- [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) — Peter Lens 1 §9 — sources the 4 asymmetries.
- [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) — Bolton refined Option X.
- [`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md) — semantic alignment + Fork A=F rationale.
- [`../nextgen_architecture/rename_history_audit_pending.md`](../nextgen_architecture/rename_history_audit_pending.md) — Fork C gate (Peter A1 grep).
- [`../cross_chain_anchor/`](../cross_chain_anchor/) — sources the parity-shift magnitude estimates.
- [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md) — production-cube `_raw` + `_scrubbed` sequencing (separate from this parity-audit fork enumeration).
