# Supply Calculation Methodology — Architectural Audit

> **⚠️ Post-#4988 supersession banner.** This audit describes the pre-component-enumeration supply-cube shape (`supply_usd_raw` + `supply_usd_scrubbed` + `holder_count_dust_filtered` paired columns). PR #4988 replaced that shape with **component-enumeration**: `total_*` columns + 5 locked component triples (`bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`) × `{supply_usd, supply_native, holders}`. The `_dust_filtered` flavor is dropped entirely (no replacement; threshold abandoned as arbitrary legacy-imitation). Circulating supply is DERIVED at the comparison-view layer via the [`circulating_residual` macro](../../../macros/comparison/circulating_residual.sql).
>
> The layer-by-layer methodology audit below (failure modes at L0-L10) remains substantially correct as architecture archaeology — the upstream layers L0-L4 + L6-L10 are mostly unchanged. The **L5 cube layer shape is what's superseded** — see [`quality_hub_data_structure.md`](quality_hub_data_structure.md) §3 for the current cube column inventory + circulating-derivation discipline + the `circulating_residual` macro invariant. Inline shape references in this audit (e.g. `supply_usd_scrubbed` on line 60+) are kept as archaeological context — they describe the L5 surface as it existed before #4988.

A layer-by-layer audit of how stablecoin supply is computed in the nextgen EVM pipeline, with focus on **silent failure modes** — places where a filter, JOIN, NULL handling, or dim-staleness can drop rows or distort totals without surfacing as an error.

This is a methodology audit, not a fix plan. Identified gaps are tagged with a recommendation for follow-up. Anchoring document: [`../definitions/supply.md`](../definitions/supply.md).

---

## Pipeline layer map

The supply path runs from raw extraction up through the comparison surface. Eleven layers, three logical groups:

```
GROUP: core/evm (group:evm_core)
  L0  fact_evm_token_transfers              (incremental table — base events)
  L1  fact_evm_address_balances             (incremental table — running balances)
  L2  vw_evm_address_balances_enriched      (view — decimals + pricing + dim flags)
  L3  vw_evm_address_balances_labeled       (view — entity labels; NOT in supply path)

GROUP: metrics_evm (group:metrics_evm)
  L4  build_supply_date_spine               (macro — per-chain date axis)
  L5  agg_daily_evm_token_supply            (incremental cube — contract-grain wide-cube)
  L6  agg_daily_evm_token_supply_chain      (incremental cube — chain-grain rollup)

GROUP: quality_hub (group:quality_hub)
  L7  vw_comparison_stablecoin_supply       (view — 3-way comparison surface)
  L8  agg_comparison_chain_contract_date    (incremental cube — wide-pivot + verdicts)
  L9  agg_comparison_chain_date              (chain-grain comparison cube)
  L10 agg_comparison_homepage                (top-level rollup)
```

Cross-cutting dims feeding the chain:
- `gold_chains_metadata.supply_start_date` — per-chain anchor for the date spine
- `gold_protocol_contracts` — token identity, decimals fallback (tier-3), reserve flags
- `gold_protocol_contracts_token_relationships` — exclusion crosswalk for `is_circulating_for_this_token__scrubbed`
- `vw_coingecko_token_contracts_canonical` — decimals (tier-2), exclusion path for Rule 2b
- `vw_coingecko_daily_token_observations_by_chain` — price_usd, token_symbol, circulating_supply (external arm)

Macros that materially shape the supply semantic:
- `resolve_token_decimals()` — three-tier waterfall (enforced → CG canonical → protocol_contracts)
- `scrubbed_exclusion_contract_types()` — `('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')`
- `scrubbed_exclusion_relationship_types()` — `('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`
- `build_supply_date_spine()` — per-chain (chain, snapshot_date) generator
- `build_stablecoin_contract_date_pred_filter()` — incremental delete+insert pred filter
- `run_stablecoin_detection()` — detection bridge for in-flight asset_class reclassifications

---

## Per-layer audit table

One row per layer. Columns: what it produces, what filters it applies, NULL handling, the silent failure modes it carries.

| # | Layer | Produces | Filters / JOINs | NULL handling | Silent failure modes |
|---|---|---|---|---|---|
| L0 | `fact_evm_token_transfers` | One row per token transfer event (chain, contract, from, to, amount_raw, block_date) | Source: per-chain bronze unions via `evm_chains_config()`. Filtered to events classified as `event_category='token_transfer'`. | `amount_raw` is `NUMBER(38,0)`; rows that saturate at the cap stay at saturation. | (a) Per-protocol mint/burn marker not always `0x0` — protocols using non-zero mint addresses skip the unpivot's zero-address filter and contribute mints/burns as ordinary transfers; (b) `event_category` reclassification at the events-metadata dim drives detection-bridge backfills but only when detection is enabled. |
| L1 | `fact_evm_address_balances` | Cumulative running balance per (chain, address, contract, block_date) | Source: `fact_evm_token_transfers`. Zero-address filter on the unpivot (`from != 0x0...0`, `to != 0x0...0`). Incremental lookback default 3 days; carry-forward CTE pulls prior balance from before the lookback. | `balance_raw` is `FLOAT` — cumulative `uint256` sums structurally exceed `NUMBER(38,0)` cap for adversarial contracts; FLOAT keeps ~15-17 sig figs (sub-dollar leakage for legitimate stablecoins). | (a) Event-driven base — emits a row per (address, contract) **only on dates with transfer activity**. Dormant holders absent on dormant days. Resolved at L5 via forward-fill, but a consumer that reads this layer directly would silently miss dormant supply; (b) FLOAT precision loss appears as sub-dollar negative residuals (~25 tokens, low-bit leakage); (c) Adversarial contracts that hit `NUMBER(38,0)` cap upstream (9.3K rows/month per the model's own header note) have already lost precision before they reach this layer; (d) **Backfill targets excluded from carry-forward CTE** — chains/contracts/addresses in `_ab_backfill_targets` are recomputed from genesis; outside the bridge they're carried forward. If a contract is reclassified mid-window but not added to the bridge, its history outside the lookback retains the prior classification. |
| L2 | `vw_evm_address_balances_enriched` | Decimals-resolved, priced, dim-flagged balance row per (chain, contract, address, date) | All upstream joins are LEFT JOIN. (1) `gold_chains_metadata` for `enforced_token_decimals`; (2) `vw_coingecko_token_contracts_canonical` for CG `decimals`; (3) `vw_coingecko_daily_token_observations_by_chain` for `price_usd` + `token_symbol`; (4) `gold_protocol_contracts` (twice — once on `contract_address` for token identity + decimals tier-3, once on `address` for legacy reserve flag). Per-pair anti-join against `gold_protocol_contracts_token_relationships` + `gold_protocol_contracts` for `is_circulating_for_this_token__scrubbed`. | `balance_native = balance_raw / pow(10, coalesce(enforced, cm.decimals, pc_token.decimals))`. If all three tiers are NULL, `pow(10, NULL) = NULL` → `balance_native IS NULL`. Cube's downstream `balance_native > 0` filter then drops the row. `balance_usd = balance_native × price_usd` is NULL when `price_usd` is NULL. `token_asset_class` from `pc_token` is NULL if no protocol_contracts row matches. | (a) **Stale deployed view DDL** — if the view object in Snowflake lags behind the model source code (refresh selector skipped `group:evm_core`), downstream cubes read the deployed view's old logic and the new behavior never surfaces. The 3-tier decimals waterfall failure on CG-absent stablecoins surfaced exactly this way pre-#4906/#4917. See `dbt_refresh_selector_semantics.md` runbook; (b) **Two-tier decimals NULL cascade** — if the canonical view excludes the pair (Rule 2b in the canonical seed) AND no protocol_contracts row exists, the fallback chain dead-ends at NULL; (c) **Crosswalk `active_from` / `active_to` coverage** — the anti-join requires `active_from <= block_date < active_to`. If `active_from` is NULL or future-dated for a valid issuer/bridge address, the anti-join doesn't fire → address counted as circulating; (d) **`is_current=TRUE` snapshot vs historical** — the anti-join filters protocol_contracts to the current SCD2 slice. A reclassification today re-attributes ALL historical balance rows under the new label; (e) **Hex collision across chains** — deterministic-deployment contracts can share `contract_address` across chains. The anti-join enforces chain match on BOTH the crosswalk and the dim JOIN to defend against this; missing one side would silently mis-classify; (f) **`pc_addr` LEFT JOIN on `address = pc_addr.contract_address`** — the legacy `_legacy` flag depends on this JOIN cardinality matching the crosswalk. If a token has multiple parent contracts in the dim (multi-parent), the LEFT JOIN can multiply rows on the legacy column — kept for soak-window comparison only; drops in Phase 5. |
| L3 | `vw_evm_address_balances_labeled` | Same as L2 + entity labels (Coinbase, etc.) + `is_wallet` | LEFT JOIN to `PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD` (legacy address labels, pending nextgen migration). LEFT JOIN to `eoa_addresses` for `is_wallet`. | NULL `label_*` columns when address has no entity label. `is_wallet = FALSE` (not NULL) when no EOA row exists. | **Not in current supply path** post-#4559 (cube reads enriched directly). Documented here for completeness because the LEGACY-arm `agg_daily_stablecoin_breakdown_with_labels_silver` flows through chain-specific cousins of this layer, which is the source of the legacy vs nextgen comparison-surface delta. |
| L4 | `build_supply_date_spine()` (macro) | (chain, snapshot_date) tuples — per-chain date axis | CROSS JOIN `gold_chains_metadata` (filtered `is_current=TRUE AND supply_start_date IS NOT NULL`) × `table(generator(rowcount => 5000))`. 4 modes: (1) explicit window, (2) full-refresh per-chain anchor, (3) lookback (default), (4) fully_backfill_chains. | Filter `cd.supply_start_date IS NOT NULL` excludes chains without an operator-declared anchor — those chains emit ZERO rows from the spine → ZERO downstream supply output. | (a) **New chain rollout silently emits zero supply** if `chains_seed.supply_start_date` is left NULL — the spine drops the chain via the NOT NULL filter, the cube emits zero rows for the chain. Detective test exists (`assert_chains_supply_start_date_populated_for_stablecoin_chains.sql`) but only fires when stablecoin activity is observed upstream; (b) **Generator capacity = 5000 rows per chain** — supports 5000 days from any chain's `supply_start_date`. Horizons shift as anchors move; the cube can silently truncate at the 5000-day cap; (c) **`row_number() partition by chain`** is load-bearing — naive `dateadd(day, seq4(), anchor)` would under-emit per chain by ~N× for N chains. Spine partition bug previously surfaced as a 34× row-count expansion on fix (#4734) — a regression here would manifest as silent under-emission, not error. |
| L5 | `agg_daily_evm_token_supply` (cube) | Wide-cube paired `_raw` + `_scrubbed` columns per (block_date, chain, contract, asset_class) | Pre-filters `token_asset_class = 'stablecoin'` from enriched view (cheat filter, v1). Forward-fill via LEAD-derived `[valid_from, valid_to_exclusive)` intervals INNER JOINed to date spine. `balance_native > 0` filter drops dust noise + bad-data zombies + mint-extraction misattributions. Date-scope OR-group restricts incremental staging to lookback OR bridge contracts OR fully-backfill chains OR explicit-window backfill. `only_run_chains` AND-wrap outside the OR-group. | `supply_usd_raw = sum(balance_usd)` — NULLs skipped by SUM. `balance_usd` is NULL when pricing missing → `supply_usd_raw` under-states for those (date, contract) tuples. `supply_native_raw` and `holder_count_raw` unaffected (no pricing dependency). `supply_usd_scrubbed` uses `balance_usd_legacy = COALESCE(balance_usd, balance_native)` — falls back to native amount as proxy for $1. `holder_count_dust_filtered` predicate evaluates NULL `balance_usd` to NULL → not counted. | (a) **CG-absent stablecoin NULL cascade** at decimals tier (already closed by 3-tier waterfall, see L2 fix history); (b) **Pricing-NULL cascade on current date** — CG daily observation finalizes T+1; `supply_usd_raw` under-states the most recent day. `lookback_days=7` self-heals on next cron pass. **Off-cron caveat**: intraday rebuilds (slim-slice, ad-hoc backfill) snapshot pre-T+1 values; (c) **`_scrubbed`'s `COALESCE-to-native` substitution** is correct for stablecoins (≈ $1) but would silently mis-price post-Phase 3 if the cheat filter drops; (d) **Detection bridge depends on `enable_stablecoin_detection` var** — default state must be verified; when false, asset_class reclassifications older than lookback require full-refresh; (e) **`is_circulating_for_this_token` snapshot semantic** — Fork C5 anti-join uses `is_current=TRUE` against the dim. Historical reclassification re-attributes all historical rows; (f) **`metric_hash` excludes `token_symbol`** — symbol rebrand doesn't double rows; but if asset_class drifts across runs for a (date, contract), two rows can coexist on different asset_class values — bounded today by cheat filter, but worth watching post-Phase 3; (g) **`balance_native > 0` filter drops zero-balance dust holders** — `holder_count_raw` is actually "holders with positive balance," not "all ever." Naming may mislead consumers expecting an unfiltered count; (h) **Forward-fill spine bounded above by `current_date`** — supply for future dates is zero; (i) **Forward-fill spine bounded below by `supply_start_date`** — supply before the anchor is zero. If the anchor is set too late, historical supply is silently truncated; (j) **`balance_usd_legacy = COALESCE(balance_usd, balance_native)`** assumes stablecoin price ≈ $1. Documented design choice; (k) **`unique_combination_of_columns` on enriched view** is the upstream guarantor of cube uniqueness — if that test is `severity: warn`, dupes flow through to the cube without surfacing as an error. |
| L6 | `agg_daily_evm_token_supply_chain` (cube) | Chain-grain rollup — same wide-cube shape but at (block_date, chain, asset_class) | Same source CTE shape as L5 but no `contract_address` in target. Detection bridge OMITTED (no `contract_address` to delete-pred on). Native-denominated metrics OMITTED (cross-token denomination mix is meaningless). Holder counts use `COUNT(DISTINCT address)` at chain grain — load-bearing reason this cube exists (cross-token wallets would double-count via SUM-of-contract-grain rollup). Cleanup-orphan post-hook for stale (chain, asset_class) rows. | Same as L5 for USD; native columns absent. | (a) **No detection bridge at chain-grain** — chain-grain reclassification rebuilds need explicit `--full-refresh` (var `allow_full_refresh_token_supply_chain`). Contract-grain reclassification covered by L5's bridge but L6 carries asymmetric coverage; (b) **Cleanup-orphan hook** runs only on chain-grain — protects against (chain, asset_class) rows for retired contracts. Contract-grain (L5) does NOT have this hook — orphan contract rows persist until full-refresh; (c) **Cross-token chain-grain holder count** — load-bearing fresh COUNT(DISTINCT) at this grain. SUM-of-contract-grain would double-count; downstream consumers reading the contract-grain cube and summing holder_count would silently over-count. |
| L7 | `vw_comparison_stablecoin_supply` (view) | 3-way comparison row per (date, chain, contract): legacy / nextgen_raw / nextgen_scrubbed / external | **90-day window** on every CTE (`date >= dateadd('day', -90, current_date)`). Chain-filtered to `'ethereum'`. Stablecoin universe from `get_stablecoin_contracts('ethereum')`. Legacy reads `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver`; nextgen arms read L5; external reads CG. FULL OUTER JOIN across the 4 CTEs. | NULL legacy/nextgen/external value emits `status='info'`. NULL diff propagates through `abs()` and `-` (designed). | (a) **90-day window cap** — comparison surface caps at 90d trailing. The production cube has multi-year history; comparison is a *surface*, not a *truth claim about cube depth*. Consumers querying the comparison view for older history get zero rows; (b) **Ethereum-only** — current comparison surface excludes non-ETH chains. Non-ETH parity gaps surface elsewhere (per-chain comparison tests); (c) **Legacy arm depends on a DIFFERENT base layer** (`vw_<chain>_address_balances_labeled` via chain-asymmetric `stablecoin_metrics_automatic_labels` macro). On ETH+TRON, legacy zeros premint+bridge; on SOL/CELO/TON/SUI/POLYGON/AVALANCHE/APTOS/KAIA/KATANA/NEAR, legacy zeros premint only; on all other chains, legacy zeros nothing. Nextgen `_scrubbed` zeros the full Fork C5 umbrella symmetrically on every chain. Comparison surface exposes this delta as structural (acceptable on the documented chains); (d) **External arm uses CG `circulating_supply`** — vendor-side aggregate. Vendor methodology divergence is not reconciled; appears as an `external_value` outlier when CG's definition of "circulating" differs from on-chain holder-address SUM; (e) **`status` thresholds read from `metrics_validation_thresholds` config** — threshold drift flips parity verdict silently. |
| L8 | `agg_comparison_chain_contract_date` (cube) | Wide-pivot verdict cube — one row per (run_date, block_date, chain, contract, metric) | UNIONs the 5 vw_comparison_<metric> views (transfer_volume_all, transfer_count, supply, dau, tokenholder_count). Incremental window: `block_date >= dateadd('day', -7, current_date)` (daily snapshot append). Wide-form pivot by source. Per-metric threshold dispatch via `build_threshold_case_expr` macro. | NULLs in `legacy_value` / `nextgen_*_value` propagate through `abs()` / `-`; `nullif(greatest(...), 0)` guards divide-by-zero. Status `'fail' > 'warn' > 'pass' > 'info'` priority on the worst-of comparison. | (a) **7-day incremental window** sits INSIDE the upstream view's 90-day window — the cube only persists the most recent 7 days from each daily run, but earlier days exist in earlier `run_date` snapshots. Backfills must use `--full-refresh` or explicit window vars; (b) **Threshold reads happen at PARSE time via macro** — if the threshold config is updated, the cube must be re-compiled for the new threshold to apply. Stale compiled SQL holds old thresholds silently; (c) **`pre_hook` deletes current `run_date` before re-running** — if the cube fails mid-run, today's snapshot is empty until next successful run. |
| L9 | `agg_comparison_chain_date` (cube) | Chain-grain rollup verdict cube — one row per (run_date, block_date, chain, metric) | Two-arm CTE structure. Sum-additive arm (transfer_volume_all/p2p, transfer_count, supply): SUMs L8 grouped by (block_date, chain, metric), `where run_date = (select max(run_date) from L8)`. Non-additive arm (DAU + tokenholder_count): direct from chain-grain cubes — DAU from `agg_daily_evm_token_metrics_chain.unique_senders_{scrubbed,raw}`, holders from `agg_daily_evm_token_supply_chain.holder_count_{scrubbed,raw}`. Legacy DAU + holder counts source `LEGACY_PROD` facts. 90-day window per CTE; 7-day incremental. ETH-only. | NULL legacy/nextgen/external values map to `status='info'`. NULL diff propagation through `abs()` / `-`; `nullif(greatest(...), 0)` guards divide-by-zero. `holders_paired.status_scrubbed_vs_raw` hard-cased to `'info'` (diagnostic axis intentionally not computed for tokenholder_count). | (a) **Double-window stack** — sum-additive arm reads L8, which itself carries the 7-day incremental + 90-day view window from L7. Chain-grain sum-additive comparisons inherit that compounded scope. Backfills must cascade L8 → L9; (b) **Non-additive arms sidestep the contract-universe filter** — DAU + holders read chain-grain CUBES directly, not L8. The universe is implicit via the cube's `token_asset_class = 'stablecoin'` cheat filter; identical to `stablecoin_universe` on v1 scope. **v1-safe; v2 widening risk** documented in the cube's inline Round 2 S3 note — if the comparison universe ever scopes narrower than the cube's asset_class cheat filter, the chain-grain comparison silently widens vs contract-grain; (c) **Threshold reads at PARSE TIME** via `read_validation_threshold` + `build_threshold_case_expr` — same staleness mode as L8; (d) **`status_scrubbed_vs_raw` hard-cased to `'info'` for tokenholder_count** — consumers expecting that diagnostic axis get `'info'` silently; (e) **`pre_hook` deletes current `run_date` before re-running** — same as L8. |
| L10 | `agg_comparison_homepage` (cube) | TT-7 strip feed — one row per (run_date, metric, chain). 6 rows per snapshot on ETH. | Reads L9 filtered to `run_date = (select max(run_date) from L9)` and `block_date >= dateadd('day', -30, current_date)`. Window functions: `days_in_breach_30d` counts `status_overall IN ('warn','fail')` partitioned by (metric, chain); `row_number() over (partition by metric, chain order by block_date desc)` for latest-row selection. `WHERE recency_rank = 1` picks the latest block_date per (metric, chain). | NULLs propagate from L9 source; `latest_*` columns reflect the most recent available block_date per (metric, chain). | (a) **Latest-row selection depends on L9 refresh cadence** — if L9 hasn't refreshed for date D but earlier dates exist, the homepage shows STALE `latest_*` values from the most recent refreshed row. `latest_block_date` surfaces this but consumers must read it; (b) **`days_in_breach_30d` window scoped to last 30 days of L9** — if L9 backfill hasn't covered older dates within the 30-day window, the breach count under-counts silently; (c) **`trend` is `days_in_breach_30d::varchar`** — Phase 1.5 ships the raw integer count; UX is expected to compose improving / stable / degrading badges in Phase 2. If UX hardcodes thresholds incorrectly, the homepage trend is mis-interpreted; (d) **`pre_hook` deletes current `run_date` before re-running** — same as L8/L9. |

---

## Detailed per-layer notes

### L0 — `fact_evm_token_transfers`

Source of all balance flow. Upstream of the supply chain. Each row represents a token transfer event extracted from `fact_evm_decoded_events` where `event_category='token_transfer'`.

Key invariants:
- `amount_raw` is `NUMBER(38,0)`. Saturates on adversarial contracts (~9.3K rows/month per `fact_evm_address_balances.sql` header comment) — those rows are already non-exact upstream.
- Mint events: `from_address = 0x0...0`. Burn events: `to_address = 0x0...0`. Other protocols may use non-zero mint/burn markers; supply derived from such tokens carries asymmetric semantics.
- Per-chain bronze unions via `evm_chains_config()`. New chains in the config feed `fact_evm_token_transfers` automatically if their gold layer is wired.

### L1 — `fact_evm_address_balances`

Unpivots `fact_evm_token_transfers` into per-address daily flows then cumulates via `SUM() OVER()` window. Each row covers one (chain, address, contract) on one block_date — **only on dates with transfer activity**.

Key semantics:
- `balance_raw` is `FLOAT`. Sub-dollar precision loss documented in the model header (~25 tokens with negative residuals well below $0.01).
- Carry-forward CTE in incremental mode adds the prior-balance row from before the lookback window. Backfill targets (`_ab_backfill_targets`) excluded from carry-forward — recomputed from genesis.
- `unique_key=["artemis_chain_id", "block_date"]` is the **partition** for delete+insert, not the row identity. Row identity is (chain, address, contract, block_date).
- Zero-address filter on the unpivot is the convention for mints/burns. Different tokens, different conventions — non-conforming tokens deviate silently.

### L2 — `vw_evm_address_balances_enriched`

The decoration layer. Every JOIN is LEFT JOIN — no row is dropped from the underlying fact. The decimals waterfall + pricing + dim flag joins decorate; NULL on any join propagates downstream.

Decimals waterfall (`resolve_token_decimals()`):
1. `enforced_token_decimals` from `gold_chains_metadata` (e.g. Tempo TIP-20 = 6).
2. `cm.decimals` from `vw_coingecko_token_contracts_canonical` — the (chain, contract)-unique CG surface that pricing also routes through.
3. `pc_token.decimals` from `gold_protocol_contracts` — fallback for CG-absent contracts.

NULL at all three tiers → `pow(10, NULL) = NULL` → `balance_native IS NULL` → downstream cube filter drops the row.

The Fork C5 anti-join (`is_circulating_for_this_token__scrubbed`) requires **both** filters to match:
- `pc.contract_type IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')`
- `pctr.relationship_type IN ('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')`

Plus chain-match on both sides of the JOIN (defense against cross-chain hex collisions). Plus `active_from <= block_date < active_to` — coverage of these temporal columns on the crosswalk is the gate for whether an address is excluded.

### L3 — `vw_evm_address_balances_labeled`

Not part of the current supply path. Reads enriched view + adds legacy address labels + `is_wallet`. Documented here because the legacy comparison-surface arm flows through chain-cousin labeled views — different filter semantics drive structural deltas the comparison surfaces.

### L4 — `build_supply_date_spine()` macro

Emits (chain, snapshot_date) per-chain date axis. CROSS JOIN of `gold_chains_metadata` (where `is_current=TRUE AND supply_start_date IS NOT NULL`) with a 5000-row generator.

Three operational modes:
1. **Explicit window** (backfill_start_date + backfill_end_date both set) — operator-provided dates per chain.
2. **Full-refresh per-chain anchor** (`flags.FULL_REFRESH` OR `fully_backfill_chains` non-empty) — from each chain's `supply_start_date` to `current_date`.
3. **Lookback** (default, incremental cadence) — last `lookback_days` across all eligible chains.

Bounded above by `current_date`. Bounded below by `supply_start_date` per chain. 5000-row generator caps the per-chain horizon.

**Spine partition correctness** is load-bearing — the `row_number() over (partition by cd.chain order by seq4()) - 1` anchors each chain at offset 0 and emits dense per-chain offsets. Naive `dateadd(day, seq4(), anchor)` would emit sparse offsets per chain, silently under-counting supply by ~N× for N chains. Regression-prone if a future refactor reverts this pattern.

### L5 — `agg_daily_evm_token_supply` (contract-grain wide-cube)

The supply truth-claim. Wide-cube design:
- `supply_usd_raw / supply_native_raw / holder_count_raw` — full universe, no Fork C5 zeroing.
- `supply_usd_scrubbed / supply_native_scrubbed / holder_count_scrubbed` — Fork C5 umbrella applied via `is_circulating_for_this_token` CASE-WHEN.
- `holder_count_dust_filtered` — **compositional** — Fork C5 + `balance_usd >= 0.005`.

Forward-fill via LEAD-derived `[valid_from, valid_to_exclusive)` intervals INNER JOINed to date spine. The last interval extends to `'9999-12-31'` to forward-fill the latest balance through the current snapshot.

The `balance_native > 0` filter at the join level is by-design — drops sub-dollar FLOAT precision noise, historical bad-data zombies, and mint-extraction misattributions. Side effect: the `_raw` flavor is "raw of Fork C5 umbrella," not "raw of all balances ever recorded" — naming convention worth flagging to consumers.

Detection bridge (`_sc_detected_contracts`) widens both the source CTE OR-group and the DELETE predicate when contracts are reclassified `stablecoin` after the last run. Gated by `enable_stablecoin_detection` var.

`balance_usd_legacy = COALESCE(balance_usd, balance_native)` is the legacy COALESCE-to-1 mirror — assumes stablecoin price ≈ $1 when pricing is missing. Used in `_scrubbed` USD. Correct for v1 cheat filter; semantic-debt for post-Phase 3 if cheat filter drops.

`metric_hash` keyed on `(block_date, chain, contract, token_asset_class)` — `token_symbol` excluded so SCD2 rebrands don't double rows. `MAX(token_symbol)` tie-break at the daily_supply CTE keeps the display column deterministic.

### L6 — `agg_daily_evm_token_supply_chain` (chain-grain rollup)

Chain-grain cube exists because `COUNT(DISTINCT address)` at chain-grain cannot be derived by SUMming the contract-grain cube's `holder_count_*` columns — cross-token wallets would double-count. Materializing fresh at chain-grain is the only correct path.

Native-denominated metrics omitted at chain-grain — SUM across multiple tokens mixes denominations meaninglessly.

Detection bridge **omitted** at chain-grain (no `contract_address` column to apply contract-flavored DELETE pred). Reclassifications older than the 7-day lookback require `--full-refresh` (gated by `allow_full_refresh_token_supply_chain`). Asymmetric coverage vs L5 — chain-grain numbers can drift from contract-grain numbers when reclassifications happen between full-refreshes.

Cleanup-orphan post-hook runs on chain-grain to clear (chain, asset_class) rows for retired contracts. L5 (contract-grain) does NOT have this hook — orphan contract rows on L5 persist until full-refresh.

### L7 — `vw_comparison_stablecoin_supply` (quality_hub comparison view)

3-way comparison surface — legacy / nextgen_raw / nextgen_scrubbed / external. **90-day window** at every CTE. **Ethereum-only**. Stablecoin universe from `get_stablecoin_contracts('ethereum')`.

Legacy arm reads `LEGACY_PROD.agg_daily_stablecoin_breakdown_with_labels_silver` — chain-asymmetric zeroing per `stablecoin_metrics_automatic_labels.sql:12-39`:
- ETH + TRON: premint + bridge zeroed
- SOL / CELO / TON / SUI / POLYGON / AVALANCHE / APTOS / KAIA / KATANA / NEAR: premint only
- Other chains: no zeroing

Nextgen `_scrubbed` arm applies Fork C5 umbrella symmetrically on every chain. Non-ETH/TRON parity drift attributable to this delta is structural and documented.

External arm = `cg.price_usd × cg.circulating_supply`. Vendor-side aggregate; CG's definition of "circulating" need not match on-chain holder-address SUM.

`status` thresholds read from `metrics_validation_thresholds` config via `read_validation_threshold` — threshold drift flips parity verdict silently across runs.

### L8 — `agg_comparison_chain_contract_date` (verdict cube)

Wide-form pivot per (run_date, block_date, chain, contract, metric). UNIONs the 5 vw_comparison_<metric> views. Incremental window pinned to last 7 days; historical comparison rows exist in prior `run_date` snapshots.

Status worst-of priority `fail > warn > pass > info`. Per-metric threshold dispatch via `build_threshold_case_expr` macro — computed once and reused across both diff axes (legacy-vs-scrubbed, legacy-vs-raw, scrubbed-vs-external) for query-plan optimization.

`pre_hook` deletes current `run_date` rows before re-running — if the cube fails mid-run, today's snapshot is empty until next successful run.

### L9 — `agg_comparison_chain_date` (chain-grain comparison cube)

Chain-grain rollup of L8 for sum-additive metrics, plus direct-from-chain-grain-cube reads for non-additive metrics. Two-arm CTE structure:

- **Sum-additive arm** (`transfer_volume_all` / `transfer_volume_p2p` / `transfer_count` / `supply`): SUMs L8 grouped by `(block_date, chain, metric)`. Diffs recomputed at chain grain — NOT inherited from contract-grain diffs (rolling up `rel_diff_*` would arithmetically diverge from a fresh chain-grain ratio). Filtered to `run_date = (select max(run_date) from L8)` so each refresh reads the most recent contract-grain snapshot.
- **Non-additive arm** (`stablecoin_dau` + `stablecoin_tokenholder_count`): COUNT(DISTINCT) at chain grain cannot be SUM-rolled from contract grain — a cross-token wallet would double-count. Sourced directly from chain-grain cubes — DAU from `agg_daily_evm_token_metrics_chain.unique_senders_{scrubbed,raw}`, holders from `agg_daily_evm_token_supply_chain.holder_count_{scrubbed,raw}`. Legacy arms still source `LEGACY_PROD` facts (no chain-grain pre-aggregated legacy table exists).

`status_overall` headlines `legacy_vs_scrubbed` for transfer-side metrics (`transfer_volume_all/p2p`, `transfer_count`, `stablecoin_dau`); for balance + external metrics it takes worst-of (`legacy_vs_raw`, `raw_vs_external`).

The non-additive arms' scope-mismatch caveat (Round 2 S3 inline comment in the cube SQL) is the load-bearing v2 risk: today the cube's `token_asset_class = 'stablecoin'` cheat filter equals the comparison `stablecoin_universe`, so the universe-bound filter is implicit. When the two diverge — e.g. universe narrows to ratified contracts only while the cube includes newly-classified contracts — the chain-grain comparison silently widens vs the contract-grain comparison views.

### L10 — `agg_comparison_homepage` (TT-7 strip feed)

Top-level rollup — one row per (run_date, metric, chain). 6 rows per snapshot on ETH (5 metrics: stablecoin_transfer_volume_all, stablecoin_transfer_volume_p2p, stablecoin_transfer_count, stablecoin_supply, stablecoin_dau, stablecoin_tokenholder_count).

Reads L9 filtered to `run_date = (select max(run_date) from L9)` and `block_date >= dateadd('day', -30, current_date)`. Window function `days_in_breach_30d` counts `status_overall IN ('warn', 'fail')` partitioned by (metric, chain). `row_number() over (partition by metric, chain order by block_date desc)` plus `WHERE recency_rank = 1` selects the most-recent-available block_date per (metric, chain).

`trend` column emits the raw 30d-breach integer count as varchar — Phase 1.5 ships the count itself; UX is expected to compose improving / stable / degrading badges from this in Phase 2.

The `latest_*` columns reflect "most recent available," not "as of today" — `latest_block_date` is the column consumers should read to understand which day's data the strip is showing.

---

## Catalog of silent failure modes

Failure modes that do NOT raise a dbt or Snowflake error, that an analyst would only notice by spot-checking. Numbered for cross-reference.

### NULL-cascade failures

1. **Decimals waterfall dead-end.** All three tiers (enforced / canonical / protocol_contracts) NULL → `balance_native IS NULL` → cube filter `balance_native > 0` drops the row. Surfaced and closed empirically for CG-absent stablecoins. Could re-surface if a new contract lands without protocol_contracts coverage AND CG-absent AND non-Tempo chain.

2. **Pricing NULL on current date.** CG daily observation finalizes T+1. `supply_usd_raw` under-states the most recent day. `lookback_days=7` self-heals next cron pass — but slim-slice runs, ad-hoc backfills, or post-merge regens dispatched during the current open day will snapshot pre-T+1 prices.

3. **Pricing exclusion (canonical Rule 2b).** Seed rows with `canonical_coingecko_token_id IS NULL` drop the (chain, contract) pair from the canonical view entirely. Pricing for the excluded contract is NULL — `balance_usd` is NULL — `supply_usd_raw` under-states for those contracts on all dates. `supply_usd_scrubbed` partially recovers via `balance_usd_legacy = COALESCE(balance_usd, balance_native)`.

4. **`holder_count_dust_filtered` NULL pricing.** Predicate `balance_usd >= 0.005` on NULL `balance_usd` evaluates to NULL → not counted. Addresses with pricing gaps are silently excluded from dust_filtered counts. Documented in the cube comments.

### Filter / scope failures

5. **`balance_native > 0` filter at L5** drops zero-balance dust holders. `holder_count_raw` semantically counts holders-with-positive-balance, not "all ever." Naming may mislead.

6. **`token_asset_class = 'stablecoin'` cheat filter.** v1-scoped. Post-Phase 3 expansion will widen — `balance_usd_legacy = COALESCE(balance_usd, balance_native)` substitution silently mis-prices non-stablecoin assets.

7. **`chains_seed.supply_start_date IS NULL`** drops the chain from the date spine → cube emits zero rows for that chain. Detective test exists but only fires after stablecoin activity is observed upstream — a chain in `metrics_enabled_chains()` without an anchor could silently produce zero supply until the test fires.

8. **Generator-row cap (5000)** in the date spine. Per-chain horizons cap at 5000 days from `supply_start_date`. Multi-decade chains hit the cap silently.

9. **Forward-fill `'9999-12-31'` sentinel.** The latest interval extends to `'9999-12-31'`. Bounded by the date spine, so practically capped at `current_date` in the cube. But any downstream consumer querying the enriched view + reconstructing intervals must respect this sentinel.

10. **Detection bridge in `metrics_enabled_chains()` rollout.** New chain added to the macro; the cube's chain-presence-detection auto-appends to `fully_backfill_chains`. But the detection runs at PARSE TIME via `run_query()` — if the cube is in an error state from a prior run, the detection may not fire. Operational gap, not a code bug.

### Dim-staleness failures

11. **`is_current=TRUE` snapshot semantic on protocol_contracts and crosswalk.** Fork C5 anti-join uses the CURRENT SCD2 slice. Historical reclassification re-attributes all historical balance rows under the new label. Audit-critical point-in-time queries should use as-of-date variants (Phase 3 work).

12. **Crosswalk `active_from`/`active_to` coverage.** If `active_from` is NULL, the predicate `pctr.active_from <= ab.block_date` evaluates to NULL (not TRUE), the anti-join skips the row, and the address counts as circulating. Future-dated `active_from` produces the same effect. Detective test on crosswalk completeness would catch this — current state of such a test is an open methodology gap.

13. **Stale deployed view DDL.** A view in `group:evm_core` lags its source code if a refresh selector targets only downstream groups. Documented separately in [`../../operations/dbt_refresh_selector_semantics.md`](../../operations/dbt_refresh_selector_semantics.md). Manifests as the consumer reading old logic from the materialized view object.

### Comparison-surface failures

14. **90-day window cap on comparison views.** Comparison surface caps at 90d trailing; the cube has multi-year history. Consumers reading the comparison view for older comparison cannot infer cube depth.

15. **Legacy arm chain-asymmetric zeroing vs nextgen symmetric Fork C5.** Structural delta on non-ETH/TRON chains. Documented in `supply.md` and `../legacy_methodology/asymmetries_verified.md`.

16. **External arm vendor methodology divergence.** CG `circulating_supply` is a vendor aggregate. Definition of "circulating" need not match on-chain holder SUM.

17. **Threshold drift in comparison config.** Verdict (`pass / warn / fail`) flips silently when thresholds in `metrics_validation_thresholds` change between runs.

### Operational failures

18. **Detection bridge gated by `enable_stablecoin_detection`.** When false, asset_class reclassifications older than the lookback window require `--full-refresh`. Default state per `dbt_project.yml` must be verified periodically.

19. **`allow_full_refresh_token_supply` lock switch.** Cube tagged `protect_from_full_refresh` — bare `--full-refresh` does NOT trigger a real full-refresh unless the var is also set. The lock prevents accidental 10B-row rebuilds but also means a "full-refresh" run without the var silently degrades to a 7-day incremental.

20. **Cleanup-orphan asymmetry.** Chain-grain cube clears retired (chain, asset_class) rows post-hook; contract-grain cube does not. Orphan contract rows on L5 persist until full-refresh.

---

## Open methodology gaps

Questions the audit could not resolve from the source code alone. Each represents a follow-up workstream candidate.

### G1. CG-absent stablecoin USD pricing

The 3-tier decimals waterfall recovers `balance_native` for CG-absent stablecoins. `balance_usd` remains NULL because pricing has no CG-absent path. `supply_usd_raw` under-states for these contracts; `supply_usd_scrubbed` recovers via `COALESCE-to-native` proxy ($1-per-token assumption). Three options outlined in `evm/cubes/CLAUDE.md` (cube-level JOIN to `gold_coingecko_token_contracts` directly, cube-level stablecoin-floor mechanism, or upstream contract-level price-override path). No canonical path ratified.

### G2. Crosswalk `active_from`/`active_to` coverage

The Fork C5 anti-join requires `active_from <= block_date < active_to`. NULL or future-dated `active_from` skips the anti-join silently. Is there a detective test on crosswalk row completeness for issuer/bridge addresses? If not, a contract's bridge balance could count as circulating until the crosswalk is patched.

### G3. Detection-bridge structural edge cases beyond the verified default

`enable_stablecoin_detection` defaults to `true` in `dbt_project.yml` — verified at the var declaration in the project file. Under normal cadence, asset_class reclassifications within the 7-day lookback window are retroactively backfilled via the bridge OR-clause on L5. Two structural edge cases remain on top of the default-true cadence:

(a) **L6 chain-grain detection bridge is OMITTED by design** — no `contract_address` column on the chain-grain target means a contract-flavored DELETE pred would parse-fail. Chain-grain reclassifications older than the lookback require explicit `--full-refresh` via `allow_full_refresh_token_supply_chain`. Chain-grain numbers can drift from contract-grain numbers across the reclassification window between full-refreshes.

(b) **Parse-time `run_query()` reliability** — `run_stablecoin_detection()` fires at PARSE TIME via Jinja and populates the `_sc_detected_contracts` session-temp bridge. If the parse-time query errors silently (upstream dim refresh in progress, transient Snowflake state), the bridge is empty and the cube's OR-clause skips → reclassifications in the lookback window are NOT retroactively backfilled until next successful run. The default-true var doesn't protect against this; run health observability is the gate.

Both are structural design choices, not bugs — but worth surfacing as known constraints on the default-true cadence so the next operator triaging "why didn't this contract backfill" has the failure modes named.

### G4. Spine generator capacity headroom

The macro emits 5000-row generator per chain. Earliest `supply_start_date` + 5000 days = effective horizon. As anchors shift earlier (operator-set), the cap could approach `current_date`. A monitor on `MIN(supply_start_date) + 5000 days - current_date` would surface the headroom margin.

### G5. Per-chain Fork C5 coverage matrix

Each chain has different counts of premint/bridge/treasury/peg_stability_mechanism contracts in the dim. The nextgen-vs-legacy parity delta on non-ETH/TRON chains depends on the umbrella's coverage relative to legacy's chain-asymmetric mapping. Per-chain accounting exists in `legacy_methodology/asymmetries_verified.md` but as a snapshot — does it drift over time?

### G6. Comparison-surface window vs cube depth

The 90-day window in `vw_comparison_stablecoin_supply` is a surface-level cap; the cube itself holds multi-year history. Is 90 days the right window for parity validation, or should the comparison surface mirror cube depth to catch long-tail divergences (e.g., a historical reclassification that drifts a year-old day's supply)?

### G7. External-arm reconciliation

CG `circulating_supply` is a vendor aggregate. When `external_value` diverges from `nextgen_raw_value`, is the delta driven by vendor methodology (CG's lockup adjustments, vesting schedules, etc.) or by an on-chain coverage gap? Today the comparison treats it as an `info`-severity sanity check — but the operational interpretation requires a per-contract reconciliation note.

### G8. Mint/burn marker convention

`fact_evm_token_transfers` unpivot drops `from_address = 0x0...0` and `to_address = 0x0...0` from the credit/debit unpivot. Tokens whose mint/burn convention is NOT zero-address (some governance tokens, some bridge wrappers) carry asymmetric balance flows. The supply derivation assumes `0x0` is the universal mint/burn marker. Per-token verification would surface non-conforming tokens.

### G9. FLOAT precision residual quantification

`fact_evm_address_balances.balance_raw` is FLOAT to handle adversarial sums that exceed `NUMBER(38,0)`. Sub-dollar negative residuals are dropped by L5's `balance_native > 0` filter. Cumulative residual per-token (across all addresses, all dates) is bounded by the model header comment as "well below $0.01" — but no test asserts this empirical bound.

### G10. `metric_hash` collision on asset_class drift

`metric_hash = MD5(block_date | chain | contract | asset_class)` excludes `token_symbol`. If a contract's `asset_class` drifts across runs (e.g., `stablecoin` → `lst` → `stablecoin`), two rows could coexist for the same (date, chain, contract) on different `asset_class` values. Bounded today by the cheat filter (only `stablecoin` is emitted). Post-Phase 3 the bound drops — what's the regression test for hash stability across asset_class churn?

---

## Cross-references to existing anti-patterns

These are previously-documented methodology stories. The audit's gap list above is anchored against these.

- **3-tier decimals fallback** — addresses Catalog item #1 (decimals NULL cascade) for CG-absent stablecoins. PR closing the story landed the `resolve_token_decimals()` macro + applied it across both EVM enriched views.
- **`holder_count_dust_filtered` compositional semantic** — addresses Catalog item #4 framing (the dust filter is compositional with Fork C5, not replacement). Doc home: cube-internal comments + `definitions/tokenholder_count.md`.
- **DAI Fork C5 structural-delta waiver** — addresses Catalog item #15 framing (legacy chain-asymmetric vs nextgen symmetric). Doc home: quality_hub validation thresholds (waiver row).
- **Seed-file landscape** — addresses Catalog items #11/#12 (dim staleness) via the seed-driven dim hygiene path. Doc home: protocol_contracts + crosswalk seed READMEs.
- **View-vs-cube refresh selector semantics** — addresses Catalog item #13 (stale deployed view DDL). Doc home: `../../operations/dbt_refresh_selector_semantics.md`.

---

## Cross-links

- Canonical supply definition: [`../definitions/supply.md`](../definitions/supply.md)
- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Comparison cube design: [`./qh_materialization_design.md`](./qh_materialization_design.md)
- Coverage gaps surface: [`./data_coverage_gaps.md`](./data_coverage_gaps.md)
- Cross-VM filter consistency: [`./cross_vm_filter_inconsistency.md`](./cross_vm_filter_inconsistency.md)
- Treasury / premint semantic alignment: [`./treasury_premint_semantic_alignment.md`](./treasury_premint_semantic_alignment.md)
- Legacy supply zeroing archaeology: [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md)
- Per-chain coverage matrix: [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)
- `resolve_token_decimals` macro: `nextgen_dbt/macros/evm/resolve_token_decimals.sql`
- `build_supply_date_spine` macro: `nextgen_dbt/macros/incremental/build_supply_date_spine.sql`
- `scrubbed_exclusion_*` macros: `nextgen_dbt/macros/comparison/`
- Production supply cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql`
- Chain-grain supply cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql`
- Enriched view: `nextgen_dbt/models/core/evm/vw_evm_address_balances_enriched.sql`
- Fact balances: `nextgen_dbt/models/core/evm/fact_evm_address_balances.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_supply.sql`
- Verdict cube: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_contract_date.sql`
- Refresh-selector runbook: `nextgen_dbt/documentation/operations/dbt_refresh_selector_semantics.md`
