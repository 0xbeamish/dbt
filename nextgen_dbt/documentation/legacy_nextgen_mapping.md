# Legacy ↔ NextGen Mapping (Stablecoin Metrics)

**Last updated:** 2026-05-14 (§10a item #8 + §12 update + §15 cross-fleet treasury/premint mapping — Samir); 2026-05-04 (engineer veracity pass — Peter)
**Owner:** ZJ + Kaviish (validators)
**Source of truth for parity tests:** `nextgen_dbt/macros/tests/compare_stablecoin_volume_for_branch.sql`

This doc maps every stablecoin metric the team produces from the legacy table to its NextGen source(s), with the join key, branch semantics, and tolerances used by the parity test suite. Use it for:

- Onboarding new analysts to the NextGen stablecoin model
- Triaging parity-test failures (every failure row carries a `metric` + `branch`; cross-reference here)
- Auditing customer-facing metric definitions before publish
- Adding new metric families (append a row; update the parity macro accordingly)

---

## 1. Canonical legacy tables

Legacy ships two per-branch fact families consumed by parity tests, plus one historical artemis fact that is **not** consumed (the artemis branch comparison reads `_all` instead — see §4 row note + macro comment in `compare_stablecoin_volume_for_branch.sql`).

| Branch | Legacy fact path | Notes |
|---|---|---|
| `all` | `LEGACY_PROD.fact_<chain>_stablecoin_metrics_all` | broadest aggregate; mint/burn excluded upstream via `transfer_volume > 0` |
| `p2p` | `LEGACY_PROD.fact_<chain>_stablecoin_metrics_p2p` | legacy p2p applies tx-level cex_filter + contract-address NOT-IN exclusion (per `dbt/macros/p2p/p2p_stablecoin_transfers.sql`) |
| `artemis` | reads `_all` (NOT `fact_<chain>_stablecoin_metrics_artemis`) | legacy artemis carries a rank-1-per-tx collapse intentionally deprecated by nextgen per §A1; the loose 30% directional tolerance absorbs the structural divergence |

| Field | Value (shared shape across `_all` + `_p2p`) |
|---|---|
| **Grain** | `(date, from_address, contract_address)` |
| **Key columns** | `date`, `contract_address`, `from_address`, `stablecoin_transfer_volume`, `stablecoin_daily_txns` |
| **Coverage** | 26 chains (see "Chain coverage" below) |
| **Limitations** | (1) does not split mint/burn from transfers — all flow into one `stablecoin_transfer_volume` column. (2) the `_artemis` legacy fact's rank-1-per-tx collapse is deprecated by nextgen — so the artemis parity row compares nextgen-artemis vs legacy `_all` with a loose 30% directional band, not a 1:1 fact-to-fact compare. (3) `unique_senders` derived via `count(distinct from_address)` — at the per-branch fact for `p2p`, at `_all` for the other branches.

**Per-branch source switch (#4163, merged 2026-04-30):** prior to #4163 the macro read `_all` for ALL branches, comparing nextgen p2p subset against legacy all-fact — a structural mismatch that produced ~-65% nx-under-lg drift on ETH p2p (see `planning/2026-04-30-eth-parity-deepdive.md` §Q1). Post-fix the macro reads the per-branch legacy fact, restoring apples-to-apples for the all/p2p pairs.

## 2. NextGen sources

| Path | Materialization | Grain | Schema |
|---|---|---|---|
| `GOLD.EVM.VW_TOKEN_TRANSFERS_LABELED` | view (chains to `vw_token_transfers_enriched`) | one row per transfer | columns include `block_date`, `chain`, `contract_address`, `amount_usd`, `amount_native`, `token_asset_class`, `token_peg_currency`, `labeled_transfer_type`, `from_address`, `to_address`, `from_category_id`, `from_sub_category_id`, `from_application_id` (and `to_*` mirrors) |
| `CORE.METRICS.PARITY_DAILY_TOKEN_TRANSFER_METRICS` (alias of `parity_agg_daily_token_transfer_metrics`) | incremental cube (delete+insert) | `(block_date, artemis_chain_id, contract_address, token_asset_class, labeled_transfer_type)` | sum-additive metrics post-legacy-filters: `transfer_volume_usd`, `transfer_count`, `mint_volume_usd`, `burn_volume_usd`, `release_volume_usd`, `deposit_volume_usd` |
| `CORE.METRICS.DAILY_TOKEN_TRANSFER_METRICS` (alias of `agg_daily_token_transfer_metrics`) | incremental cube (delete+insert) | same grain as parity sibling | same shape as parity sibling but **NOT used by parity tests** — production cube applies "raw flow" semantics (no legacy filters); parity tests read the parity cube instead |

**Parity-cube C-redesign (2026-05-04, Chris ratify msgs 1840-1869):** parity cubes (`parity_agg_daily_token_*`) read C (canonical pricing — same `vw_evm_token_transfers_labeled` as production, post-#4236) and apply legacy CALCULATION METHODOLOGY (NULL/zero filter, COALESCE-to-1 for missing stablecoin prices, self-transfer filter, intra-CEX/intra-MM exclusion same-app pairs only) inline at the cube layer. Compared in tests against legacy `fact_<chain>_stablecoin_metrics_*` directly. Production cubes stay nextgen-correct ("raw flow" — no legacy filters baked in) and are NOT the source for parity tests. See `~/farm-artemis-data/peter/planning/2026-05-04-parity-cube-c-redesign.md` for the full design rationale.

**Why two sources (parity cube + labeled view):** `unique_senders` (a `COUNT(DISTINCT)`) is *not* sum-additive across `labeled_transfer_type` rows — a sender active in both `p2p` and `cex_deposit` on the same date+contract would double-count if summed from the cube. So distinct counts read from the labeled view at the legacy grain (with the same legacy methodology filters applied inline). Sum-additive metrics read from the parity cube for performance.

## 3. Branch semantics

NextGen ships three branches of every stablecoin metric. Definitions live in `nextgen_dbt/models/metrics/cubes/__stablecoin_metric_branches.md`.

The "Source" column below describes where parity tests read from. Production cube semantics are equivalent on the labeled_transfer_type filter axis but with NO additional legacy filters (production = "raw flow"; parity = "raw flow + legacy methodology").

| Branch | Source path (parity tests) | Filter (parity test query layer) | Semantic |
|---|---|---|---|
| `all` | parity cube + labeled view | `labeled_transfer_type NOT IN ('mint','burn')` | Every transfer of a stablecoin contract; the broadest aggregate |
| `p2p` | parity cube + labeled view | `labeled_transfer_type IN ('p2p', 'cex_deposit', 'cex_withdrawal')` per ratify §2.4 — legacy p2p includes single-leg cex flows; intra-CEX same-app pairs already excluded at the parity cube CTE layer | Sybil-resistant subset INCLUDING single-leg cex flows; matches legacy `p2p_stablecoin_transfers` macro |
| `artemis` | labeled view only | `coalesce(from_category_id,'') != 'mev' AND coalesce(to_category_id,'') != 'mev'` AND NOT two-sided `from_sub_category_id IN ('cex','market_maker') AND to_sub_category_id IN ('cex','market_maker')` with same non-null `application_id`; mint/burn excluded from volume | Curated organic-economic-activity definition; expected to *exceed* legacy volume by the non-max-collapse delta |

**Parity cube CTE-layer filters (universe-wide, applied across all branches):**
- COALESCE-to-1 for missing stablecoin prices (`amount_usd_legacy = coalesce(amount_usd, amount_native)`)
- NULL/zero amount filter (`amount_usd_legacy IS NOT NULL AND amount_usd_legacy > 0`)
- Self-transfer filter (`from_address != to_address`)
- Intra-CEX/intra-MM exclusion (same-app pairs only — same-`application_id` cex/market_maker pairs)

These mirror the legacy macros (`p2p_stablecoin_transfers.sql:18,111`, `waterfall_stablecoin_prices.sql:39`, legacy `intra_cex_tx_filter`). See parity cube SQL files for source-of-truth references on each filter.

### 3a. labeled_transfer_type accounting per branch

The canonical 14-value enum (post-PR #4111, per `__stablecoin_metric_branches.md`):

`p2p`, `cex_deposit`, `cex_withdrawal`, `cex_internal`, `defi_deposit`, `defi_withdrawal`, `defi_internal`, `bridge_transfer`, `mint`, `burn`, `contract_to_contract`, `wallet_to_contract`, `contract_to_wallet`, `uncategorized`

| labeled_transfer_type | `all` (cube) | `p2p` (cube) | `artemis` (view) |
|---|---|---|---|
| `p2p` | INCLUDED | INCLUDED | INCLUDED (subject to artemis category filters) |
| `cex_deposit` | INCLUDED | excluded | INCLUDED unless two-sided intra-CEX with same `application_id` |
| `cex_withdrawal` | INCLUDED | excluded | INCLUDED unless two-sided intra-CEX with same `application_id` |
| `cex_internal` | INCLUDED | excluded | excluded for same-entity flows (same non-null `application_id`); cross-entity `cex_internal` (different `application_id` on each side, e.g., Binance → Coinbase) still appears in artemis |
| `defi_deposit` | INCLUDED | excluded | INCLUDED |
| `defi_withdrawal` | INCLUDED | excluded | INCLUDED |
| `defi_internal` | INCLUDED | excluded | INCLUDED |
| `bridge_transfer` | INCLUDED | excluded | INCLUDED |
| `mint` | excluded (tracked separately as `mint_volume_usd`) | excluded | excluded |
| `burn` | excluded (tracked separately as `burn_volume_usd`) | excluded | excluded |
| `contract_to_contract` | INCLUDED | excluded | INCLUDED |
| `wallet_to_contract` | INCLUDED | excluded | INCLUDED |
| `contract_to_wallet` | INCLUDED | excluded | INCLUDED |
| `uncategorized` | INCLUDED | excluded | INCLUDED (should be empty in steady state) |

**CEX flow delta (per Chris's msg 1805):** the 3 cex_* values land in `all` but not `p2p`, and land in `artemis` only when not two-sided same-`application_id`. Legacy's per-branch facts apply their own CEX semantics (legacy `_p2p` excludes CEX flow upstream via the `intra_cex_tx_filter` macro; legacy `_all` includes it). Divergence on cex flow is therefore expected when comparing nextgen vs legacy at the row-level if either side reclassifies a flow that the other classifies oppositely; the parity test surfaces these as `volume_relative` failures and the labeled_transfer_type breakdown above is the first thing to inspect.

**market_maker cascade residual (post-#4125):** PR #4125 fixed the `cex_*` classification (it now reads `artemis_sub_category_id = 'cex'`, so cex_deposit / cex_withdrawal / cex_internal emit correctly), but the equivalent fix has NOT yet shipped for `market_maker` flows. MM transfers therefore still cascade into `p2p` (and into `all`) as if they were ordinary peer-to-peer transfers. Until the follow-up fix lands, expect a residual nextgen-over-legacy bias on the `p2p` and `all` branches proportional to MM activity on the chain.

## 4. Metric mapping table — what to query, how to compare

Use this when an analyst asks "how do I get metric X for chain Y" or when triaging a parity failure.

### Stablecoin transfer volume (USD)

| Branch | Legacy expression | NextGen expression | Join key | Tolerance |
|---|---|---|---|---|
| `all` | `SUM(stablecoin_transfer_volume) FROM fact_<chain>_stablecoin_metrics_all GROUP BY date, contract_address` | `SUM(CASE WHEN labeled_transfer_type NOT IN ('mint','burn') THEN transfer_volume_usd END) FROM agg_daily_token_transfer_metrics WHERE chain='<chain>' GROUP BY block_date, contract_address` | `chain + lower(contract_address) + block_date` | **0.1% relative** |
| `p2p` | `SUM(stablecoin_transfer_volume) FROM fact_<chain>_stablecoin_metrics_p2p GROUP BY date, contract_address` (per-branch legacy fact, post-#4163) | `SUM(CASE WHEN labeled_transfer_type = 'p2p' THEN transfer_volume_usd END) FROM agg_daily_token_transfer_metrics` | same | **0.1% relative** |
| `artemis` | `SUM(stablecoin_transfer_volume) FROM fact_<chain>_stablecoin_metrics_all` (legacy `_artemis` rank-1-collapse intentionally bypassed; compare against `_all` with loose tolerance) | `SUM(CASE WHEN labeled_transfer_type NOT IN ('mint','burn') THEN amount_usd END) FROM vw_evm_token_transfers_labeled WHERE chain='<chain>' AND token_asset_class='stablecoin'` + MEV/intra-CEX exclusion | same | **30% relative**, directional (only flag `nextgen < legacy`) |

### Stablecoin transfer count

| Branch | Legacy expression | NextGen expression | Join key | Tolerance |
|---|---|---|---|---|
| `all` | `SUM(stablecoin_daily_txns) FROM fact_<chain>_stablecoin_metrics_all` | `SUM(transfer_count)` from cube with same filter as volume | same | **0 absolute** (strict) |
| `p2p` | `SUM(stablecoin_daily_txns) FROM fact_<chain>_stablecoin_metrics_p2p` (per-branch legacy fact, post-#4163) | cube with `labeled_transfer_type='p2p'` | same | **0 absolute** |
| `artemis` | `SUM(stablecoin_daily_txns) FROM fact_<chain>_stablecoin_metrics_all` (compare against `_all`; legacy `_artemis` count is rank-1-collapsed) | `COUNT(*)` over labeled view rows passing the artemis filter | same | **30% relative**, directional |

### Stablecoin unique senders

| Branch | Legacy expression | NextGen expression | Join key | Tolerance |
|---|---|---|---|---|
| `all` | `COUNT(DISTINCT from_address) FROM fact_<chain>_stablecoin_metrics_all` | `COUNT(DISTINCT from_address) FROM vw_evm_token_transfers_labeled WHERE chain=... AND token_asset_class='stablecoin' AND labeled_transfer_type NOT IN ('mint','burn')` | same | **`max(0.01% relative, 1 absolute)`** — the ±1 floor accommodates day-boundary dedup-timing differences |
| `p2p` | `COUNT(DISTINCT from_address) FROM fact_<chain>_stablecoin_metrics_p2p` (per-branch legacy fact, post-#4163) | same labeled view with `labeled_transfer_type='p2p'` | same | same |
| `artemis` | `COUNT(DISTINCT from_address) FROM fact_<chain>_stablecoin_metrics_all` (compare against `_all`; legacy `_artemis` rank-1 collapse drops senders) | `COUNT(DISTINCT from_address)` from labeled view passing artemis filter | same | same, directional |

### Mint volume (USD)

| Branch | Legacy expression | NextGen expression | Join key | Tolerance |
|---|---|---|---|---|
| All branches | **0** (legacy has no mint split — `lg_mint_volume_usd = 0` everywhere) | `SUM(CASE WHEN labeled_transfer_type='mint' THEN transfer_volume_usd END)` from cube; or `SUM(CASE WHEN labeled_transfer_type='mint' THEN amount_usd END)` from view (artemis) | same | **0.1% relative** but *suppressed* during dual-run unless `legacy_value > 0` (avoids noise from the legacy-zero baseline) |

### Burn volume (USD)

Same shape as mint volume. Tolerance: 0.1% relative, suppressed when `legacy_value = 0`.

---

## 5. Stablecoin universe

| Side | Source | Filter |
|---|---|---|
| **NextGen universe** | `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS` | `asset_class = 'stablecoin' AND is_current = TRUE` (per `get_stablecoin_contracts(chain)` macro) |
| **Legacy universe** | distinct `contract_address` in `fact_<chain>_stablecoin_metrics_all` over a 7-day lookback | implicit via the legacy fact |

A divergence between the two universes (`stablecoin_universe_drift.sql`) is a structural problem, not a numeric one — see §6.

## 6. Universe drift test

`nextgen_dbt/tests/metrics/stablecoin_universe_drift.sql` reports `(chain, set_origin, contract_address)` for any contract present in only one of the two sets.

- `set_origin='legacy_only'` — legacy tracks a contract NextGen doesn't classify as stablecoin. Possible causes: missing protocol_contracts seed row, asset_class mismatch (e.g., gold tokens classed `rwa` not `stablecoin`), pending dim sync after a deprecation.
- `set_origin='nextgen_only'` — NextGen has a stablecoin classified before legacy seeds catch up.

Expected state: small symmetric differences (dim lags legacy by ~1 week on deprecations; leads by ~1 week on new listings). Large or asymmetric drift gates the §1.7 cutover.

**Known false-positive sources to filter when triaging:**

- Chain-name renames in protocol_contracts (e.g., `near → near-protocol`, `ton → toncoin` per PR #4084) — universe_drift hardcodes legacy chain names; until the test is updated, expect noise on those chains.
- Gold-token classification mismatch (legacy stablecoin vs nextgen rwa) — 12 contracts will show as `legacy_only`.

## 7. Chain coverage

Parity tests run against 26 chains. Universe drift runs against the same set.

EVM (19): arbitrum, avalanche, base, bsc, celo, ethereum, hyperevm, kaia, katana, linea, mantle, monad, optimism, plasma, polygon, sei, sonic, tempo, tron (vm_type=evm in chains_seed)
SVM (1): solana
MoveVM (2): aptos, sui
Other (4): near (as `near-protocol`), ton (as `toncoin`), stellar, ripple

Total: 26 chains. Cross-reference: the hard-coded list in `nextgen_dbt/tests/metrics/stablecoin_universe_drift.sql` (lines 60-64) is the authoritative inventory; per-chain test files at `nextgen_dbt/tests/metrics/compare_<chain>_stablecoin_volume.sql` mirror it 1:1.

Per-chain test file: `nextgen_dbt/tests/metrics/compare_<chain>_stablecoin_volume.sql` — instantiates the macro three times (one per branch).

## 8. How to run the parity sweep

```bash
cd ~/dbt/nextgen_dbt && source syncenv

# Full sweep across all 26 chains × 3 branches × 5 metrics = 390 comparisons
dbt test -s tag:legacy_comparison_stablecoins \
  --vars '{"run_legacy_comparison": true}' --target prod

# Universe drift (cheap, 1 query)
dbt test -s tag:universe_drift \
  --vars '{"run_legacy_comparison": true}' --target prod

# Single chain, faster iteration
dbt test -s compare_ethereum_stablecoin_volume \
  --vars '{"run_legacy_comparison": true}' --target prod
```

Tests are `severity: warn` during dual-run; flip to `error` at legacy decommission per plan §1.7 step 7.

## 9. Failure schema

Every failure row from a parity test carries:

| Column | Meaning |
|---|---|
| `chain` | the chain name |
| `branch` | `all`, `p2p`, or `artemis` |
| `block_date` | the date of the failing comparison |
| `contract_address` | lower-cased contract on which the metric diverged |
| `metric` | one of `transfer_volume_usd`, `transfer_count`, `unique_senders`, `mint_volume_usd`, `burn_volume_usd` |
| `nextgen_value` | the value computed from NextGen source |
| `legacy_value` | the value computed from legacy fact |
| `abs_diff` | `abs(nextgen_value - legacy_value)` |
| `rel_diff` | `abs_diff / greatest(abs(nextgen_value), abs(legacy_value))` |
| `tolerance_threshold` | the relative tolerance applied (e.g., 0.001 for `all` volume) |
| `severity_hint` | one of `volume_relative`, `count_absolute`, `count_relative`, `distinct_count_with_floor`, `volume_relative_legacy_zero` |

## 10. Triage playbook

For every failure row, classify into one of:

| Classification | Indicator | Action |
|---|---|---|
| **Real divergence** | Persistent across multiple days, large `abs_diff`, no obvious upstream cause | File investigation issue with chain/branch/metric/sample |
| **Universe drift** | The contract appears in the universe drift output for the same chain | Fix protocol_contracts (add missing row or correct asset_class) |
| **Known tolerance** | `artemis` branch with `nextgen > legacy` and within 30% relative | Expected — directional check suppresses these |
| **Day-boundary dedup** | `unique_senders` with `abs_diff = 1` | Expected — covered by ±1 absolute floor |
| **Mint/burn legacy-zero** | `mint_volume_usd` or `burn_volume_usd` failing with `legacy_value = 0` | Expected — suppressed by `lg_*_volume_usd > 0` filter |

The full operational triage runbook lives at `nextgen_dbt/documentation/operations/parity_failures_slack_triage.md`.

### 10a. Known parity-drift items under investigation (as of 2026-05-04)

These are specific instances of "Real divergence" Chris flagged for active investigation (msg 1805). When triaging a parity failure, check whether the symptom matches one of these before filing a new investigation issue.

| # | Symptom | Likely classification | Status |
|---|---|---|---|
| 1 | **CEX flow delta** — divergence concentrated on `cex_deposit` / `cex_withdrawal` / `cex_internal` rows; legacy `_p2p` excludes upstream via `intra_cex_tx_filter` macro, nextgen `p2p` branch excludes via `labeled_transfer_type='p2p'` filter — semantics overlap but aren't 1:1 | Real divergence (semantic boundary) | See §3a labeled_transfer_type accounting; investigation in progress |
| 2 | **Volume_all per-fact +14%** — nextgen `_all`-branch total per (date, contract) exceeds legacy `_all` by ~14% on ETH | Real divergence | Hypothesis: extra `cex_internal` / `defi_internal` / `bridge_transfer` rows in nextgen `_all` that legacy upstream filters out; pending labeled_transfer_type accounting cross-check (item 1 above) |
| 3 | **Volume_p2p NX<LG ~50%** — nextgen p2p < legacy p2p by ~50% pre-#4163; post-#4163 with per-branch fact comparison the directional sign should flip and magnitude shrink — re-baseline pending fresh prod run | Structural mismatch (resolved by #4163; awaiting empirical confirmation) | Watch the next 3-7 day parity-test runs; if drift > 10% remains, escalate |
| 4 | **DAU / count overshoots** — nextgen `unique_senders` / `transfer_count` exceeds legacy on the all-branch | Real divergence | Symmetric to item 2 — extra labeled_transfer_type rows in nextgen contribute extra distinct senders + extra rows |
| 5 | **Symbol-cube unique_hash dups** — separate cube (`agg_daily_token_metrics_symbol*`) with `metric_hash` collisions on contracts whose source rows split between `token_symbol='<sym>'` and `token_symbol=NULL` for the same (date, contract, asset_class) | Out of scope for this doc — separate cube test | Tracked at issue [#4267](https://github.com/Artemis-xyz/dbt/issues/4267) (root cause + one-line `MAX(token_symbol)` fix recommendation) |
| 6 | **Bridge coverage** — bridge transfers classified inconsistently between nextgen `bridge_transfer` and legacy bridge-volume facts | Real divergence (universe drift adjacent) | Pending bridge-architecture-fix #4188 / PR #4196 — when merged, re-baseline parity |
| 7 | **token_symbol NULLs** — stablecoin contracts where `token_symbol` is NULL on the labeled view; affects symbol-cube grouping but not the per-contract parity test directly | Out of scope for this doc — separate symbol-cube concern | Tracked alongside item 5 |
| 8 | **Protocol-mint contracts not zeroed in parity cube** — USDe drift +29.64% on 2026-04-30 (Joanna row-level trace) entirely from Ethena MintingV2 (`0x5d3a1Ff…ef34`). Legacy `agg_chain_stablecoin_transfers` ETH branch flags `is_mint`/`is_burn` when from/to ∈ `fact_<chain>_stablecoin_premint_addresses` and zeros their `transfer_volume`; parity cube reads `vw_evm_token_transfers_labeled` where these rows are labeled `contract_to_wallet` / `contract_to_contract` / `wallet_to_contract` and contribute positive `amount_usd` to the `_all` branch sum. Same pattern applies to USDT "Un-released Supply" (`0x5754284f…b949`) and crvUSD pegKeepers — any stablecoin whose mint flow goes through a non-`0x0` protocol contract. | Real divergence (semantic mapping gap) | **Treasury and premint are the same categorization** in nextgen — `gold_protocol_contracts.contract_type='treasury'` with `parent_contract_address` pointing to the stablecoin token already encodes the same set. `vw_evm_token_transfers_enriched` already joins to that dim and precomputes `is_from_reserve_address` / `is_to_reserve_address` flags. Fix path: modify `legacy_all_filter` Phase 1 CTE to zero `amount_usd_legacy` when `is_from/to_reserve_address` is TRUE. See §15 below for the full mapping; full Phase 2 audit context (4 ratified forks + Joanna drift correlation + Peter legacy archaeology + Bolton nextgen architecture) at [`metrics_validation/`](metrics_validation/) (PR #4571). |

Items 1, 2, 4 cluster around the labeled_transfer_type accounting (§3a above). Items 3 + 6 have specific PR-gated fixes in flight. Items 5 + 7 are symbol-cube-domain and tracked separately. Item 8 has a clean dim-mapping fix in `legacy_all_filter` — see §15. **For the full Phase 2 audit context** (rollout playbook, treasury/bridge/pegkeeper umbrella, the 4 ratified forks, Joanna's drift correlation, Peter's legacy archaeology, Bolton's nextgen architecture), see [`metrics_validation/`](metrics_validation/) (merged via PR #4571).

## 11. Adding a new metric family

When a new metric needs to be checked against legacy:

1. Add the legacy source column to the `legacy_agg` CTE in `compare_stablecoin_volume_for_branch.sql`
2. Add the NextGen source expression to the `nextgen_combined` CTE
3. Add a new `union all` branch in the `failures` CTE with the comparison logic and tolerance
4. Append a row to §4 of this doc with the legacy ↔ NextGen mapping
5. Run on a single chain first (`compare_ethereum_stablecoin_volume`), validate, then deploy

## 12. Not-yet-mapped (follow-ups)

These metric families exist in legacy but don't have parity tests yet:

- **Supply reconciliation** (cumulative mints − burns vs CoinGecko `circulating_supply`) — tracked at issue [#4070](https://github.com/Artemis-xyz/dbt/issues/4070)
- **Self-transfer filtering** (artemis branch) — tracked at issue [#4071](https://github.com/Artemis-xyz/dbt/issues/4071)
- **Address balance / supply by holder** (`fact_<chain>_stablecoin_balances`) — out of scope for v1 cutover
- **Issuer treasury flows** (mint to treasury vs released to circulation) — `is_from/to_reserve_address` precompute is already in place (`vw_evm_token_transfers_enriched` joins `gold_protocol_contracts` on `contract_type IN ('treasury', 'bridge')` with `parent_contract_address` matching the token); see §15 for the cross-fleet methodology mapping
- **Fee revenue** (gas paid in stablecoin txns) — needs traces or `gas_used * gas_price * stablecoin_share`

## 13. Decommission checklist (plan §1.7 step 7)

Before flipping parity tests from `severity: warn` to `severity: error`:

- [ ] All 26 chains × 3 branches × 5 metrics passing for ≥ 14 consecutive days
- [ ] Universe drift bounded (per-chain `legacy_only` count ≤ N, where N is documented in the operations runbook)
- [ ] Supply reconciliation (#4070) v1 deployed and passing
- [ ] Self-transfer filter (#4071) merged into artemis branch
- [ ] Customer-facing dashboards switched to NextGen sources
- [ ] Sign-off from Chris + customer-success owner

---

## 14. Table-level NextGen ↔ Legacy mapping

**Status:** This section is the canonical table-level binding inventory between NextGen and Legacy. Future work referencing the legacy↔NextGen contract reads from here.

**Ratify:** Chris msgs 2042 + 2043 (initial ask) + 2092 (final ratify, 2026-05-07).

§1–13 above cover the **stablecoin metric layer** specifically. §14 is broader: it inventories every NextGen model that's row-level and aggregate-level bound to a legacy fact via the `compare_to_legacy` custom test, across the four model families that participate in the migration.

### 14.1 Two artifacts to know

#### (a) `nextgen_dbt/models/legacy_sources.yml`

Central registry of every legacy table consumed by NextGen validation tests. Single dbt source named `LEGACY_PROD` pointing at `PC_DBT_DB.PROD`. Currently registers **154 legacy tables** spanning per-chain facts (blocks / transactions / events / traces / stablecoin metrics), protocol-domain facts (`fact_protocol_datahub_gold`), pricing (`fact_coingecko_token_date_adjusted_gold`), equities (`fact_equities_price`, `fact_yfinance_prices`), and dimensions (`dim_coingecko_token_map`).

The registry has no semantic logic — it's purely a `{name, description}` list. The semantics live on each NextGen model via the `compare_to_legacy` test invocation that names the legacy table.

Reading the registry tells you "what legacy tables NextGen has *eyes on*." Reading the schema.yml bindings (§14.2 below) tells you "what legacy tables NextGen has *contracts with*." The difference is real — registered ≠ bound. Some legacy tables are registered for ad-hoc debug queries but have no `compare_to_legacy` invocation yet (notably the chain-specific traces tables).

#### (b) `nextgen_dbt/macros/tests/test_compare_to_legacy.sql`

Single 738-line generic dbt test that every binding instantiates. Passes when (i) every overlapping `(unique_key)` row matches across the columns the binding declares as `include_columns`, AND (ii) every daily-grouped sum across `aggregate_columns` matches across overlapping rows. Fails on either row-level or aggregate divergence.

Knobs the test exposes (key ones, see macro for the full list):

| Param | What it does |
|---|---|
| `legacy_table` | Override auto-derived name — needed when the legacy fact name doesn't follow the `fact_<chain>_<type>` convention (e.g., `fact_ethereum_transactions_v2`, `fact_coingecko_token_date_adjusted_gold`) |
| `unique_key` | Row-level join key. Single column or list (e.g., `[transaction_hash, event_index]`). Used both for the join AND for daily aggregate row-attribution. |
| `include_columns` | The columns to compare row-level. Empty ⇒ no row-level comparison, only aggregate. |
| `column_mappings` | `{nextgen_name: legacy_name}` for columns where the names diverge but the semantics don't (e.g., `topic_0: topic_zero`, `transaction_hash: tx_hash`, `coingecko_token_id: coingecko_id`). |
| `aggregate_columns` | Daily-grouped SUM comparison. Detects systematic shifts that wouldn't show up row-level (e.g., bulk reclassifications). |
| `numeric_columns` + `numeric_tolerance` | Promotes named columns to numeric comparison with a relative-tolerance band. `1e-6` is the default for fact tables (catches wrong-decimals / missing-data while ignoring FLOAT vs NUMBER drift); `0.001` is used in pricing tables (CoinGecko T+1 reconciliation). |
| `timestamp_columns` | Exact-match comparison without varchar coercion. |
| `variant_columns` | HASH-based content comparison; order-independent. Used for `decoded_log` JSON variants. |
| `chain_filter` | AND-clause that scopes the NextGen side of the comparison to a single `artemis_chain_id`. Lets one core/evm model fan out to per-chain bindings. |
| `lookback_days` | Default 3. Set to 0 or null for full historical scan (used for cutover audits). |
| `enabled: "{{ var('run_legacy_comparison', false) }}"` | **Every** binding is gated by this var. Default OFF — bindings don't run in normal CI; flipped on for the manual cutover sweep (`dbt test --vars '{"run_legacy_comparison": true}'`). Means `compare_to_legacy` tests are zero-cost in normal builds. |

### 14.2 Bindings inventory by model family

Counted by grepping `compare_to_legacy:` in `nextgen_dbt/models/**/schema.yml` (28 files at time of writing).

#### Family A — Core EVM (cross-chain unified facts)

- **File:** `nextgen_dbt/models/core/evm/schema.yml` — 38 bindings.
- **Models bound:** 2 (`fact_evm_decoded_events`, `fact_evm_token_transfers`).
- **Pattern:** one `compare_to_legacy:` block per (model, chain) pair. The block declares `chain_filter: <chain>` and `legacy_table: fact_<chain>_<decoded_events|token_transfers>`, scoping the cross-chain unified NextGen fact to a single chain to compare against the matching legacy fact.
- **Chains covered (chain_filter values, sorted):** abstract, arbitrum, avalanche, base, berachain, bsc, celo, codex, ethereum, hyperevm, ink, kaia, linea, monad, optimism, plasma, plume, polygon, sei, sonic, tempo, tron, unichain (23 chains; 38 bindings means most chains carry both models, a few only one).
- **Unique key:** `[transaction_hash, event_index]` for both models.
- **Aggregate columns:** typically `[amount_raw, amount_native]` for token_transfers; `[]` (row-level only) for decoded_events.
- **Numeric tolerance:** `1e-6` where present (token_transfers).
- **Variant columns:** `[decoded_log]` for decoded_events (HASH comparison handles JSON-key-ordering noise).
- **Warehouse pinning per binding:** chain-sized — NEXTGEN_EVM_MEDIUM for small chains, NEXTGEN_EVM_LARGE for {arbitrum, base, ethereum, avalanche, celo, linea, optimism, polygon, tron, unichain}, NEXTGEN_EVM_2XL where the legacy table is wide enough to need it.

#### Family B — Per-chain Gold facts (one schema.yml per chain × source)

- **Files:** 26 chain-source-specific `schema.yml` files under `nextgen_dbt/models/chains/<vm>/<chain>/<source>/gold/schema.yml` — 25 EVM chains + 1 SVM chain (`solana/flipside`).
- **Sources represented:** flipside (legacy primary EVM source), goldsky (newer EVM source), dune, sonarx, plus solana/flipside.
- **Chains covered (sorted, by directory):** abstract, arbitrum, avalanche, base, berachain, bsc, celo, codex, gnosis, hyperevm, ink, kaia, linea, monad, optimism, plasma, plume, polygon, sei, soneium, solana, sonic, tron, unichain, worldchain, zksync (26 chains; `solana` is the lone SVM entry).
- **Models bound per file:** typically 2–4 (`gold_<chain>_blocks`, `gold_<chain>_transactions`, `gold_<chain>_events`, `gold_<chain>_traces` if the chain has traces). Not every model is bound — bindings exist only where the legacy fact still ships and the migration owner has declared parity in scope.
- **Pattern:** each binding declares `legacy_table: fact_<chain>_<type>` (sometimes `fact_<chain>_transactions_v2` — see `column_mappings` below), `unique_key: block_date` (or compound for events: `[transaction_hash, event_index]`), and an `include_columns` list of 4–6 fact-shape columns.
- **Common column_mappings:** `transaction_hash: tx_hash` (legacy uses `tx_hash`), `topic_0: topic_zero` (legacy events table column rename).
- **Aggregate columns:** typically `[tx_fee]` for transactions; `[]` for blocks and events (row-level only).
- **Tolerance:** `1e-6` where numeric columns present.

Example (base/flipside, transactions and events):

```yaml
# models/chains/evm/base/flipside/gold/schema.yml — line 97
- compare_to_legacy:
    tags: ['legacy_comparison']
    config:
      enabled: "{{ var('run_legacy_comparison', false) }}"
    legacy_table: fact_base_transactions_v2
    unique_key: block_date
    include_columns: [transaction_hash, from_address, tx_fee, block_timestamp]
    column_mappings:
      transaction_hash: tx_hash
    aggregate_columns: [tx_fee]
    numeric_columns: [tx_fee]
    timestamp_columns: [block_timestamp]
```

```yaml
# same file — line 191
- compare_to_legacy:
    tags: ['legacy_comparison']
    config:
      enabled: "{{ var('run_legacy_comparison', false) }}"
    legacy_table: fact_base_events
    unique_key: block_date
    include_columns: [contract_address, topics, topic_0, data, block_timestamp]
    column_mappings:
      topic_0: topic_zero
    aggregate_columns: []
    timestamp_columns: [block_timestamp]
```

#### Family C — Dimensions (sparse — one binding today)

- **File:** `nextgen_dbt/models/dimensions/coingecko/token_prices/gold/schema.yml` — 1 binding.
- **Model bound:** the daily token-prices-by-chain dimension.
- **Pattern:** `legacy_table: fact_coingecko_token_date_adjusted_gold`, `unique_key: [coingecko_token_id, price_date]`, `column_mappings: {coingecko_token_id: coingecko_id, price_date: date}`, `severity: warn` (loose during dual-run), no aggregate columns (T+1 pricing reconciliation is row-level).
- Future dimension bindings (chains, protocol_contracts) are *not* wired today — those dims have `legacy_only` / `nextgen_only` style audits via separate custom tests instead of `compare_to_legacy`.

#### Family D — Core SVM cross-chain unified (documented, NOT wired)

- **Scope of this family:** SVM cross-chain unified facts under `nextgen_dbt/models/core/svm/`, analogous to Family A on the EVM side. Not to be confused with the per-chain SVM Gold binding (`chains/svm/solana/flipside/gold/schema.yml`) — that binding lives in **Family B** alongside the per-chain EVM Gold bindings, since it follows the same `chains/<vm>/<chain>/<source>/gold/` layout and dispatch.
- **File:** `nextgen_dbt/models/core/svm/schema.yml` — has SVM core models (`fact_svm_stablecoin_token_transfers`) referenced but **no active `compare_to_legacy` bindings**.
- **Why not wired:** the legacy SVM stablecoin facts (`fact_solana_stablecoin_transfers`, `fact_solana_stablecoin_balances`) use a different `unique_key` shape than NextGen — row-level join is not 1:1, so the macro can't be applied directly to the cross-chain unified core/svm facts. SVM stablecoin parity at the metric layer uses chain-specific custom tests instead (lives under `nextgen_dbt/tests/metrics/`); SVM Gold-fact parity uses the Family B binding.
- **Status:** documented here so future migration work doesn't assume `core/svm` has the same coverage as `core/evm`. If/when the unique_key is reconciled, this family enters Family A.

### 14.3 Per-family summary

| Family | File count | Bindings | Default warehouse | Default tolerance |
|---|---:|---:|---|---|
| A — Core EVM (cross-chain unified) | 1 | 38 | NEXTGEN_EVM_MEDIUM/LARGE/2XL (per chain) | `1e-6` |
| B — Per-chain Gold | 26 | ~70–80 (varies by chain) | model's own `snowflake_warehouse` | `1e-6` |
| C — Dimensions | 1 | 1 | inherits from model | row-level (no tolerance — strict) |
| D — Core SVM (cross-chain unified) | 1 file, (0 wired) | 0 | n/a | n/a — needs unique_key reconciliation |

Row counts for B are approximate because we don't bind every gold-model in every chain — bindings exist where the legacy fact still ships AND the chain has been validated in scope. For an exact count, `grep -c "compare_to_legacy:" $(find nextgen_dbt/models -name schema.yml)` over the four families.

### 14.4 How to read a parity-test failure back to this section

A `compare_to_legacy` test failure surfaces in `dbt test` output with the legacy table name and the NextGen model. To resolve:

1. **Identify the family.** Is the NextGen model under `core/evm` (A), `chains/<vm>/<chain>/<source>/gold` (B — including `chains/svm/solana/flipside/gold`), `dimensions` (C), or `core/svm` (D)? §14.2 above is the dispatch table. Solana Gold parity failures dispatch to **Family B**, not Family D.
2. **Check the binding config.** Open the schema.yml at the path implied by the family and find the `compare_to_legacy:` block for the model. Read off `unique_key`, `include_columns`, `column_mappings`, `aggregate_columns`, `numeric_tolerance`, `chain_filter`. The first three rule out join-key / column-rename misclassifications; the last two flag the chain scope and tolerance band.
3. **Check the legacy registration.** Is the `legacy_table` value listed in `legacy_sources.yml`? If not, the test will fail with a missing-source error (rare, but happens after legacy table renames — fix is to register the table in `legacy_sources.yml`).
4. **Cross-reference §1–13 if it's a stablecoin metric.** §4 maps the stablecoin-domain metrics to their legacy SQL expressions; the `compare_to_legacy` row-level binding lives at a different layer (per-fact, not per-metric) — so a row-level pass + an aggregate fail in §4 is meaningful and points at calculation methodology divergence rather than data-shape divergence.

### 14.5 How to add a new binding

When a new NextGen model needs to be checked against a legacy fact:

1. **Register the legacy table** in `nextgen_dbt/models/legacy_sources.yml` if it's not already there.
2. **Add the `compare_to_legacy:` block** to the NextGen model's `schema.yml`. Mirror the closest existing binding in the same family for parameter shape (e.g., for a new EVM chain in Family A, copy the `tempo` binding and swap `chain_filter` + `legacy_table`).
3. **Always gate with `enabled: "{{ var('run_legacy_comparison', false) }}"`** — this is non-negotiable. Bindings that run unconditionally on every CI build slow the entire test suite.
4. **Pin a `snowflake_warehouse`** appropriate to the data scale. Don't fall back to the profile default — see root `CLAUDE.md` "Production target safety".
5. **Update §14.3 row counts** (above) if the new binding adds a new family or a chain not already covered.
6. **If the binding is a stablecoin metric**, also update §4 with the metric expression mapping.

### 14.6 Ownership

- **Family A (core EVM):** Peter is the migration owner; Bolton is co-owner for stablecoin-volume parity tests that read from the same NextGen sources.
- **Family B (per-chain Gold):** Peter; chain-specific deltas dispatched per Lumbergh's per-chain rollouts.
- **Family C (dimensions):** Peter (CoinGecko pricing dim); Samir flags upstream-source coverage (Layer 2) when slug mismatches surface (#4250 → #4318 chain-metadata-validation initiative; see `samir/planning/2026-05-06-chain-metadata-validation-project.md`).
- **Family D (SVM):** open. The unique-key reconciliation work hasn't been picked up; would naturally land with whoever takes the SVM stablecoin parity sweep next.

This doc is the **canonical** table-level mapping. Whenever a fleet member needs to answer "what legacy fact does NextGen model X compare against, and how" — read here first; only fall through to the schema.yml grep if §14.2 is stale.

---

## 15. Cross-fleet methodology mapping — treasury = premint (Samir, 2026-05-14)

Added 2026-05-14 per Chris ratify (tg 3509) — surfaced from the Phase 2 audit (Samir's implementation-path lens) and Joanna's USDe row-level trace. This section documents one concrete cross-fleet semantic mapping that everyone working on parity should know, with the dim columns that encode it.

> **For the full Phase 2 audit reference** — including the rollout playbook, the treasury/bridge/pegkeeper umbrella semantics, the 4 ratified forks (M/F/H + PR split + bootstrap data source + terminology audit), Joanna's drift correlation across stablecoins, Peter's legacy archaeology + per-chain coverage matrix, and Bolton's nextgen architecture (Option X) — see [`metrics_validation/`](metrics_validation/) (merged via PR #4571). The mapping below is the one-page essential; `metrics_validation/` is the multi-lens long-form.

### 15.1 The mapping (one line)

Legacy `fact_<chain>_stablecoin_premint_addresses.premint_address` ≡ `gold_protocol_contracts` row where `contract_type='treasury'` AND `parent_contract_address` = the stablecoin contract address.

### 15.2 Evidence (read-only Snowflake, 2026-05-14)

Three of the legacy ETH premint entries, queried against `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS WHERE is_current = true`:

| Legacy `premint_address` | NextGen `contract_type` | NextGen `contract_subtype` | NextGen `parent_contract_address` (token) | Protocol |
|---|---|---|---|---|
| `0x5d3a1Ff2b6BAb83b63cd9AD0787074081a52ef34` (Ethena MintingV2) | `treasury` | `treasury` | `0x4c9edd…68b3` (USDe) | ethena |
| `0x5754284f345afc66a98fbb0a0afe71e0f007b949` (Tether "Un-released Supply") | `treasury` | `treasury` | `0xdAC17F…1ec7` (USDT) | tether |
| `0x9201da0D97CaAAff53f01B2fB56767C7072dE340` (crvUSD pegKeeper) | `treasury` | `pegkeeper` | `0xf939e0a…1b4e` (crvUSD) | curve |

Every sampled legacy ETH premint entry resolves to a `contract_type='treasury'` row in `gold_protocol_contracts` with the token contract as its parent. The dim already encodes the mapping; we don't need to reach into legacy staging tables to consume it.

### 15.3 Already-precomputed flags on the labeled view chain

`nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql` joins `gold_protocol_contracts` twice (as `pc_from` on `from_address` and `pc_to` on `to_address`) and emits:

```sql
(
    pc_from.contract_address is not null
    and pc_from.parent_contract_address = tt.contract_address
    and pc_from.contract_type in ('treasury', 'bridge')
) as is_from_reserve_address,

(
    pc_to.contract_address is not null
    and pc_to.parent_contract_address = tt.contract_address
    and pc_to.contract_type in ('treasury', 'bridge')
) as is_to_reserve_address,
```

These flags propagate through `tt.*` in `vw_evm_token_transfers_labeled` — they're already on every row the parity cube reads. **Zero new joins required.**

### 15.4 Caveat — treasury vs bridge granularity

The existing flags lump `treasury` AND `bridge` together. Legacy ETH branch only zeros `premint` (treasury equivalent); legacy ETH does NOT use bridge addresses (the `fact_ethereum_stablecoin_bridge_addresses` dim is declared as a dependency but unused in `agg_chain_stablecoin_transfers`'s ETH branch — bridge handling lives in the Tron branch only).

For faithful legacy-ETH mirroring, the choices are:

- **Option A (good-enough mirror):** use the existing `is_from/to_reserve_address` flag. Slightly over-corrects vs ETH legacy by also zeroing bridge rows. Stablecoin bridge transfers on ETH are typically a small share — measure post-merge.
- **Option B (faithful mirror):** add sibling flags `is_from/to_premint_address` to `vw_evm_token_transfers_enriched` scoped to `contract_type = 'treasury'` only. Pure-additive column change.

Per Phase 2 Samir BOTREPORT (`lumbergh/planning/2026-05-14-phase2-implementation-samir.md`), Option A ships first; promote to Option B if bridge over-correction proves material in production data.

### 15.5 Implication — no reach into legacy staging for parity cube fixes

The original parity-cube-fold-in proposal (Samir v1) suggested `ref('fact_ethereum_stablecoin_premint_addresses')` directly from `legacy_all_filter.sql`. Chris ratified (tg 3505) that direction is wrong: nextgen should consume the nextgen dim, not reach into legacy. The mapping above makes that path clean — `is_from/to_reserve_address` is the right hook, with `gold_protocol_contracts` as the source of truth.

This generalizes: when a parity-drift item turns out to be a "legacy reads dim X, nextgen labeled view doesn't" gap, check `gold_protocol_contracts.contract_type` first for an equivalent nextgen categorization before introducing a new ref or a new dim.

### 15.6 What this DOESN'T cover

- **Bridge-specific semantics** for chains other than ETH (Tron has `is_bridge_mint` / `is_bridge_burn` in legacy; mirroring those for parity cubes is a separate question per chain).
- **Solana / Cosmos** (different mint/burn semantics — `lower(event_type) = 'mint'` for Stellar, `from_address = 'T9y…WwWb'` for Tron's null-address convention). The treasury mapping above is EVM-only.
- **Bolton's architecture call** on whether to fold premint signal directly into `gold_protocol_contracts` as `is_premint` + retire the per-chain `fact_<chain>_stablecoin_premint_addresses` staging tables. Phase 2 question.

### 15.7 Adding to this section

This is meant to be additive — when a future cross-fleet methodology insight surfaces (e.g., another legacy dim that has a clean nextgen equivalent), add a subsection here so the fleet doesn't rediscover the mapping. Cite the trace doc + the ratify message.
