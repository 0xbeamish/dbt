# Next steps — all potential paths post-Phase 2 audit

**Purpose:** enumerate ALL POTENTIAL next steps for the legacy → parity methodology audit. Awaiting Chris ratify on which to fire. No pre-decisions; every defensible option is surfaced for his call.

**Source:** Chris tg 3521 ("the doc should make it clear as to what the next steps are — all potential ones"); the four-lens BOTREPORTs (Peter Lens 1, Bolton Lens 2, Joanna Lens 3, Samir Lens 4 not yet landed); cross-fleet conversations across Lumbergh dispatch chain.

This doc is **append + ratify-evolving** — as Chris locks each fork, the locked path is bolded; the rejected options stay listed for audit; rationale moves to [`../decisions_log.md`](../decisions_log.md).

---

## §1 — Implementation forks (the load-bearing decisions Chris ratifies)

Four forks. Each can be resolved independently — but **Fork B (bootstrap source) depends on Fork C (terminology audit)** outcome, so C is on the critical path.

### Fork A — M/F/H synthesis (Mirror / Fix-on-Fold-in / Hybrid)

Per Peter's asymmetry verification (`~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-legacy-archaeology-peter.md` §9) + Chris tg 3505/3507/3509 ratification chain. See [`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md) §6.

| Option | Shape | Status |
|---|---|---|
| **(M) Mirror Verbatim** | parity cube JOINs `fact_<chain>_stablecoin_premint_addresses` + `bridge_addresses` at runtime; legacy semantics replicated bit-for-bit including known asymmetries (sei / avalanche / polygon / arbitrum). | **REJECTED** per Chris tg 3507 — couples nextgen runtime to legacy dim; preserves legacy bugs |
| **(F) Fix-on-Fold-in** | seed-PR migration from legacy dim → nextgen `gold_protocol_contracts` + cube applies via dim JOIN; nextgen-native; 4 known asymmetries fixed in the migration step. | **PRIMARY PATH** per Chris ratify chain — Bolton refined Option X operationalizes this |
| **(H) Hybrid** | ship parity_v1 mirroring legacy verbatim FIRST, then deprecate legacy + migrate to F-shape in a separate workstream. | **HOLD OPEN** — not the primary path but not foreclosed; relevant if Chris wants a phased compat-bridge before the full nextgen-native migration |

Fork A is the most-locked of the four; M is out, F is in, H is parked.

### Fork B — Bootstrap data source (open)

How do the EVM premint/bridge rows get populated in `gold_protocol_contracts`? Per Bolton refined Option X §5 ([`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md) §5).

| Option | Shape | Pros | Cons |
|---|---|---|---|
| **(B1) Legacy dim as one-time seed input** | sweep the 19 legacy `fact_<chain>_stablecoin_*_addresses` tables (17 chains per Joanna Lens 3 inventory) → bulk migration into nextgen `protocol_contracts_seed.csv` rows with `contract_type='premint'` or `'bridge'` | Fast bootstrap; captures existing legacy coverage in one sweep; auditable diff against legacy | Inherits legacy's asymmetries (sei/avalanche/polygon/arbitrum); couples nextgen to a legacy snapshot |
| **(B2) Scratch-curate nextgen-native** | operator curates each premint/bridge row in nextgen seed based on current on-chain + protocol knowledge; no legacy ref | Clean architecture; no legacy coupling; opportunity to fix the 4 asymmetries during curation | Slow bootstrap; per-protocol research overhead; v1 ship risks under-coverage |
| **(B3) Hybrid — bootstrap from legacy + fix-on-fold-in for the 4 known asymmetries** | seed-PR migrates from legacy dim + corrects sei/avalanche/polygon/arbitrum during the migration commit | Fast bootstrap + clean architecture in one PR; the 4 asymmetries become Fork F's first deliberate-divergence wins | Marginally more PR review attention than B1; requires Chris ratify on each asymmetry correction |

**Lumbergh's lean (per dispatch CTA, NOT a decision):** B3 — captures coverage fast + corrects known bugs in one pass.

Fork B sequencing dependency: **Fork C (terminology audit) must resolve first.** If C2 outcome (consolidation) lands, B becomes label-only migration. If C3 outcome (schema disambiguation) lands, B requires schema work alongside data migration.

### Fork C — Terminology audit (per Chris tg 3510 rename history recall)

Per Bolton [`../nextgen_architecture/rename_history_audit_pending.md`](../nextgen_architecture/rename_history_audit_pending.md). Chris recalled renaming `premint` → `treasury` historically on nextgen; cross-VM filter divergence reflects partial-rename state.

| Option | Shape | Pros | Cons |
|---|---|---|---|
| **(C1) Functionally equivalent for parity, keep enum distinct in schema** | leave `treasury` + `premint` + `bridge` all valid in `contract_type` enum; consumer predicate treats them uniformly via `IN ('treasury','bridge','premint')`. Schema-level distinction preserved for analyst fidelity | Lean (no schema change); aligns with the Lens 2 Option X refined recommendation; preserves analyst-facing semantic information | Doesn't resolve the post-rename ambiguity in legacy; readers still need to know `treasury` on EVM ≈ `premint` elsewhere |
| **(C2) Consolidate to single `contract_type` value** | drop one of `premint` / `treasury` from the enum (likely keep `treasury` since post-rename EVM convention); re-classify all rows of the dropped value to the kept one | Eliminates ambiguity at the cost of analyst-facing semantic information | Information loss; downstream consumers that distinguish premint-style (e.g., "address received initial supply") from treasury-style (e.g., "protocol-owned holding") lose the data |
| **(C3) Schema disambiguation — new value or new column** | EITHER add a `premint_treasury` hybrid value to disambiguate the post-rename collapsed cases, OR keep `contract_type` coarse-grained + use `contract_subtype` to encode the sub-semantic (e.g., `subtype IN ('reserve','minter','protocol_owned_liquidity')`). | Most semantic precision; preserves all 3 conceptual distinctions explicitly | Most work; schema change + downstream consumer updates; risk of over-engineering |

**Sequencing:** Peter A1 grep ([`../nextgen_architecture/rename_history_audit_pending.md`](../nextgen_architecture/rename_history_audit_pending.md) §2 — A1) of legacy SQL for `'treasury'` usage gates this fork.

- If A1 finds zero legacy `treasury` references → C1 is the obvious low-cost path.
- If A1 finds legacy `treasury` as a synonym for `premint` → C1 still likely correct; rename was bidirectional.
- If A1 finds legacy `treasury` with a DIFFERENT semantic → C3 is needed.

### Fork D — Phase 1 implementation scope

How wide is the first migration?

| Option | Shape | Trade-off |
|---|---|---|
| **(D1) ETH-only first** | Phase 1 covers Ethena MintingV2 + 17 ethereum premint addresses + USDT bridges (9 bridge addresses); other chains follow in Phase 2 sweep | Tightest blast radius; fastest dispatch; ETH is the densest surface so most-impactful per LOC. Defer non-ETH risk |
| **(D2) ETH + arbitrum (biggest non-ETH single-asymmetry impact)** | Phase 1 + 1a covers ETH AND arbitrum bridge ($3.75B fake supply, $6.52B/mo fake transfer on USDC) | Captures the biggest discrete asymmetry win; bigger PR but tied to a known load-bearing dollar impact |
| **(D3) ETH + all 17 chains in one shot** | full migration in Phase 1; all premint/bridge rows from legacy dim into nextgen seed; one big PR | Largest blast radius; if anything breaks across non-ETH chains discovery is harder; chain-rollout risks accumulate |

**Lumbergh's lean (per dispatch CTA, NOT a decision):** D1 — ETH first, then sweep. The arbitrum-bridge win in D2 is tempting but lifts Phase 1 into a 2-chain scope; D1 + a Phase 1a arbitrum follow-up captures the same value without scope-creep on the first cut.

---

## §2 — Concrete implementation PRs (post-ratify dispatch list)

Given Fork A=F (locked), the implementation work decomposes into 3 PRs per chain. Below shows the ETH-first shape (Fork D1).

### PR 1 — Seed migration (Fork B implementation)

- **File:** [`../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`](../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv)
- **Scope:** add 17 ethereum premint rows + 9 ethereum bridge rows (Joanna Lens 3 inventory). Plus the Ethena MintingV2 single-row reclassification ([`../nextgen_architecture/ethena_mintingv2_misclassification.md`](../nextgen_architecture/ethena_mintingv2_misclassification.md)).
- **Per-row attribute:** correct `protocol_code` (e.g., `'ethena'`, `'tether'`, `'curve'`), `contract_type='premint'` or `'bridge'` per Fork C resolution, `contract_subtype='minter'` (or matching value per [`../nextgen_architecture/schema.md`](../nextgen_architecture/schema.md) `contract_subtype` enum).
- **Estimated LOC:** ~30-50 (26 ethereum dim rows × few columns + the reclassification).
- **Reviewer routing:** Porter (dbt logic — seed migration mechanical check); Joanna optional spot-review on per-contract `protocol_code` mapping.
- **Cross-fleet implications:** none direct; the seed update flows through silver SCD2 + retire-flag pattern (post-PR #4516) cleanly.
- **Conditional on Fork C:** if C1 → use `contract_type='premint'` for premint rows + `'bridge'` for bridge rows. If C2 → use `contract_type='treasury'` for both. If C3 → use the disambiguated value/subtype combo.

### PR 2 — Consumer predicate extension (Fork F operationalize)

- **Files:**
  - [`../../models/core/evm/vw_evm_token_transfers_enriched.sql`](../../models/core/evm/vw_evm_token_transfers_enriched.sql) — 4 sites at lines 87, 96, 123, 129.
  - [`../../models/core/evm/vw_evm_address_balances_enriched.sql`](../../models/core/evm/vw_evm_address_balances_enriched.sql) — 1 site at line 64.
- **Scope:** extend EVM enriched view predicate from `IN ('treasury', 'bridge')` to `IN ('treasury', 'bridge', 'premint')` at the 5 sites. Brings EVM to MoveVM/SVM convention.
- **Estimated LOC:** ~10 across 2 files.
- **Reviewer routing:** Porter (dbt logic); Joanna optional sanity on the labeled_transfer_type cascade impact.
- **Cross-fleet implications:** none breaking. Predicate extension is additive. No contract violation on `gold_protocol_contracts` (additive enum use). Downstream consumers see new `is_supply_increase_release` / `is_supply_decrease_deposit` flags for newly-classified premint rows.
- **Conditional on Fork C:** if C2 (consolidation) → predicate stays as `IN ('treasury', 'bridge')` since `premint` is dropped. If C1 or C3 → extend to include premint.

### PR 3 — Parity cube fold-in (Fork F core)

- **Files:**
  - [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql)
  - [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_address_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_address_metrics.sql)
  - [`../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain_token.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain_token.sql)
- **Scope:** add a CASE-WHEN supply-zeroing layer + transfer mint/burn tagging that JOINs to `gold_protocol_contracts` and treats `contract_type IN ('treasury', 'bridge', 'premint')` as the predicate. Mirrors legacy `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39` (supply path) + `macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425` (transfer path). Apply the BSC-USD1 hardcoded exemption (per Peter §2 Consumer A).
- **Estimated LOC:** ~60-100 across 3 cubes (case-when + dim JOIN + exemption + per-branch dispatch).
- **Reviewer routing:** Porter (dbt logic — parity-cube semantic correctness); Peter (legacy-archaeology sanity); Bolton (semantic-layer review on the JOIN predicate consistency).
- **Cross-fleet implications:** comparison-view consumers (`vw_comparison_stablecoin_*`) will see drift reduction on the affected metrics post-fold-in. Hub backend may want pre-warning that parity values shift by ~+12% on USDe / +4% on crvUSD / +2-10% on USDT. Worth a cross-fleet sync with Erlich-fleet before merge.

### PR 4 (Phase 1a, optional) — arbitrum bridge correction

- **Scope:** add arbitrum bridge row to seed (single contract `0xaf88d065e77c8cc2239327c5edb3a432268e5831` / bridge address `0x2df1c51e09aecf9cacb7bc98cb1742757f163df7`) + the 1-row arbitrum bridge dim from legacy.
- **Reason:** captures the biggest discrete asymmetry win ($3.75B fake supply, $6.52B/mo fake transfer) without expanding Phase 1's blast radius beyond ETH.
- **Trigger:** Chris ratify on Fork D2 (ETH + arbitrum scope).

### PR 5 (Phase 2, follow-up) — non-ETH chain sweep

- **Scope:** sweep the 16 non-ETH chains in Joanna Lens 3 inventory; mirror their legacy premint/bridge dims into nextgen seed.
- **Sequencing:** after Phase 1 ETH ships clean and validates.
- **Per-chain PR or batched PR:** Chris call. Batched is faster; per-chain isolates blast radius.

---

## §3 — Adjacent legacy bug fixes (already filed, await ratify)

Three dbt issues filed by Peter's Lens 1 asymmetry verification. Each can be (a) fixed on the legacy side AND folded corrected into parity (Fork H direction), or (b) left buggy in legacy + parity fixes via Fork F (parity > legacy on these axes by design). Decision tied to Fork A H-or-not.

| Issue | Asymmetry | Impact | Fix-or-not (per Fork A) |
|---|---|---|---|
| **dbt#4567** | arbitrum bridge dim only consumed by bridge-supply silver (not labels or transfers macros) | **$3.75B fake supply + $6.52B/mo fake transfer volume on USDC** | If F → fix in parity cube only (Fork F PR 4); leave legacy buggy. If H → fix legacy AND parity. |
| **dbt#4568** | avalanche + polygon premint dim in labels-macro elif but not transfers-macro elif | ~$361M/mo fake transfer volume on avalanche USDT; latent on polygon | Same dispatch logic; smaller dollar impact than #4567 |
| **dbt#4569** | sei premint dim not in labels-macro elif (only in transfers) | $897 fake supply (minor, but live) | Same; cleanup-priority |

**Recommended sequencing:** ratify Fork A H-or-not first; then decide whether each of #4567/#4568/#4569 stays open as a legacy-fix or closes as parity-only-fix.

---

## §4 — Cross-fleet asks

### To Erlich-fleet (hub backend + UI)

- **Pre-warn on parity value shifts:** post-Fork F merge, parity-side stablecoin_transfer_volume_all drops by structural ~+12% on USDe / +4% on crvUSD / +2-10% on USDT. Comparison-view consumers will see drift narrow toward 0. Hub backend / Lens UI may want a banner or release-notes entry signaling the methodology change.
- **Materialization-guard scoping:** Bolton's parallel scoping doc (`~/farm-artemis-data/lumbergh/planning/2026-05-14-materialization-guard-scope-bolton.md`) flagged the hub-backend partition-boundary question. Parity-cube refresh interactions with the proposed `cube_materialization_watermark` table: should the parity cubes participate in Phase 1 of the watermark layer, or land independently? Cross-link required.
- **Cache invalidation (Gilfoyle PR #245):** the umbrella `CORE_QUALITY_HUB_TAG` flush layer is independent from this work (HTTP-cache-level, not data-layer). No overlap expected; confirm pre-merge.

### To gokustats-back-end fleet

- **Active-window hypothesis (gokustats#5564):** separate ingest-side concern; parallel investigation. May surface independent drift contributions that confound this audit's empirical magnitude readings; cross-reference but do not block.
- **dbt_parity double-fire (gokustats#5562):** independent observation; orchestration-layer issue; no overlap with parity-cube semantic work here.

---

## §5 — Sequencing recommendation (Lumbergh's lean, NOT a Chris-ratified decision)

| Step | Owner | Dispatch shape |
|---|---|---|
| 1 | Chris | Ratify Fork A (H-or-not), Fork B (which of B1/B2/B3), Fork C (which of C1/C2/C3), Fork D (which of D1/D2/D3) |
| 2 | Peter | A1 grep legacy SQL for `'treasury'` usage (gates Fork C resolution). Per [`../nextgen_architecture/rename_history_audit_pending.md`](../nextgen_architecture/rename_history_audit_pending.md) §2-A1. ~15-30min. |
| 3 | Bolton (or Peter) | PR 1 — seed migration (Fork B implementation per the ratified option). |
| 4 | Peter (or Samir) | PR 2 — consumer predicate extension on EVM enriched views (Fork F operationalize). |
| 5 | Peter / Samir / Bolton | PR 3 — parity cube fold-in (Fork F core). Tri-reviewer routing. |
| 6 | Lumbergh ↔ Erlich-fleet | cross-fleet handshake on hub backend implications (parity value shifts + materialization-guard interaction + cache invalidation overlap check). |
| 7 | Chris | Phase 1 ETH ratify → Phase 2 expand to other chains (Fork D progression: D1 → D2 → D3 as Phase 2). |

This sequencing assumes Fork A=F (already locked). If H is reconsidered, steps 3-5 also need legacy-side PRs in parallel.

---

## §6 — Open questions still pending Chris ratify

Each of these is a fork-resolution awaiting Chris's call. Cross-linked from [`open_questions.md`](open_questions.md).

1. **Fork A** — H option (Hybrid mirror parity_v1 then deprecate legacy) — keep open or close as not-primary-path?
2. **Fork B** — B1 vs B2 vs B3 — bootstrap source.
3. **Fork C** — C1 vs C2 vs C3 — terminology consolidation; gated by Peter A1 grep.
4. **Fork D** — D1 vs D2 vs D3 — Phase 1 scope.
5. **Legacy bug fixes** — fix dbt#4567/#4568/#4569 on legacy AND parity, or parity-only (Fork F)?
6. **Cross-VM filter convention parity** — should MoveVM/SVM converge on EVM's post-rename `treasury` convention, or stay with their current `premint`? (Independent of Fork C; affects only the consumer-predicate alignment).
7. **Materialization-guard integration** — does Phase 1 parity cube fold-in coincide with the cube_materialization_watermark layer (Bolton's parallel scoping doc), or sequence after?

---

## §7 — What this doc DOESN'T cover (out of scope)

- **Production-cube methodology decisions.** Per Chris's commentary that nextgen-new diverges from legacy "by design frequently" + the implementation-path Lens 4 (Samir, pending), what nextgen-new (the non-parity production cube) does with premint/bridge is a separate downstream decision. The legacy → parity story (this doc) is independent from the legacy → nextgen-new story.
- **Per-chain rollout sequencing for non-ETH chains beyond Phase 2 enumeration.** Phase 2's "ETH + 16 chains" is one batch; the actual per-chain dispatch shape (parallel vs sequential vs per-VM batched) is a Phase 2 detail.
- **Active-window ingest investigation (gokustats#5564).** Separate ingest-layer concern; cross-reference only.
- **dbt_parity double-fire (gokustats#5562).** Orchestration-layer concern; independent.
- **Materialization-guard implementation.** Bolton's parallel scoping (`~/farm-artemis-data/lumbergh/planning/2026-05-14-materialization-guard-scope-bolton.md`) is its own design dispatch; this doc references the cross-fleet sync requirement but doesn't enumerate its implementation paths.

---

## §8 — Cross-references

- **[`../rollout_playbook.md`](../rollout_playbook.md) — operational follow-on for Forks A/B/C/D once ratified.** Per-chain playbook for the seed PR + parity-cube fold-in sequence. Operationalizes Option F (Fork A) + B1 (Fork B) + C5 (Fork C) + D1 (Fork D) — see [`../decisions_log.md`](../decisions_log.md) 2026-05-14 entries.
- [`PLACEHOLDER.md`](PLACEHOLDER.md) — synthesis (post-all-4-lenses).
- [`open_questions.md`](open_questions.md) — open questions register (this doc's Fork enumeration cross-links here).
- [`../decisions_log.md`](../decisions_log.md) — append-only log; as Chris ratifies each fork, the locked decision lands here.
- [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) — Peter Lens 1 §9 (PLACEHOLDER, Lens 1 fold-in pending) — sources the 4 asymmetries + dbt#4567/#4568/#4569 origin.
- [`../nextgen_architecture/option_x_recommendation.md`](../nextgen_architecture/option_x_recommendation.md) — Bolton refined Option X (3 → 4 parts).
- [`../nextgen_architecture/treasury_premint_semantic_alignment.md`](../nextgen_architecture/treasury_premint_semantic_alignment.md) — semantic alignment + Fork A=F lockup rationale.
- [`../nextgen_architecture/rename_history_audit_pending.md`](../nextgen_architecture/rename_history_audit_pending.md) — Fork C gate (Peter A1 grep).
- [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md) (PLACEHOLDER, Lens 3 fold-in pending) — sources the parity-shift magnitude estimates in §4 cross-fleet ask.
- `~/farm-artemis-data/lumbergh/planning/2026-05-14-materialization-guard-scope-bolton.md` — Bolton parallel scoping; cross-fleet ask in §4.
- Source: Chris tg 3521 enumerate-all-next-steps request.
