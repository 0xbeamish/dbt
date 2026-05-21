# Seed Landscape + Decimals Waterfall

**Status:** Architecture doc — describes current state of the three-tier decimals waterfall and the seed-file landscape that backs it. Captures open design questions alongside the current state; **not a refactor proposal**.

**Audience:** Analysts and operators triaging F2b Quality Hub failures; skill development for `investigate-metric-parity`; future evaluators of whether the seed landscape merits consolidation.

**Scope:** The pricing-surface decimals fallback chain introduced through PR #4906 and the four seed files that contribute to it. Cross-link to the per-flavor framing in `quality_hub_failure_stack_flavors.md` §F2b and the skill phase doc at `.claude/skills/investigate-metric-parity/phases/semantic-classifier.md`.

---

## TL;DR

The pricing-surface emits `amount_native` via a three-tier coalesce:

```
amount_native = transfer_raw_value / pow(10, coalesce(c.enforced_token_decimals, cm.decimals, pc_token.decimals))
```

Each tier sources from a different dim (and a different seed). Each tier has a different SCOPE (per-chain vs per-token) and a different INTERVENTION PATH:

| Tier | Source dim / column | Scope | Seed file(s) | Fix path |
|---|---|---|---|---|
| **Tier 1** | `gold_chains_metadata.enforced_token_decimals` (`c.enforced_token_decimals`) | **Per-CHAIN** — applies to every token on the chain | `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` | Operator sets the column for chains whose token-decimals standard deviates from ERC20 conventions |
| **Tier 2** | `gold_coingecko_token_contracts.decimals` (`cm.decimals`) | **Per-TOKEN** — CG canonical metadata for tokens CG tracks | `dim_chain_contract_addresses_seed.csv` (ADD path) + `coingecko_canonical_overrides_seed.csv` (OVERRIDE path) | Two distinct seeds; choose by gap signature |
| **Tier 3** | `gold_protocol_contracts.decimals` (`pc_token.decimals`) | **Per-TOKEN** — Artemis's own canonical taxonomy | `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` | Operator adds the contract row with full token-level metadata; acts as backstop for CG-absent tokens AND as the canonical taxonomy carrier (asset_class / peg_currency / protocol_code) regardless of CG coverage |

When all three tiers return NULL, `pow(10, NULL) = NULL` propagates: `amount_native` is NULL, `amount_usd` is NULL, and the cube's `SUM(amount_usd) / SUM(supply_usd)` contributes zero for the contract.

The cube cited above is `vw_evm_token_transfers_enriched`; the chain-of-coalesce on the address-balance side (`vw_evm_address_balances_enriched`) is currently two-tier (`coalesce(c.enforced_token_decimals, cm.decimals)`) — the `pc_token.decimals` backstop landed first on the transfers side per #4906. Documented here so future readers don't assume parity; both surfaces benefit from the same tier semantics conceptually.

---

## Tier 1 — Chain-wide enforced decimals

**Source:** `gold_chains_metadata.enforced_token_decimals` (carried through bronze + silver via the chains medallion; column lives on `chains_seed.csv`).

**Scope:** **Per-CHAIN.** Applied to every token contract on the chain regardless of token-level metadata. The pricing surface reads this column from the chain dim joined on `artemis_chain_id`, NOT from any per-token metadata.

**When it's set:** chains whose token-decimals convention deviates from ERC20's 18-default and where the deviation is uniform across the chain's token universe. The column is NULL for most chains (the ERC20 convention is the implicit default; explicit override is only needed when a chain's universe doesn't conform).

**Inspection query.** `SELECT chain, vm_type, enforced_token_decimals FROM GOLD.PROTOCOLS_METADATA.CHAINS_METADATA WHERE is_current = TRUE AND enforced_token_decimals IS NOT NULL`. Empty result set = no chains currently using tier 1.

**Adoption rate.** Currently low — the chains_seed inspection above is the canonical answer to "is this tier earning its place." See open design question (b) below.

**Intervention.** Edit `enforced_token_decimals` in `chains_seed.csv` for the relevant chain row. Re-seed → SCD2 silver regenerates with the new value on the next pipeline tick → downstream cubes pick up via the join on `is_current = TRUE`.

**Gap signature** (F2b-chain-uniform): a Quality Hub FAIL with the symptom "decimals are wrong for ALL tokens on a chain" (every contract on the chain shows the same magnitude error in `amount_native`). Tier 1 is the right intervention because per-token fixes would require N seed-adds where N = the chain's token count; one tier-1 entry closes them all.

---

## Tier 2 — CoinGecko canonical per-token decimals

**Source:** `gold_coingecko_token_contracts.decimals` (`cm.decimals` in the pricing view's CTE).

**Scope:** **Per-TOKEN.** Sourced via CoinGecko's API ingest for tokens CG tracks, then medallion-promoted through bronze → silver → gold. Supplementary alignment + override seeds flank the API ingest.

**Seed semantic — two distinct files, two distinct intents.** The same Tier-2 layer routes through two seeds depending on the gap shape. Disambiguation matters: a row in the wrong seed produces a no-op fix.

### Tier 2 — ADD path

- **Seed file:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/dim_chain_contract_addresses_seed.csv`
- **Schema (representative columns):** `coingecko_token_id, symbol, chain, contract_address, decimals`
- **Semantic:** **Tells CG-side about a token CG would otherwise be silent on for the given `(chain, contract_address)` tuple.** Used when CG's API does not emit a row for the tuple yet Artemis needs the token's canonical metadata routed through the CG layer.
- **Effect:** the seed row joins into `silver_chain_contract_addresses_map`, which then surfaces through `vw_coingecko_token_contracts_canonical` and `gold_coingecko_token_contracts`. Once present, the CG layer treats the contract as a first-class CG-tracked token; `cm.decimals` resolves correctly.

### Tier 2 — OVERRIDE path

- **Seed file:** `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/coingecko_canonical_overrides_seed.csv`
- **Schema (representative columns):** `chain, contract_address, canonical_coingecko_token_id, reason, added_at, added_by`
- **Semantic:** **Corrects CG's mis-classification for a tuple CG already emits.** Used when CG returns a definite-but-wrong `coingecko_token_id` for a `(chain, contract_address)` tuple — wrapped variants tagged as the underlying asset, symbol collisions, multi-coin CG IDs pointing at the wrong token. The canonical example is wrapped-apecoin → apecoin.
- **Effect:** `vw_coingecko_token_contracts_canonical` applies the override at view-time, pinning the canonical `coingecko_token_id` regardless of CG's API-emitted default. Downstream pricing observations route through the corrected coin_id.

### Gap signature disambiguation (Tier 2 sub-routing)

Both seeds live at Tier 2. Both produce the same downstream effect on `cm.decimals` (a populated value that the pricing surface uses). The disambiguation is purely "does CG currently emit anything for this tuple at all":

- **CG emits zero rows for the tuple** → ADD path (`dim_chain_contract_addresses_seed.csv`).
- **CG emits a row but with the wrong `coingecko_token_id`** → OVERRIDE path (`coingecko_canonical_overrides_seed.csv`).

Diagnostic query: `SELECT chain, contract_address, coingecko_token_id FROM GOLD.PROTOCOLS_METADATA.GOLD_COINGECKO_TOKEN_CONTRACTS WHERE LOWER(contract_address) = LOWER('<addr>') AND chain = '<chain>'`. Zero rows → ADD. Rows present with wrong `coingecko_token_id` → OVERRIDE. Rows present with correct `coingecko_token_id` → Tier 2 is fine; investigate other tiers.

---

## Tier 3 — Protocol-contracts per-token backstop + global taxonomy

**Source:** `gold_protocol_contracts.decimals` (`pc_token.decimals`).

**Scope:** **Per-TOKEN.** Sourced exclusively from `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` — there is no CG-API ingest path here; protocol_contracts is Artemis's own canonical taxonomy.

**Two distinct intents share this single seed:**

1. **Decimals backstop for CG-absent tokens.** When Tiers 1 and 2 both return NULL (the token is not on a chain with tier-1 enforcement AND CG does not emit a row for it through either Tier-2 seed path), Tier 3 is the last line of defense. `pc_token.decimals` from the seed row populates `amount_native`. Without this row, the contract's USD aggregates collapse to zero. PR #4906 introduced this tier specifically so that CG-absent stablecoins (M-token, ANGLE_USD, etc.) can pass through the pricing surface correctly.
2. **Global taxonomy carrier — regardless of CG coverage.** `protocol_contracts_seed.csv` also carries Artemis-owned classification columns: `asset_class` (gates the cube's `WHERE token_asset_class = 'stablecoin'` cheat filter), `peg_currency` (drives peg-deviation views), `symbol`, `protocol_code` (issuer attribution for TVL / supply rollups), `contract_type` (issuer / treasury / bridge / etc.). These columns belong to Artemis's own ontology; CG does not emit them. A token CG fully tracks may still need a `protocol_contracts_seed.csv` row to be in scope for asset-class-gated cubes or to attribute to its issuer's rollups.

A single seed-add closes BOTH intents simultaneously when both apply (the common case for CG-absent stablecoins). Even when only intent (1) or only intent (2) is the trigger, the recommended row shape is the full token-level metadata — decimals, symbol, asset_class, peg_currency, protocol_code, contract_type — because the marginal cost of the extra columns is zero and adjacent gaps close for free.

**Gap signatures.**

- **`decimals_fallback_missing` — backstop path** (intent 1 dominant): CG-absent token, USD aggregates collapsing, `pc_token.decimals` NULL because no seed row exists. Fix: add the row with full metadata.
- **F2b-protocol-missing-only** (intent 2 dominant): CG canonical exists (Tier 2 resolves), but the contract is missing from `gold_protocol_contracts` and so escapes `asset_class`-gated cubes or fails to attribute to its issuer. Fix: same seed-add, but the diagnostic surfaces a different symptom (cube absence rather than zero-collapse).

---

## CG-side dual-seed sub-routing (Tier 2 in more detail)

The two Tier-2 seeds (`dim_chain_contract_addresses_seed.csv` ADD vs `coingecko_canonical_overrides_seed.csv` OVERRIDE) sit side by side in `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/`. They share the destination layer (both feed `vw_coingecko_token_contracts_canonical`) but apply at different stages of the silver materialization. Operationally:

| Aspect | ADD seed (`dim_chain_contract_addresses_seed`) | OVERRIDE seed (`coingecko_canonical_overrides`) |
|---|---|---|
| **Trigger** | CG returns no row for the `(chain, contract_address)` tuple | CG returns a row, but with the wrong `coingecko_token_id` |
| **Schema (canonical columns)** | `coingecko_token_id`, `symbol`, `chain`, `contract_address`, `decimals` | `chain`, `contract_address`, `canonical_coingecko_token_id`, `reason`, `added_at`, `added_by` |
| **Where the data goes** | Adds to `silver_chain_contract_addresses_map` (the join base for the CG-canonical view) | Overrides the canonical `coingecko_token_id` at view-time via `vw_coingecko_token_contracts_canonical` |
| **Provenance signal** | `decimals` (or other columns) the operator supplies become the canonical value — no per-row reason captured in the seed schema (provenance lives in PR history) | `reason` + `added_by` columns capture provenance inline |
| **Removability** | Once CG starts emitting a row for the tuple natively, the ADD-seed row becomes redundant; the seed-row decimals competes with CG's emitted decimals in the silver layer | Once CG fixes its mis-classification upstream, the OVERRIDE row becomes redundant; reverting requires removing the seed row |

The duplication is intentional — each seed solves a structurally distinct gap, and conflating them would force a single row to carry both the "CG-silent insertion" semantic and the "CG-wrong override" semantic. Open design question (a) below explores whether the operational cost of two-seed routing exceeds the design benefit of separated intents.

---

## Intervention guidance (narrative form)

Mirrors the decision-tree at `.claude/skills/investigate-metric-parity/decision-tree.md` sub-step e.2 in prose so analysts and operators can read it linearly.

**You see a Quality Hub FAIL with the F2b umbrella signature (nextgen USD aggregate near zero; legacy populated; no upstream pricing-feed lag).** Walk the following routing:

1. **Is the gap chain-wide?** If every token on the chain shows the same magnitude error in `amount_native`, this is F2b-chain-uniform. The fix lives at Tier 1. Edit `enforced_token_decimals` in `chains_seed.csv` for the affected chain. Re-seed; SCD2 silver regenerates; the pricing surface picks up the corrected per-chain default.

2. **Is the gap per-token? Query CG for the contract.** `SELECT chain, contract_address, coingecko_token_id FROM GOLD.PROTOCOLS_METADATA.GOLD_COINGECKO_TOKEN_CONTRACTS WHERE LOWER(contract_address) = LOWER('<addr>') AND chain = '<chain>'`.

3. **CG returns zero rows — token is CG-silent.** This is `decimals_fallback_missing`. **Preferred fix path: Tier 3.** Add a row to `protocol_contracts_seed.csv` with full token-level metadata (decimals, symbol, asset_class, peg_currency, protocol_code, contract_type). The `pc_token.decimals` waterfall closes the decimals gap, AND the adjacent Artemis-taxonomy columns (asset_class, peg_currency, protocol_code) are populated for free in the same row.
   - **Alternative path: Tier 2 ADD.** If the analyst wants CG-side to see the token (e.g., to pick up CG-priced historical observations once the contract is added to CG), add to `dim_chain_contract_addresses_seed.csv`. This routes the token through the CG canonical layer at `cm.decimals` instead of relying on the Tier-3 backstop. Decisive criterion: do we want to teach CG-side or are we OK relying on the Tier-3 fallback? The Tier-3 backstop is the safer default — pricing observations through CG won't materialize until CG itself emits them, so the Tier-2 ADD path doesn't actually unlock pricing data when CG is silent.

4. **CG returns a row with the wrong `coingecko_token_id`** — token is CG-mis-classified. This is F2b-cg-wrong. **Fix path: Tier 2 OVERRIDE.** Add a row to `coingecko_canonical_overrides_seed.csv` pinning the correct `canonical_coingecko_token_id` for the `(chain, contract_address)` tuple. The view-layer override fires immediately; downstream pricing observations route through the corrected coin_id.

5. **CG returns a row with the correct `coingecko_token_id` but the contract is missing from `protocol_contracts_seed.csv`.** This is F2b-protocol-missing-only. The symptom typically isn't a zero-collapse (CG-priced `cm.decimals` works), but the contract may be excluded from `asset_class`-gated cubes or fail to attribute to its issuer. **Fix path: Tier 3 ADD.** Same row shape as `decimals_fallback_missing` — add to `protocol_contracts_seed.csv` with full taxonomy metadata.

6. **In any case**: prefer the FULL metadata row shape over a partial row. A single `protocol_contracts_seed.csv` row carrying every column (not just decimals) closes adjacent gaps (asset_class, peg_currency, protocol_code) in the same PR. Tier-1 and Tier-2 ADD-path edits don't have the same multi-column closure property — they target one column each. The recommendation for the row's column completeness is a Tier-3 affordance, not a general principle.

The slim-slice runbook in `nextgen_dbt/models/metrics/CLAUDE.md` covers the re-mat sequencing after any of the above seed-adds.

---

## Open design questions (current state — not refactor proposals)

These questions are surfaced for future evaluation. They are NOT live proposals; no consolidation is planned at this time. The doc captures them so future contributors can pick them up with full context.

### (a) CG-side dual-seed consolidation — separate vs consolidated

The two CG-side seeds (`dim_chain_contract_addresses_seed.csv` ADD and `coingecko_canonical_overrides_seed.csv` OVERRIDE) share a destination layer and an operator persona. Whether the separation continues to earn its keep is an open question.

**Argument for separation (current state):**
- The two seeds encode structurally distinct gap semantics (CG is silent on a tuple vs CG returns a definite-but-wrong answer for a tuple). Conflating them would force a single row to carry both intents, and a future reader of the seed wouldn't know whether the row was inserted because CG was silent or because CG was overridden.
- The override seed carries explicit provenance columns (`reason`, `added_by`, `added_at`); the ADD seed currently does not. Combining them would force a schema decision about whether provenance is mandatory for ADD entries too.
- The seeds apply at different stages of silver materialization. The ADD seed feeds `silver_chain_contract_addresses_map` (a join input); the OVERRIDE seed applies at the canonical-view layer. Conflating them would require harmonizing the application surface.

**Argument for consolidation (potential future state):**
- Operationally, both interventions route through the same persona (analyst triaging a CG-coverage gap) and the same downstream effect (a corrected `cm.decimals` value through `vw_coingecko_token_contracts_canonical`). Two-seed routing carries a cognitive cost.
- A single seed with an explicit `mode` column (`add | override`) could encode the intent inline and eliminate the seed-routing question for the operator. Each row would carry its own `reason` / `added_by` regardless of mode.

This trade-off is documented for future evaluation; no consolidation is proposed at this time.

### (b) Tier-1 chain-override empirical rate

How often is `enforced_token_decimals` actually set in `chains_seed.csv`? If the column is NULL for every chain, the tier is dead schema — present in the codebase but never invoked, with the operational cost of a coalesce branch and a JOIN that fires on every pricing-view evaluation.

The diagnostic is the inspection query above (`SELECT chain, vm_type, enforced_token_decimals FROM GOLD.PROTOCOLS_METADATA.CHAINS_METADATA WHERE is_current = TRUE AND enforced_token_decimals IS NOT NULL`). If the result is empty, the question becomes: is this tier ever expected to fire, or is its existence vestigial?

Empirically defensible reasons the tier may not fire today but should remain:
- Non-EVM chains with non-standard decimals conventions are on the rollout roadmap; the column is pre-positioned for those chains.
- The tier is cheap (single column on a small dim); the cost of removal exceeds the cost of keeping it.

Empirically defensible reasons the tier might be retired:
- If non-EVM chains uniformly handle decimals at Tier 2 or Tier 3 (via per-token CG metadata or per-token protocol_contracts metadata), Tier 1 may genuinely never fire.

This question is documented for future evaluation. The decision criterion is "did the tier earn its place after N quarters of operation"; a quarterly re-check against the inspection query is the canonical health probe.

### (c) Cognitive cost — three seeds across two directories

Tier 2 ADD and Tier 2 OVERRIDE live in `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/`. Tier 3 lives in `nextgen_dbt/models/dimensions/protocol_contracts/seeds/`. Tier 1 lives in `nextgen_dbt/models/dimensions/chains/seeds/`. An operator triaging an F2b gap must navigate three directories and three seed files (four counting both Tier-2 seeds).

The decision tree in this doc and in `.claude/skills/investigate-metric-parity/decision-tree.md` mitigate the cognitive cost by encoding the routing as a checklist. Whether the routing complexity is unavoidable (structurally distinct semantics demand distinct seeds) or whether a unified intervention surface would reduce error rates is open.

Empirical signal: count of F2b mis-routings in skill iterations + operator-authored PRs over time. If mis-routings continue at a measurable rate after this doc + skill amend land, the cost may justify a unified intervention surface (e.g., a single CLI / dashboard that asks the operator the gap-signature questions and routes to the correct seed automatically). This question is documented for future evaluation; no automation is proposed at this time.

---

## Cross-references

- Flavor taxonomy backing the F2b sub-classifications: `nextgen_dbt/documentation/metrics/quality_hub_failure_stack_flavors.md` §F2b
- Skill phase classifier (uses this routing at iteration time): `.claude/skills/investigate-metric-parity/phases/semantic-classifier.md` §"Reference — seed-file landscape + decimals waterfall (post-#4906)"
- Skill decision-tree (sub-step e.2 routing table): `.claude/skills/investigate-metric-parity/decision-tree.md`
- Decimals-waterfall introduction PR: [#4906](https://github.com/Artemis-xyz/dbt/pull/4906) — adds `pc_token.decimals` as the third fallback in `vw_evm_token_transfers_enriched`
- Chains medallion narrative (Tier 1 source dim): `nextgen_dbt/models/dimensions/chains/README.md` + `nextgen_dbt/models/dimensions/chains/CLAUDE.md`
- CG-token-contracts medallion (Tier 2): `nextgen_dbt/models/dimensions/coingecko/token_contracts/CLAUDE.md`
- Protocol-contracts medallion (Tier 3): `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md`
- Slim-slice runbook (re-mat after seed-add): `nextgen_dbt/models/metrics/CLAUDE.md` §"Slim-slice runbook"

---

## Maintenance

Update this doc when:

- A new tier is added to the decimals waterfall (e.g., a Tier 4 introduced by a future PR).
- One of the three open design questions is ratified (consolidation decision; tier-1 retirement; intervention-surface automation).
- A new seed file enters or leaves the F2b routing surface.
- A new gap signature surfaces that doesn't fit any of the four F2b sub-classifications.

The doc and the linked skill artifacts (classifier phase doc + decision-tree) should move in lockstep — they describe the same routing from three vantage points and must remain coherent.
