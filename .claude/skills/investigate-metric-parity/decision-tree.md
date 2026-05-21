# Decision Tree — Gap Classification Checkpoints

Seven checkpoints (a–g) plus two sub-step additions (re-seed, SCD2 regeneration). Each gap iteration walks the tree once, top to bottom, and lands on exactly one terminal classification that determines the Phase 4 fix shape.

Read this file in conjunction with `SKILL.md` Phase 3 and `multi-operator-mode.md`.

---

## Checkpoint (a) — Gap is visible

**Inputs:** Quality Hub UI tile shows `fail` or `warn`, OR a direct Snowflake query against `agg_comparison_chain_contract_date` returns rows where `status_legacy_vs_scrubbed` (headline) or `status_legacy_vs_raw` (diagnostic) is non-pass.

**Standard pull (top-N by relative diff):**

```sql
SELECT block_date, chain, contract_address, metric,
       legacy_value, nextgen_scrubbed_value, nextgen_raw_value,
       rel_diff_legacy_vs_scrubbed, status_legacy_vs_scrubbed
FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE
WHERE status_legacy_vs_scrubbed IN ('fail', 'warn')
  AND run_date = (SELECT MAX(run_date) FROM CORE.QUALITY_HUB.AGG_COMPARISON_CHAIN_CONTRACT_DATE)
  AND block_date >= DATEADD('day', -7, CURRENT_DATE)
ORDER BY rel_diff_legacy_vs_scrubbed DESC NULLS LAST
LIMIT 50;
```

**Exit condition:** at least one (chain, contract, metric) tuple selected for iteration. Below: the standard tuple is `(chain, contract_address, metric)` with the most recent block_date as the timestamp anchor.

**Skip rule:** if `status_legacy_vs_scrubbed = 'info'` (one of legacy_value / nextgen_scrubbed_value is NULL), the gap may be a coverage gap not a methodology gap. Check via `vw_migration_validation_coverage_shape` (or the per-contract drill) — coverage gaps go through a different sub-flow that's out of scope for this skill (route to the investigator + use `vw_migration_validation_legacy_vs_raw_agreement` and the upstream pipeline trace).

---

## Checkpoint (b) — Trace upstream

For the selected tuple, walk both legacy AND nextgen paths back to the raw data source. Record file:line evidence at each layer. Two parallel traces:

### Legacy path

Common shape for stablecoin transfer-side metrics:

```
LEGACY_PROD.fact_<chain>_stablecoin_metrics_all      (source registered in legacy_sources.yml)
  ← stablecoin_metrics_all.sql macro
      (applies "transfer_volume > 0" filter; legacy _all arm semantic)
  ← agg_chain_stablecoin_transfers.sql macro
      (zeroes transfer_volume for mint/burn rows; tags is_mint / is_burn)
  ← fact_<chain>_stablecoin_transfers (chain-specific fact)
      ← raw chain transfer events
```

Common shape for stablecoin supply / tokenholder-count metrics:

```
LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver
  ← ez_<chain>_stablecoin_metrics_by_address_with_labels
      ← stablecoin_metrics_automatic_labels.sql macro
          (applies premint/bridge zeroing via CASE WHEN against
           fact_<chain>_stablecoin_premint_addresses + _bridge_addresses)
      ← fact_<chain>_stablecoin_balances
          ← stablecoin_balances.sql macro
              (forward-fill via recursive date_range CTE + LAST_VALUE IGNORE NULLS)
          ← fact_<chain>_address_balances_by_token (Flipside source)
```

Record at each step: which macro applies which filter, which fact table is the row source, what the row count + sum look like for the affected contract on the affected date.

### Nextgen path

```
agg_daily_evm_token_transfer_metrics OR agg_daily_evm_token_supply (the cube)
  ← legacy_all_filter.sql macro
      (CTE wrapper; emits `amount_usd_legacy = COALESCE(amount_usd, amount_native)`)
  ← vw_evm_token_transfers_labeled OR vw_evm_address_balances_enriched
      (enriched view — joins canonical CG mapping + protocol_contracts crosswalk
       + applies is_circulating_for_this_token__scrubbed via NOT EXISTS anti-join
       against gold_protocol_contracts_token_relationships)
  ← fact_evm_token_transfers OR fact_evm_address_balances
      ← fact_evm_decoded_events ← Gold per-chain models ← raw on-chain transfer events
```

Record at each layer: cube column values for the affected contract+date, labeled view row count, scrubbed-vs-raw delta on the cube, NOT EXISTS anti-join membership for the affected addresses, raw transfer event count.

**Exit condition:** both paths walked to the raw data layer; quantitative numbers captured at each layer; the "first layer where legacy and nextgen diverge" is identified.

**Empirical floor:** every layer call should be verified with a `SELECT COUNT(*) ...` or `SELECT SUM(...) ...` against prod, not assumed. Trace papers from prior investigations may be stale; the on-disk SQL is the only authoritative source.

---

## Checkpoint (c) — Explain the delta driver

State, in one paragraph, what causes legacy and nextgen to produce different values for the affected (chain, contract, metric). The explanation must be **complete enough that another engineer could reproduce the divergence empirically from the trace alone**.

Common delta drivers (not exhaustive):

| Driver | Signal | Owner of fix |
|---|---|---|
| Different raw balance source | Goldsky-derived balance ≠ Flipside-derived balance; surfaces as `supply_usd_raw` divergence even before any scrubbing | Source/upstream owner; may not be fixable in dbt at all |
| Asymmetric scrubbing — legacy zeroes an address that nextgen doesn't | Legacy `fact_<chain>_stablecoin_premint_addresses` / `_bridge_addresses` has rows that the nextgen crosswalk lacks (or vice versa) | Dim-row gap — proceed to checkpoint (e) |
| Pricing-layer divergence | `amount_usd` is NULL on nextgen because cgid resolution fails; legacy's price-correction seed handles the rename | Categorization gap — proceed to checkpoint (f); or cgid override seed |
| Mint/burn semantic | Legacy's `transfer_volume > 0` filter drops mint/burn rows via upstream zeroing; nextgen's `_scrubbed` should mirror this but a CASE WHEN was missed | Logic gap — proceed to checkpoint (d) |
| Universe filter mismatch | Legacy `fact_<chain>_stablecoin_metrics_all` includes a contract that nextgen `WHERE token_asset_class='stablecoin'` excludes (because the dim hasn't classified it as a stablecoin yet) | Dim-row gap OR categorization gap — checkpoint (e) or (f) |
| Forward-fill regression | Cube emits NULL on quiet days for state metrics (supply, holder_count) | Logic gap — proceed to checkpoint (d). Canonical state-metric forward-fill shape: cube-internal LEAD partition over `(artemis_chain_id, address, contract_address)` ordered by `block_date`, joined against a date_spine via a half-open `[valid_from, valid_to_exclusive)` interval predicate, with `COALESCE(LEAD(...), '9999-12-31')` so the last activity row's balance forward-fills indefinitely. Regression is usually an `INNER JOIN` to the activity stream missing in favor of the spine-joined interval lookup; or a date_spine bound that doesn't cover the snapshot window. |

**Exit condition:** the delta driver is named, the layer where it originates is identified, and the path forward is one of (d) / (e) / (f) / (g) below. If the driver requires more than one downstream classification, walk each in turn — the same iteration may touch both a dim-row gap AND a categorization gap if a new vocabulary value is needed AND a row uses it.

---

## Checkpoint (d) — Logic gap?

The methodology applied in nextgen differs from legacy in a way that causes the divergence, AND the difference is at the macro / view / cube layer (not the dim layer).

**Examples:**

- Nextgen `_scrubbed` cube applies the `_all` filter set but is missing the mint/burn exclusion that legacy `_all` applies via upstream `transfer_volume = 0` zeroing.
- Comparison view re-derives DAU from the labeled view but should be sourcing from the materialized address-metrics cube.
- Forward-fill missing on a state metric cube where it should be present.

**Fix shape:** edit the cube SQL, the comparison view SQL, or the macro that emits the filter. PR + dbt-logic review + cost review if it touches a TB-scale cube.

**Refuse if** the fix is a `coalesce(...)` wrapper, a `qualify row_number()` de-dupe at the mart layer, or a downgrade of a failing test severity. Those are symptom patches, not root-cause fixes. See the parent CLAUDE.md "Root cause, never symptom" section.

**Exit condition:** PR drafted with the cube/view/macro change. Logic-gap iterations bypass checkpoints (e), (f), and (g) — the fix lands at the code layer, not the dim layer.

---

## Checkpoint (e) — Dimension-row gap?

The nextgen pipeline is structurally correct but missing dim rows that would close the gap. Common shapes:

- A treasury / bridge / premint address that legacy zeroes is absent from `protocol_contracts_token_relationships_seed.csv`.
- A contract present in legacy's `fact_<chain>_stablecoin_metrics_all` is missing from `protocol_contracts_seed.csv` (so the nextgen pipeline's `WHERE token_asset_class='stablecoin'` filter excludes it).
- A cgid override needed in `coingecko_canonical_overrides_seed.csv` to disambiguate a contract's pricing route.

**Fix shape:** add row(s) to the appropriate seed CSV. The dim-propagation chain runs automatically post-seed-merge.

### Sub-step e.0 — External artifact lookup (when needed)

If the seed-row fix requires an artifact you cannot verify from in-warehouse data + repo source alone (an address, a cgid, a token decimals value, a label from a protocol's transparency doc), flag `needs external research` in the Phase 2 return. The orchestrator will fire the Researcher persona (Phase 2.5; see `phases/researcher.md`) before reaching Pause 1.

The Researcher requires **at least 2 independent corroborating sources** for any recommended artifact, drawn from:

- **On-chain precedent** (in-warehouse `GOLD.EVM.VW_ADDRESS_BALANCES_ENRICHED` query): does the candidate address actually hold the token in question, at what magnitude?
- **Codebase precedent** (grep the seed files): is the candidate address already tagged for a related token / role (e.g. a multi-token treasury that's already tagged for one issuer's other token)?
- **External transparency** (WebSearch + WebFetch): does the issuing project's published attestation / reserve disclosure list the candidate address?

The magnitude check is load-bearing: the Phase 1 gap magnitude (e.g. "+16.2% supply, ~$535M") should match the on-chain balance at the candidate address within reasonable tolerance. If the candidate covers only a portion of the gap, the Researcher flags partial-ness and the iteration may need additional addresses surfaced.

If the artifact is already empirically obvious from in-warehouse data (e.g. the top-balance address for a low-holder contract is unambiguously the treasury), Phase 2 can skip the `needs external research` flag and the orchestrator fires Phase 3 directly without spawning Phase 2.5.

### Sub-step e.1 — Re-seed

```bash
cd ~/dbt/nextgen_dbt
dbt seed --select <seed_name> --target prod
```

The seed file is `CREATE OR REPLACE TABLE` materialization — the new row enters the bronze layer on the next pipeline tick (or immediate via a manual `dbt run --select +bronze_<dim>` if the slim-slice flow is being driven manually).

### Sub-step e.2 — SCD2 regeneration

```bash
dbt run --select +gold_<dim> --target prod
```

`+gold_<dim>` runs the full bronze → silver → gold chain. Silver applies SCD2 windowing (LEAD/LAG-based `effective_start_ts` / `effective_end_ts`), gold MERGEs on `change_id`. New seed row gets a fresh SCD2 history starting from `effective_start_ts = current_timestamp`. Historical SCD2 rows are preserved per the retire-flag pattern in `nextgen_dbt/models/dimensions/CLAUDE.md`.

Five seeds to keep straight, organized by the three-tier decimals waterfall in the pricing surface (`coalesce(c.enforced_token_decimals, cm.decimals, pc_token.decimals)` — Tier 1 chain-wide, Tier 2 CG canonical per-token, Tier 3 protocol-contracts per-token; the relationships seed for `issuer_relationship_missing` — formerly F2c — sits adjacent to the waterfall). The seed routing must match the gap signature — pointing the Author at the wrong seed produces no-op PRs. Full architecture narrative + open design questions live in `nextgen_dbt/documentation/metrics/nextgen_architecture/seed_landscape_decimals_waterfall.md`.

> **Label note.** The table and diagnostic-walk below use the `F2b-*` and `F2c` decoder-ring labels (defined in the `quality_hub_failure_stack_flavors.md` dual mapping table). They sit under the renamed `chain_contract_identity_missing` umbrella (`F2b-*` family) and `issuer_relationship_missing` (`F2c`); rename of the sub-codes is deferred pending follow-up.

| Tier / F2b sub-classification | Seed | Gold table / view | When to use (gap signature) |
|---|---|---|---|
| Tier 1 — F2b-chain-uniform | `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` (column: `enforced_token_decimals`) | `gold_chains_metadata` | **Decimals wrong for ALL tokens on a chain.** The chain's token-decimals convention deviates from ERC20's 18-default UNIFORMLY across its token universe and the chain's `enforced_token_decimals` is NULL. Per-CHAIN scope; one entry replaces N per-token entries. NULL for most chains today (open design question — see architecture doc). |
| Tier 2 ADD — `decimals_fallback_missing` (alternative path) | `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/dim_chain_contract_addresses_seed.csv` | `vw_coingecko_token_contracts_canonical` (feeds it via `silver_chain_contract_addresses_map`) | **CG-side is silent on the tuple and we want to teach CG-side.** Use only when surfacing the token through the CG canonical layer is the explicit goal. The Tier 3 backstop (see below) is the safer default — Tier 2 ADD doesn't actually unlock pricing data until CG itself emits observations for the contract. |
| Tier 2 OVERRIDE — F2b-cg-wrong (= F2a) | `nextgen_dbt/models/dimensions/coingecko/token_contracts/seeds/coingecko_canonical_overrides_seed.csv` | `vw_coingecko_token_contracts_canonical` | **CG emits a row for the tuple but with the wrong `coingecko_token_id`.** Wrapped variants tagged as the underlying asset, symbol collisions, multi-coin CG IDs pointing at the wrong token. Single row per `(chain, contract_address)` with the explicit `canonical_coingecko_token_id`, `reason`, `added_by`. View-layer pin fires on the next pipeline tick. |
| Tier 3 — `decimals_fallback_missing` (preferred) + F2b-protocol-missing-only | `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` | `gold_protocol_contracts` | **Backstop for CG-absent tokens AND Artemis global-taxonomy carrier.** Use when (a) CG returns zero rows for the tuple and the `pc_token.decimals` backstop is the only available rescue (`decimals_fallback_missing` — the post-#4906 waterfall), or (b) CG resolves correctly but the contract is missing from `gold_protocol_contracts` so `asset_class`-gated cubes exclude it (F2b-protocol-missing-only). In both cases the recommended row is the FULL token-level metadata (decimals, symbol, asset_class, peg_currency, protocol_code, contract_type) — a single Tier-3 row closes adjacent gaps simultaneously. |
| Adjacent (not part of the decimals waterfall) — F2c | `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv` | `gold_protocol_contracts_token_relationships` | **Missing (address, token) relationship** — treasury, bridge, peg-stability-mechanism, premint. Symptom: nextgen over-counts vs legacy because the NOT EXISTS anti-join in `vw_evm_address_balances_enriched` doesn't fire for the (address, token) pair. F2c precedent: XAUt/Tether-treasury (PR #4877). |

Diagnostic walk shape (run these in order for a nextgen-≈-0 / legacy-populated symptom):

1. **Chain-wide check (Tier 1).** Does the symptom affect every token on the chain? `SELECT chain, vm_type, enforced_token_decimals FROM GOLD.PROTOCOLS_METADATA.CHAINS_METADATA WHERE chain = '<chain>' AND is_current = TRUE`. Chain-wide AND `enforced_token_decimals IS NULL` → F2b-chain-uniform.
2. **CG-trackedness check (Tier 2 vs Tier 3 boundary).** `SELECT chain, contract_address, coingecko_token_id FROM GOLD.PROTOCOLS_METADATA.GOLD_COINGECKO_TOKEN_CONTRACTS WHERE LOWER(contract_address) = LOWER('<addr>') AND chain = '<chain>'`. Zero rows → `decimals_fallback_missing` (preferred Tier 3 fix). Rows with wrong `coingecko_token_id` → F2b-cg-wrong (Tier 2 OVERRIDE). Rows with correct `coingecko_token_id` → continue.
3. **Protocol-taxonomy-only check.** Contract resolves at Tier 2 but missing from `gold_protocol_contracts` → F2b-protocol-missing-only (Tier 3 ADD).

The full prose intervention guidance + the open design questions ("is Tier 1 earning its place," CG-side dual-seed consolidation evaluation, cognitive-cost framing) live in the architecture doc cross-referenced above.

### Sub-step e.3 — Slim-slice re-mat

Once the dim is rebuilt, the slim-slice runbook in `nextgen_dbt/models/metrics/CLAUDE.md` covers the rest: re-run core/evm with `fully_backfill_contracts`, re-run the 6 contract-grain cubes, re-run the Quality Hub SSOT.

The bridge mechanism (`_sc_detected_contracts`) auto-detects the new dim row via the `run_stablecoin_detection` macro's watermark check — but pass `fully_backfill_contracts=['<address>']` explicitly to force the bridge to include the contract regardless of dim watermark state.

**Exit condition:** seed PR open with the new row(s); semantic review confirms the `relationship_type` / `contract_type` / `asset_class` choice. Categorization decisions are checkpoint (f) — they may need to be made in the same PR.

---

## Checkpoint (f) — Categorization gap?

The dim has the right rows but the categorization is wrong, OR the vocabulary doesn't have a value that fits.

Two sub-cases:

### f.1 — Existing row, wrong category

A dim row exists but its `contract_type`, `relationship_type`, or `asset_class` doesn't match the actual on-chain semantic. Example: a bridge contract tagged as `treasury` when its actual role is `bridge`.

**Fix shape:** edit the existing seed row. Same re-seed + SCD2 regen flow as checkpoint (e.1)/(e.2). The new SCD2 version supersedes the prior one; consumers reading `is_current = TRUE` see the corrected value on the next pipeline tick.

**Semantic review required.** Re-categorizing changes the downstream anti-join / classification behavior across every consumer of the dim. Semantic-reviewer's lane.

### f.2 — Vocabulary doesn't fit

The on-chain semantic is real but the existing enum values don't cover it. Example: a new pattern of address that's neither `token_issuer_held` nor `token_bridge_lock` nor `token_wrap_mint` nor `token_collateral_circulating` but doesn't fit any of those cleanly.

**Fix shape:** extend the vocabulary per the governance protocol in `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md`. Adding a new `relationship_type` value requires:

1. Directionality declaration (which column is the agent, which is the subject)
2. Plain-English read pattern (one sentence the reviewer can validate against the row at hand)
3. Per-flavor inclusion decision (for every existing flavor — `_scrubbed`, `_all`, future `_strict` — explicitly state inclusion / exclusion)
4. Suffix discipline (`_held` / `_lock` / `_mint` / `_noncirculating` default to excluded under `_scrubbed`; `_circulating` defaults to NOT excluded)
5. Backfill strategy (if existing crosswalk rows should reclassify to the new value)

This is heavyweight. Multi-file PR touching seed schema accepted_values, schema.yml tests at every layer, the per-flavor exclusion macros, the design doc at `documentation/metrics/protocol_contracts_unified_design.md`, and the per-dim CLAUDE.md vocabulary table.

**Exit condition (f.1):** edited row in the appropriate seed, with semantic review. Same SCD2 propagation as (e).

**Exit condition (f.2):** vocabulary-extension PR drafted with all touchpoints, ratify trail captured. Vocabulary changes are decision-pause moments — they should not be unilateral.

---

## Checkpoint (g) — Universe expansion?

The contract is structurally absent from the nextgen pipeline because a gate macro or source filter excludes it. Not a dim-row gap (the row may be present in `gold_protocol_contracts` but the pipeline isn't processing the contract).

**Examples:**

- A new chain landed in `evm_chains_config()` but hasn't yet been added to `metrics_enabled_chains()` — the cubes default-restrict to ETH-only and skip the new chain's contracts.
- A contract has `asset_class != 'stablecoin'` in the dim but the cube's `WHERE token_asset_class = 'stablecoin'` cheat filter (Phase 1 only) skips it. Fix is to flip the asset_class (checkpoint f.1) OR drop the cheat filter (Phase 3+).
- A contract is in the source labeled view but the `token_transfers_enabled_chains()` gate hasn't been opened for its chain.

**Fix shape:** open the gate. Then re-mat. Use the slim-slice path scoped to the affected chain via `only_run_chains`, with `fully_backfill_chains` if the gate change requires historical replay.

**Exit condition:** gate-macro edit landed; slim-slice rebuild covers the now-included contracts; Quality Hub SSOT re-mat surfaces the new (chain, contract) rows.

---

## Terminal classifications + Phase 4 routing

After walking checkpoints (d) → (g), each iteration lands on exactly one terminal classification (or a small composition if multiple are needed):

| Terminal | Phase 4 path | Worker (primary) |
|---|---|---|
| (d) Logic gap | Edit cube/view/macro; PR; dbt-logic review; cost review | Cube author (`multi-operator-mode.md` §cube-author) |
| (e) Dim-row gap | Add seed row(s); re-seed; SCD2 regen; slim-slice re-mat | Investigator (e.g. analyst) authors PR; semantic review on category choice |
| (f.1) Wrong category | Edit seed row; re-seed; SCD2 regen; slim-slice re-mat | Semantic-classifier (`multi-operator-mode.md` §semantic-classifier) |
| (f.2) New vocabulary | Multi-file PR per governance protocol | Semantic-classifier + ratify chain |
| (g) Universe expansion | Edit gate macro; slim-slice with `fully_backfill_chains` | Cube author + slim-slice operator |

Composite iterations (one gap requires both checkpoint (e) AND (f) — e.g. add a new row AND extend the vocabulary to a value the new row uses) are valid; bundle into a single PR with explicit ordering in the description.

---

## Anti-patterns — refuse these

- **Patching the comparison view** (`vw_comparison_stablecoin_*`) with a `coalesce(legacy_value, nextgen_value)` or a `WHERE ... NOT NULL` filter to hide the failing rows. The Quality Hub surface is honest by design — silencing the alert at the view layer is worse than the alert.
- **Downgrading the test severity** (`severity=warn` instead of `severity=error`, or removing a `not_null` test) to clear CI. If the test catches real bad data, the data or upstream is broken; fix that.
- **Hard-coding expected values** in tests to match broken reality (e.g. asserting that nextgen_scrubbed_value = 3.23B when legacy says 2.71B). The test exists to catch the drift; rewriting it papers over the bug.
- **Catching-and-swallowing exceptions** in seed-load or cube-run scripts to make a failing seed silently pass. Failed seed = broken dim = downstream chain breaks; investigate.
- **Building a parallel cube** when the existing cube grain already covers the metric (the SSOT discipline from #4559). Re-point the consumer to the SSOT instead of materializing the same data twice.

---

## Cross-references

- `worked-example-xaut-treasury.md` — end-to-end walkthrough of a checkpoint (e) iteration (treasury address missing from crosswalk; one-row seed PR; slim-slice re-mat; Quality Hub gap closes)
- `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` — `relationship_type` vocabulary + governance protocol for checkpoint (f.2)
- `nextgen_dbt/models/dimensions/CLAUDE.md` — SCD2 retire-flag pattern (relevant when a checkpoint (f.1) re-categorization wants to retire the prior row rather than overwrite)
- `nextgen_dbt/documentation/metrics/flavors/scrubbed.md` — `_scrubbed` methodology + the `reserve_address_exclusion` umbrella (treasury / bridge / peg_stability_mechanism / premint; key for checkpoint (d) logic-gap classification)
- `nextgen_dbt/documentation/metrics/quality_hub_failure_stack_flavors.md` — flavor taxonomy backing the checkpoint (e) routing; `chain_contract_identity_missing`'s four-way sub-classification (chain-uniform / cg-silent / cg-wrong / protocol-missing-only) is the canonical reference for the gap-signature-driven seed-routing in sub-step e.2
- `nextgen_dbt/documentation/metrics/nextgen_architecture/seed_landscape_decimals_waterfall.md` — three-tier decimals waterfall + four-seed landscape + intervention guidance + open design questions (current state + open questions, NOT a refactor proposal)
- `phases/semantic-classifier.md` — "Reference — seed-file landscape + three-tier decimals waterfall (post-#4906)" section; the classifier phase walks this routing before recommending a terminal-(e) fix
