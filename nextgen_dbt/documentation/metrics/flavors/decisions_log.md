# Flavors Design — Canonical Decisions Log

**Status:** comprehensive single source of truth. Self-contained — all decisions explained inline; no external planning doc references.
**Supersedes:** earlier session decisions logs (`../sunset_decisions_log.md` retained for historical reference). This doc is the canonical reference going forward.

## Format

Chronological. Each entry cites PR number(s). Decisions explained inline — no external planning doc references.

---

## 2026-05-17 — USDe / USDT empirical deep-dive (trigger)

(Initial dispatch.) Trigger for the entire flavor design re-think.

USDe + USDT on Ethereum showed structural divergence between legacy `_all` flavor and nextgen production cube. Joanna empirical findings for USDe ETH 2026-05-16:

| Source | Volume native |
|---|---:|
| legacy `fact_ethereum_stablecoin_metrics_all` | 409,803,950 |
| parity cube `parity_agg_daily_token_transfer_metrics` | 409,605,435 |
| legacy `fact_ethereum_stablecoin_metrics_artemis` | 294,510,385 |
| legacy `fact_ethereum_stablecoin_metrics_p2p` | 16,609,245 |
| production cube `agg_daily_token_transfer_metrics` | 578,948,233 |

Key insight: production cube runs +41% higher than legacy `_all` due to `contract_to_contract` flows (Ethena mint/redeem) preserved in nextgen but filtered out by legacy `_all` via `amount_usd > 0`.

USDT ETH 2026-05-16: smaller delta (+2.78%) because USDT is p2p-dominant with less protocol-internal c2c.

**PR #4731** — `trace-contract-pair-upstream` methodology skill shipped from this dispatch.

---

## 2026-05-18 — Design ratification sequence

### Deprecate `_p2p` + `_artemis` intent

Chris signaled intent to deprecate `_p2p` and `_artemis` flavors from production consumption, leaving only one or two surviving production semantics. Specific flavor names ratified in later messages.

### Initial design ask

Three asks: (1) where does legacy `_all` actually flow / is it vestigial; (2) clarify diff naming — is parity vs legacy actually `parity_artemis` vs `legacy_artemis`; (3) end-state recommendation.

*Joanna findings:*
- (1) Legacy `_all` NOT vestigial — consumed via `stablecoin_metrics_automatic_labels` macro → 26 production `ez_*_stablecoin_metrics_by_address_with_labels` models.
- (2) parity vs legacy is `parity_all` vs `legacy_all` (NOT `_artemis`).
- (3) Naming: `_raw` + `_scrubbed`; KILL `_p2p`; retain `_artemis` during migration then kill later.

### Pushback on parity-flavor finding

Chris: "I think parity is a recreation of `_artemis`. Legacy is a selection from `_artemis`. Is that correct?"

*Joanna empirical verification* (USDe ETH 5/16):
- legacy `_all` = $409,803,950 ← exact match to QH `LEGACY_VALUE`
- legacy `_artemis` = $294,510,385 ← -28% smaller than `_all`
- QH `PARITY_VALUE` = $409,605,435 ≈ `_all` (~0.05% off)

**Verdict:** parity cube IS legacy-`_all` recreation, NOT `_artemis`. Hypothesis refuted by empirical. Intra-CEX/MM filter in parity cube feels artemis-flavored but `_all` also has basic legacy filters.

### Ratify: nextgen ONLY builds `all` flavor

Chris: "in nextgen we ONLY want to build the 'all' flavor which is what I think we are doing in parity via conditionals. Confirm?"

*Joanna confirmation:* YES with nuance. Parity cube IS doing conditionals-on-top-of-labeled-view pattern. Production cube is the parallel raw `_all` cube WITHOUT legacy filters. Two `_all`-shaped cubes today; end-state simplification possible.

### Architectural ask: single cube with paired columns

Chris: "Design-wise, can we produce `_raw` and `_scrubbed` versions of the metrics in one swoop, removing the need for the parity cubes? Hypothetically."

*Joanna deep eval:* Three options:
- **Option A (single wide cube with paired CASE-WHEN columns)** — RECOMMENDED. ~50-60% storage reduction; atomic refresh; lower switching cost.
- Option B (two sibling cubes `_raw` + `_scrubbed`) — same compute as today, just renamed.
- Option C (`_raw` cube + `_scrubbed` view) — viable but requires parity cube during cutover.

**Option A ratified.** Trade-offs accepted: wider tables, `status_lg_parity` requires recompute strategy.

### RATIFY: `_scrubbed` semantics

Chris: "`_scrubbed` in nextgen should include ALL filter approaches used in legacy 'all', but no more or no less (nothing from `_artemis` or `_p2p`)."

**Authoritative `_filtered` filter set** (as shipped in `legacy_all_filter.sql`):
1. `coalesce(amount_usd, amount_native) IS NOT NULL AND > 0` (NULL/zero filter — mirrors legacy `stablecoin_metrics_all.sql:16` `transfer_volume > 0`)
2. COALESCE-to-1 for missing prices (legacy `_all` behavior — mirrors `waterfall_stablecoin_prices.sql` `else 1` fallback)

**Self-transfer + intra-CEX exclusion** are NOT inline filters in the `_scrubbed` cube; they enter through the upstream labeled-view `is_*_circulating` flags (Phase 3 Option B two-filter anti-join via `scrubbed_exclusion_contract_types()` + `scrubbed_exclusion_relationship_types()`). The pre-ratify draft of this section listed self-transfer + intra-CEX as cube-level filters; the actual implementation lifted them to the labeled-view layer to centralize them across all consumers (transfer + supply + DAU + tokenholder).

Explicitly NOT in `_scrubbed`:
- NO Ethena `contract_to_contract` removal (that's `_artemis`'s legacy job)
- NO transfer-type subsetting (that's `_p2p`'s legacy job)
- NO MEV / rank-1-collapse exclusion

*Implications:* QH migration axis collapses to one signal (`status_legacy_vs_scrubbed`). `_artemis` + `_p2p` legacy facts retained on disk for historical reference, NOT queried by QH or production. `_raw` has no legacy counterpart by design.

### Docs request

Ship ratified docs at `flavors/`; then en-masse drift review of existing `metrics/` docs.

*Outcome:* **PR #4733** (this PR) ships 5 flavor docs. **PR #4735** ships drift-fix (banners + INDEX + inventory + sunset_decisions_log).

### Empirical inventory ask

Two grep asks: (1) do nextgen cubes produce `_p2p`/`_artemis` variants; (2) does QH query legacy `_p2p`/`_artemis`.

*Outcome:* (1) NO separate materialized cubes. Test-tier branching only (via `compare_stablecoin_volume_for_branch` macro + 27 per-chain test files). (2) YES for `_p2p` (2 QH comparison views + 1 migration-validation view). NO direct queries for `_artemis` (artemis branch in macro routes to `_all`).

Folded into [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) in PR #4735.

### Option B drift-fix ratify

Ratified comprehensive drift fix (2 stale + 9 ratify-link banners) on existing `metrics/` docs.

*Outcome:* PR #4735.

### INDEX.md addition

Nav-pointer `INDEX.md` at metrics/ top level for Engineering team.

*Outcome:* shipped in PR #4735 as [`../INDEX.md`](../INDEX.md).

### Decision log + initial eoa assessment ask

Two asks: (1) compile structured decision log with tg msg IDs; (2) empirical assessment — do we still need `eoa_addresses` join given sunset decisions?

*Joanna initial verdict (WRONG REASONING — superseded by PR #4736):* claimed all 6 eoa joins are KEEP, including supply cube joins (incorrectly classified them as `_scrubbed`-tied). Reasoning errors corrected below.

### Drop `p2p_supply_*` from supply cubes

Chris ratified dropping `p2p_supply_usd`, `p2p_supply_native`, `p2p_holder_count` columns from `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain`. These columns were `_p2p` flavor mirrors (used `is_wallet` from `eoa_addresses` join), inconsistent with the `_p2p` retirement decision.

*Outcome:* **PR #4736** (parallel engineer) implements the drop. Side-effect: resolves A2 4XL parallelism bug.

### Sharper `is_wallet` trace

Chris: "Determine empirically: does `_scrubbed` methodology require `is_wallet`?"

*Joanna empirical re-trace (via `nextgen_dbt/macros/evm/classify_labeled_transfer_type.sql:54-87`):*

`is_wallet` is used by the classification macro to emit **8 of 14 `labeled_transfer_type` values:** `p2p`, `cex_deposit`, `cex_withdrawal`, `cex_internal`, `defi_deposit`, `defi_withdrawal`, `wallet_to_contract`, `contract_to_wallet`. The other 6 labels (`mint`, `burn`, `bridge_transfer`, `defi_internal`, `contract_to_contract`, `uncategorized`) do NOT depend on `is_wallet`.

`is_wallet` is **NOT used in `_scrubbed` METHODOLOGY** — the legacy `_all` filter set uses `from_address != to_address`, sub-category/application ID matching, and amount/NULL checks. None reference EOA distinction.

**However, my initial claim that supply cubes don't use `is_wallet` was also WRONG** — they did for `_p2p` mirror columns. The canonical verdict lives in [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" (per PR #4736 from a parallel engineer): PARTIAL DROP — supply-cube joins tied to `_p2p` mirrors DROP, labeled-view joins KEEP. Both prior verdicts are superseded.

### Deeper wallet-label utilization audit

Chris: given the trust concern with wallet tagging, should we sunset the 8 wallet-dependent labels too?

*Joanna empirical audit:* per-label downstream consumer trace + 3 sunset options ranked by blast radius:
- Option A (no blast): keep all 8 labels, mark "low-trust" — leaves untrusted metrics consumable
- Option B (medium blast, ~50 files): drop all 8 labels; emit `uncategorized` — macro refactor + 4 views + 13 cubes + 75 schema entries + 28 tests
- Option C (low blast, 2-3 PRs): keep labels emitting; drop metric-tier consumers — lowest blast radius, clean rebuild path

Recommendation: **Option C.** Full audit at [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md).

### Durable-source-of-truth docs principle

Ratified principle: docs in dbt repo MUST self-contain decisions. NO links to transient planning docs (lumbergh/planning, joanna/planning, samir/planning, etc.). Re-explain inline or migrate content into the repo.

*Application:* this `decisions_log.md` is self-contained. All other flavor docs (`README.md`, `observed.md`, `filtered.md`, `migration_from_legacy.md`) also self-contained per this principle.

### Option C ratified on wallet label sunset

Chris ratified Option C from the wallet label utilization audit:
- KEEP all 8 wallet-dependent labels EMITTING upstream in `classify_labeled_transfer_type`
- DROP metric-tier consumers: `vw_comparison_*_p2p`, `vw_evm_p2p_transfer_metrics`, `p2p_stablecoin_*` + `artemis_stablecoin_*` entries in `metric_catalog_seed.csv`
- `eoa_addresses` join: stays in 4 labeled views (per PR #4736); fully retiring requires Option B (not pursued)

Rebuild path: when wallet tagging is rebuilt more robustly (regenerated `eoa_addresses` from higher-trust source — Etherscan tags, third-party labeling service), re-introduce metric-tier consumers via standard PR flow.

### Final pass at PR #4733 as canonical reference

Ratified: update the 5 flavor docs to incorporate everything that landed today. Strip external planning doc refs; cite PRs inline. This `decisions_log.md` becomes the comprehensive single source of truth.

*Outcome:* this push.

---

## 2026-05-18 — Mint/burn exclusion for `_scrubbed` DAU + chain-grain transfer (Fork-F-adjacent)

**Trigger:** in-flight PR #4594 (`fix(quality-hub): exclude mint/burn from stablecoin_dau parity arm`). The `/migration-validation/dau` surface was failing on 28/29 days for USDY and 43/68 ETH stablecoins overall. Root cause: parity arm was missing the mint/burn exclusion that legacy's `_metrics_all` table implicitly applies via upstream zeroing.

**Empirical case:**
- Legacy `_all` arm zeros `transfer_volume` for mint/burn rows at `macros/stablecoins/agg_chain_stablecoin_transfers.sql:423-425`, then drops them via `where transfer_volume > 0` at `macros/stablecoins/stablecoin_metrics_all.sql:16`.
- Nextgen `legacy_all_filter.sql` macro mirrors only the surface `> 0` filter on `amount_usd_legacy`, not the upstream zeroing.
- Mint senders (`0x0`) + burn-receiving senders leak through `_scrubbed` aggregations.
- USDY 30-day parity gap = 66 distinct senders pre-fix → 0 post-fix; ETH stablecoin diverging-contract count 43 → 17 (residual 17 are non-mint/burn root causes — universe drift + premint addresses + non-USD-peg pricing; separately tracked).

**Ratified decision:** `_scrubbed` aligns with legacy. Mint/burn rows excluded from DAU + chain-grain transfer aggregations via CASE-WHEN at the consuming aggregation (NOT in the shared `legacy_all_filter` macro). The macro is consumed by parity cubes that need mint/burn rows for `mint_volume_usd` / `burn_volume_usd` per-bucket columns; filtering at the macro layer would zero those columns. Same architectural pattern as `vw_comparison_stablecoin_transfer_volume_all` (which applies `labeled_transfer_type NOT IN ('mint','burn')` at the view layer for analogous reasons).

**Filter location post-cutover**: the mint/burn exclusion moves from the comparison-view layer (current PR #4594 fix surface) INTO the wide cube's `_scrubbed` aggregation CASE-WHEN. Single-cube architecture absorbs it cleanly.

**Semantic tension (durable note)**: minters and burners ARE active addresses on chain — they signal real protocol activity (Tether treasury mint, MakerDAO redeem, sUSDe minting). Legacy convention treats these as mechanical issuer-flow rather than user-activity DAU. The `_scrubbed` flavor inherits legacy convention; if the canonical definition of "active addresses" shifts to include mechanical minters in a future revision, the `_scrubbed` DAU CASE-WHEN should be revisited. For now: `nextgen_scrubbed` excludes; `nextgen_all` includes. Consumers needing "all active addresses including issuers" read `nextgen_all`; consumers needing legacy-equivalent parity read `nextgen_scrubbed`.

**Naming convention ratified alongside this decision**: the three-arm QH migration-validation surface uses `legacy | nextgen_scrubbed | nextgen_all` (NOT `_raw`). The `nextgen_all` arm is what was previously referred to as `_raw` in earlier flavor doc drafts; renamed for clarity that it parallels the legacy `_all` arm in the "no methodology filters" sense. Existing `_raw`-tagged content in the flavor docs will be reconciled to `nextgen_all` in a follow-up sweep — not blocking this PR.

**Deferred follow-up**: PR #4594 explicitly defers premint-sender exclusion ("needs `fact_ethereum_stablecoin_premint_addresses` registered as a `LEGACY_PROD` source"). Whether legacy DAU on ETH/TRON additionally excludes premint senders upstream via the same zeroing mechanism is open. Investigate post-cutover if a residual gap surfaces on premint-active contracts.

*PRs touching this decision:*
- **PR #4594** — comparison-view layer fix (open at the time of this ratify); applies `transfer_category NOT IN ('mint','burn')` to parity arm of `vw_comparison_stablecoin_dau.sql` + `agg_comparison_chain_date.sql`.
- **The wide-cube cutover PR** (sequenced next) — absorbs the filter into the `_scrubbed` aggregation CASE-WHEN at the materialization layer; supersedes #4594's consumer-view fix.

---

## PRs landed (chronological)

| PR | Description |
|---|---|
| **#4724** | D1 dispatch — ETH parity rollout sequencing |
| **#4727** | Bootstrap — legacy dim → nextgen seed migration |
| **#4731** | `trace-contract-pair-upstream` methodology skill |
| **#4733** | This PR — ratified flavor design docs |
| **#4734** | A1 spine bug fix (Peter) — `ROW_NUMBER` PARTITION BY chain corrected; supply rows expand 34x post-merge |
| **#4735** | Drift-fix — banners + INDEX + inventory + sunset_decisions_log for existing `metrics/` directory |
| **#4736** | EOA partial drop — supply cubes drop `is_wallet` join (`p2p_supply_*` columns retired); labeled views keep; side-effect-resolves A2 4XL parallelism bug |
| **#4737** | Closed (no surviving artifact) |
| **#4594** | `nextgen_scrubbed` DAU + chain-grain transfer: `transfer_category NOT IN ('mint','burn')` exclusion applied at consumer-view layer (pre-wide-cube). Mirrors legacy two-step upstream zeroing. Wide-cube cutover absorbs this filter into the `_scrubbed` aggregation CASE-WHEN. |

## Bronze ethereum genesis 7/29 hard-set

`bronze_ethereum_genesis_transactions.sql:47-51` hard-sets date to 2026-07-29 INTENTIONALLY (avoids CoinGecko 7/30 collision; visually identifiable in downstream queries). Documented for future readers — do NOT "fix" this; the date offset is by design.

## Open items still pending Chris ratify

1. **`_scrubbed` COALESCE-to-1 retention** — retain legacy COALESCE-to-1 fallback (matches legacy `_all` output exactly; filter set item #5 in the ratified `_scrubbed` spec) OR drop for cleaner pricing-gap discipline. **Defaulting to RETAIN** — will revisit post-legacy-decom.
2. **Intra-CEX filter scope alignment** — Peter audit pre-cutover. Current parity cube applies "same sub-category + same application" filter (may be broader than legacy `_all`'s tx-level). Empirically within tolerance (~0.05% on USDe ETH 5/16) but worth final diligence.
3. **`status_lg_parity` rename timing in QH** — atomic vs alias approach. Cross-fleet coordination with Erlich frontend.
4. **View-tier refactor** — Bolton GH issue (separate, in flight): tier `vw_evm_token_transfers*` by join-load post in-flight PRs. Follow-up, not blocking.
5. **Wallet-tagging rebuild trigger** — criterion for re-introducing metric-tier consumers of wallet-dependent labels. Recommend: when `eoa_addresses` regeneration ships with documented audit trail (per-address source attribution) — triggers a new ratify pass.

## In-repo cross-references

- [`README.md`](README.md) — overview
- [`observed.md`](observed.md) — `_observed` flavor definition
- [`filtered.md`](filtered.md) — `_filtered` flavor definition
- [`migration_from_legacy.md`](migration_from_legacy.md) — migration sequencing + per-PR breakdown
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical EOA-join verdict (PR #4736)
- [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md) — Option C audit + ratify
- [`../sunset_decisions_log.md`](../sunset_decisions_log.md) — historical sunset log (this `decisions_log.md` is the canonical replacement)
- [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) — empirical inventory of `_p2p`/`_artemis` consumption
- [`../INDEX.md`](../INDEX.md) — engineering team nav-pointer
