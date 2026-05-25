---
title: SSOT cross-source delta audit — post-rematerialization investigation
description: Quantifies cross-source (legacy / nextgen_scrubbed / nextgen_raw / external) divergence on the QH SSOT cube. Identifies systemic root causes vs threshold-band artifacts vs methodology gaps. Reusable as a template for any future post-re-mat SSOT delta investigation.
last_updated: see commit history
---

# SSOT cross-source delta audit

This doc is a snapshot of cross-source divergence on `CORE.QUALITY_HUB.agg_comparison_chain_contract_date` (the contract-grain SSOT) immediately after a full rematerialization. It separates **real systemic divergence** from **threshold-band artifacts** from **methodology gaps that need design decisions** — so the next investigator can decide what to fix vs what to retune vs what to live with.

The methodology + query set are reusable. Re-run after any future SSOT rematerialization to refresh the findings.

---

## §1 — Snapshot scope

- **Source asset:** `CORE.QUALITY_HUB.agg_comparison_chain_contract_date` (contract-grain SSOT). Grain: `(run_date, block_date, chain, contract_address, metric)`.
- **Chain coverage:** ETH-only at audit time (`metrics_enabled_chains() = ['ethereum']`).
- **Universe row count:** ~67K rows / ~6K rows per metric / 11 metrics.
- **Source arms:** `legacy_value`, `nextgen_scrubbed_value`, `nextgen_raw_value`, `external_value`. See [`../nextgen_architecture/quality_hub_data_structure.md`](../nextgen_architecture/quality_hub_data_structure.md) §1 for the WIDE+LONG architecture + the per-source semantics.
- **Status axes:** five `status_*` columns dispatch the per-pair comparison verdicts. `status_overall` is the worst-of dispatch documented in `agg_comparison_chain_contract_date.sql`.

---

## §2 — Headline findings (status_overall distribution by metric)

| Metric | Rows | FAIL | WARN | PASS | INFO | FAIL rate |
|---|---|---|---|---|---|---|
| `stablecoin_tokenholder_count` | 7083 | 4489 | 0 | 2264 | 330 | **63.4%** |
| `stablecoin_transfer_count` | 5584 | 1347 | 0 | 3643 | 594 | 24.1% |
| `stablecoin_transfer_count_chain_token` | 5991 | 1347 | 0 | 3643 | 1001 | 22.5% |
| `stablecoin_transfer_count_symbol` | 6038 | 1322 | 0 | 3681 | 1035 | 21.9% |
| `stablecoin_supply` | 7098 | 1188 | 0 | 5707 | 203 | 16.7% |
| `stablecoin_dau_chain_token` | 5991 | 227 | 141 | 4622 | 1001 | 3.8% |
| `stablecoin_dau` | 5991 | 227 | 141 | 4622 | 1001 | 3.8% |
| `stablecoin_dau_symbol` | 6038 | 190 | 142 | 4671 | 1035 | 3.1% |
| `stablecoin_transfer_volume_all` | 5584 | 14 | 0 | 4974 | 596 | 0.3% |
| `stablecoin_transfer_volume_chain_token` | 5991 | 14 | 0 | 4974 | 1003 | 0.2% |
| `stablecoin_transfer_volume_symbol` | 6038 | 11 | 0 | 4990 | 1037 | 0.2% |

Three FAIL clusters at very different shapes — separate root-cause analysis below.

---

## §3 — Per-axis decomposition

`status_overall` for **transfer-side** metrics = `status_legacy_vs_scrubbed` only. For **balance-side** (supply + tokenholder_count) = worst-of `status_legacy_vs_raw` ∪ `status_raw_vs_external` (the contract-grain SSOT dispatches per the CASE in `agg_comparison_chain_contract_date.sql`).

| Metric | FAIL lg_vs_scrubbed | FAIL lg_vs_raw | FAIL raw_vs_external | Headline driver |
|---|---|---|---|---|
| `stablecoin_tokenholder_count` | 4489 | 4489 | 0 | lg_vs_raw (= lg_vs_scrubbed) |
| `stablecoin_transfer_count` | 1347 | 2086 | 0 | lg_vs_scrubbed |
| `stablecoin_transfer_count_chain_token` | 1347 | 3464 | 0 | lg_vs_scrubbed |
| `stablecoin_transfer_count_symbol` | 1322 | 3453 | 0 | lg_vs_scrubbed |
| `stablecoin_supply` | 87 | 488 | 1029 | raw_vs_external |
| `stablecoin_dau_chain_token` | 227 | 1574 | 0 | lg_vs_scrubbed |
| `stablecoin_dau` | 227 | 1574 | 0 | lg_vs_scrubbed |
| `stablecoin_dau_symbol` | 190 | 1545 | 0 | lg_vs_scrubbed |
| `stablecoin_transfer_volume_all` | 14 | 13 | 0 | lg_vs_scrubbed |

Key reads:

- **`tokenholder_count` lg_vs_scrubbed == lg_vs_raw == 4489 (identical).** The scrubbing predicate (`circulating_residual('holders')` = `total_holders - 5 components`) makes ZERO difference for these rows — `nextgen_scrubbed_value` ≡ `nextgen_raw_value` on every failing row. The 5 supply-component holder columns are nearly empty across the stablecoin universe (see §4.1). Root cause is NOT scrubbing logic — it's that the components describe a much smaller exclusion set than legacy's reserve-address methodology.
- **`transfer_count` 1347 fails on lg_vs_scrubbed, ~2x that on lg_vs_raw.** Scrubbed is closer to legacy than raw — directionally correct. But median magnitudes are tiny (§4.2).
- **`supply` only 87 fails on lg_vs_scrubbed (p50 rel diff = 0.1%).** Circulating-derivation arm matches legacy well. 1029 fails on `raw_vs_external` is the headline driver — CoinGecko methodology divergence.

---

## §4 — Per-cluster root-cause analysis

### §4.1 — `tokenholder_count` (cluster 1: scrubbing-predicate-no-op + dust-filter gap)

**Magnitude:** p50 rel diff = 29.8%, p90 = 91.3%, p99 = 99.8%. Half the FAIL rows have ≥30% holder-count gap; tail goes near-total.

**Diagnostic — direct query against `METRICS.EVM.daily_supply_metrics_chain_contract` for the top FAIL contracts surfaces this pattern:**

| Token | avg total_holders | bridged | treasury | premint | peg_stability | wrap_mint | derived circulating |
|---|---|---|---|---|---|---|---|
| USDT (`0xdac17f...`) | 3,861,409 | 4 | 1 | 0 | 0 | 0 | 3,861,403 |
| sUSD (`0xaca92e...`) | 139,833 | 0 | 0 | 0 | 0 | 0 | 139,833 |
| BUSD (`0x4fabb1...`) | 93,200 | 0 | 0 | 0 | 0 | 0 | 93,200 |
| PYUSD (`0x6c3ea9...`) | 19,908 | 0 | 0 | 0 | 0 | 0 | 19,908 |

For the bulk of stablecoins, **all 5 component-holder columns are zero or near-zero.** The `circulating_residual('holders')` macro subtracts essentially nothing, so `nextgen_scrubbed_value` ≡ `nextgen_raw_value` ≡ `total_holders`.

Legacy reports systematically fewer holders. Two component-level hypotheses for the gap:

1. **Dust-filter gap (most likely).** Legacy methodology applies a dust threshold (`balance >= 0.005 USD` or similar token-denominated floor) that excludes long-tail near-zero balances. Nextgen's `total_holders` is unfiltered (`balance_native > 0` only — see the supply cube SQL). The `holder_count_dust_filtered` flavor was dropped in #4988 as "arbitrary legacy-imitation" with no replacement. The gap is structural: legacy ≈ "holders above dust"; nextgen `total_holders` = "any positive balance."

2. **Component-labeling sparsity.** Even if the dust hypothesis is wrong, the 5 enumerated components don't cover legacy's reserve-address exclusion set. `gold_protocol_contracts` labels are sparse for most stablecoins — only a handful of bridged / treasury rows per major token. The remaining systemically-excluded addresses (legacy's `stablecoin_supply` zero-out set via the `stablecoin_metrics_automatic_labels` macro) are NOT enumerated as components in the post-#4988 design.

**Verification cut:** for USDT at p50, `legacy_value ≈ nextgen_scrubbed_value × 0.7` (legacy ≈ 70% of scrubbed). 30% of holders are "missing" from legacy — about 1.16M addresses. That's too many to be 5 enumerated reserve-types; consistent with a dust filter excluding the long tail of low-balance addresses.

**Recommendation:** ratify a position. Either (a) reintroduce a dust threshold at the supply-cube layer (add a 6th `<threshold>_holders` component column the `circulating_residual` macro subtracts), (b) accept that nextgen `tokenholder_count` is a higher-coverage metric than legacy and adjust the parity bands to expect a 20-30% systemic gap, or (c) decommission the lg_vs_scrubbed comparison axis for this metric entirely and rely on lg_vs_raw + external-arm cross-checks. Choice belongs to product / data lead.

### §4.2 — `transfer_count` cluster (cluster 2: threshold-band artifact, not data divergence)

**Magnitude:** p50 rel diff = 0.6%, p50 abs diff = 45 transfers. p90 = 8.5%, p99 = 93.1% (long tail).

**Threshold config** (`contracts/validation_thresholds.yml`):

```yaml
stablecoin_transfer_count:
  warn_relative: 0
  fail_relative: 0
  absolute_floor: 1                 # discrete-count floor (transfers)
```

`fail_relative: 0` + `absolute_floor: 1` means **any non-zero relative difference above 1-transfer absolute floor = FAIL.** The threshold band is set to "exact match required." A 45-transfer absolute gap on a 18K-baseline (0.2% relative) flunks because abs_diff > 1 AND rel_diff > 0.

This is **not** a data-quality issue. It's the threshold reporting "any drift" rather than "material drift." Two paths:

1. **Keep the band tight.** If product wants exact transfer-count parity ("counts should match exactly, anything else is signal"), the 22-24% FAIL rate is correct reporting. Operators interpret FAIL as "small drift detected, investigate if it grows."

2. **Relax the band.** If 0.6% drift is operationally acceptable (the median FAIL row diverges by 45 transfers on an 18K base), set `fail_relative: 0.01` + `warn_relative: 0.005`. Most fails reclassify to PASS; the long tail (p99 = 93%) stays surfaced.

The identical 1347 / 1347 / 1322 fail counts across the 3 grain views (`transfer_count`, `_chain_token`, `_symbol`) confirm the underlying `(contract, date)` set is the same — systemic across grain, not a per-grain bug.

**Recommendation:** ratify the band. Either keep aggressive (status quo) or relax to a non-zero `fail_relative`. The decision shapes 1300+ daily FAIL rows.

### §4.3 — `supply` cluster (cluster 3: `raw_vs_external` CG methodology divergence)

**Magnitude:**
- `lg_vs_scrubbed`: 87 fails / p50 rel diff = **0.1%** (well within `fail_relative: 0.0025` — circulating-derivation arm closely matches legacy).
- `lg_vs_raw`: 488 fails / p50 = 1.8% (raw = full-universe total; expected to exceed legacy's reserve-excluded value).
- `raw_vs_external`: 1029 fails / p50 = **47.4%** (CoinGecko's circulating-supply value is roughly half of `total_supply_usd`).

The headline FAIL is driven by `raw_vs_external`. The circulating-derivation works — `nextgen_scrubbed_value` mirrors legacy at the band level on most contract-days.

**Why does CG diverge so much from `nextgen_raw`?** CG publishes a vendor-specific "circulating supply" that excludes locked/team/treasury allocations under their own methodology. `nextgen_raw_value` = `total_supply_usd` (every address with positive balance × price). The two are measuring different concepts:
- `nextgen_raw_value` → "total supply on-chain"
- CG `circulating_supply` → "supply not held in known team/treasury/locked addresses, per CG curation"

The right comparison for CG is `nextgen_scrubbed_value` (also circulating-style). The current SSOT pivots CG against `raw_vs_external` — comparing CG circulating to nextgen full-universe is an apples-to-oranges axis.

**Recommendation:** repoint the CG comparison axis. Replace `raw_vs_external` with `scrubbed_vs_external` for supply (compare like-with-like — both arms are circulating-style). Alternatively, add a `scrubbed_vs_external` axis alongside the existing one and demote `raw_vs_external` to diagnostic-only. This drops `supply` FAIL rate substantially (from 16.7% to ~7% based on the lg_vs_raw band shape).

---

## §5 — Threshold breaches enumeration

Pull the row-level FAIL set (capped to the worst N per metric) for downstream consumer routing:

```sql
SELECT block_date, contract_address, metric,
       legacy_value, nextgen_scrubbed_value, nextgen_raw_value, external_value,
       rel_diff_legacy_vs_scrubbed, rel_diff_legacy_vs_raw, rel_diff_raw_vs_external,
       status_legacy_vs_scrubbed, status_legacy_vs_raw, status_raw_vs_external,
       status_overall, parity_status
FROM CORE.QUALITY_HUB.agg_comparison_chain_contract_date
WHERE status_overall = 'fail'
ORDER BY metric, rel_diff_legacy_vs_scrubbed DESC NULLS LAST
LIMIT 500;
```

For per-metric drill-downs at smaller cardinality, use the metric filter clauses in §4. The contract-address top-N queries in §4.1 are the load-bearing diagnostic for each cluster.

---

## §6 — Reusing this audit as a template

The audit is re-runnable. The queries below cover the full investigation shape; re-run them against the SSOT after any future rematerialization (`dbt run --select group:quality_hub --target prod`).

### §6.1 — Baseline distribution by metric

```sql
SELECT
  metric,
  COUNT(*)                                 AS rows_total,
  COUNT_IF(status_overall = 'pass')        AS pass_n,
  COUNT_IF(status_overall = 'warn')        AS warn_n,
  COUNT_IF(status_overall = 'fail')        AS fail_n,
  COUNT_IF(status_overall = 'info')        AS info_n
FROM CORE.QUALITY_HUB.agg_comparison_chain_contract_date
GROUP BY metric
ORDER BY fail_n DESC;
```

### §6.2 — Per-axis FAIL decomposition

```sql
SELECT
  metric,
  COUNT_IF(status_legacy_vs_scrubbed = 'fail') AS fail_lg_vs_scrubbed,
  COUNT_IF(status_legacy_vs_raw = 'fail')      AS fail_lg_vs_raw,
  COUNT_IF(status_scrubbed_vs_raw = 'fail')    AS fail_scrubbed_vs_raw,
  COUNT_IF(status_raw_vs_external = 'fail')    AS fail_raw_vs_external
FROM CORE.QUALITY_HUB.agg_comparison_chain_contract_date
GROUP BY metric
ORDER BY fail_lg_vs_scrubbed DESC;
```

### §6.3 — Magnitude percentiles per metric (FAIL rows only)

```sql
SELECT
  metric,
  COUNT(*) AS n_fail,
  ROUND(MEDIAN(rel_diff_legacy_vs_scrubbed) * 100, 1)                 AS p50_rel_lg_scrub_pct,
  ROUND(APPROX_PERCENTILE(rel_diff_legacy_vs_scrubbed, 0.9) * 100, 1) AS p90_rel_lg_scrub_pct,
  ROUND(APPROX_PERCENTILE(rel_diff_legacy_vs_scrubbed, 0.99) * 100, 1) AS p99_rel_lg_scrub_pct,
  ROUND(MEDIAN(rel_diff_legacy_vs_raw) * 100, 1)                      AS p50_rel_lg_raw_pct,
  ROUND(MEDIAN(rel_diff_raw_vs_external) * 100, 1)                    AS p50_rel_raw_ext_pct
FROM CORE.QUALITY_HUB.agg_comparison_chain_contract_date
WHERE status_overall = 'fail'
GROUP BY metric
ORDER BY n_fail DESC;
```

### §6.4 — Top-N contracts driving fail per metric

```sql
SELECT
  contract_address,
  COUNT(*)                                                      AS n_fail,
  ROUND(MEDIAN(rel_diff_legacy_vs_scrubbed) * 100, 1)           AS p50_rel_pct,
  ROUND(AVG(legacy_value), 0)                                   AS avg_legacy,
  ROUND(AVG(nextgen_scrubbed_value), 0)                         AS avg_scrubbed,
  ROUND(AVG(nextgen_raw_value), 0)                              AS avg_raw
FROM CORE.QUALITY_HUB.agg_comparison_chain_contract_date
WHERE metric = '<target_metric>' AND status_overall = 'fail'
GROUP BY contract_address
ORDER BY n_fail DESC
LIMIT 12;
```

### §6.5 — Cube-layer diagnostic (when scrubbed ≡ raw signals component-labeling sparsity)

```sql
SELECT
  contract_address,
  ROUND(AVG(total_holders), 0)         AS avg_total_holders,
  ROUND(AVG(bridged_holders), 0)       AS avg_bridged,
  ROUND(AVG(treasury_holders), 0)      AS avg_treasury,
  ROUND(AVG(premint_holders), 0)       AS avg_premint,
  ROUND(AVG(peg_stability_holders), 0) AS avg_peg_stab,
  ROUND(AVG(wrap_mint_holders), 0)     AS avg_wrap_mint
FROM METRICS.EVM.daily_supply_metrics_chain_contract
WHERE chain = 'ethereum'
  AND contract_address IN (<top-N contracts from §6.4>)
GROUP BY contract_address
ORDER BY avg_total_holders DESC;
```

### §6.6 — Threshold-band inspection

Cross-reference the band shape (warn / fail / absolute_floor / direction) against the magnitude p50 of the FAIL rows from §6.3. If `p50_rel * 100 < warn_relative`, the FAIL is driven by the absolute_floor or by tail rows, not by widespread band crossings. If `p50_rel > fail_relative`, the band is correctly catching real systemic divergence. Use this comparison to separate config artifacts from data drift.

Band source: `nextgen_dbt/contracts/validation_thresholds.yml` (`modules.comparison.metrics.<metric_name>`).

---

## §7 — Decision routing (this run's outputs)

Three findings need explicit ratify routing. None are blocking — current SSOT continues to serve — but each shapes the FAIL surface materially.

| Finding | Decision needed | Owner |
|---|---|---|
| `tokenholder_count` 63% FAIL driven by missing dust-filter on nextgen side + sparse 5-component labeling | (a) reintroduce dust threshold as 6th component, (b) accept ~25% systemic gap + relax bands, OR (c) decom the lg_vs_scrubbed axis for this metric | product / data lead |
| `transfer_count` 22% FAIL driven by `fail_relative: 0` band ("any drift = fail") | (a) keep tight (status quo), OR (b) relax to `fail_relative: 0.01` | product lead |
| `supply` 1029 FAIL driven by `raw_vs_external` apples-to-oranges (CG circulating vs cube total) | (a) repoint CG comparison to `scrubbed_vs_external` axis, OR (b) add new axis + demote current to diagnostic | data lead |

---

## §8 — Cross-references

- [`../nextgen_architecture/quality_hub_data_structure.md`](../nextgen_architecture/quality_hub_data_structure.md) — canonical SSOT architecture (WIDE+LONG asset pair, source-arm semantics, supply component-enumeration shape, `circulating_residual` macro invariant)
- [`../flavors/scrubbed.md`](../flavors/scrubbed.md) — `_scrubbed` flavor spec (transfer-side legacy `_all`-arm mirror); post-#4988 supply-side departure callout
- [`../gaps/qh_post_5066_rework.md`](../gaps/qh_post_5066_rework.md) — post-#5066 QH gap report (state of cube renames + comparison-view alignment)
- [`../pipeline_arms.md`](../pipeline_arms.md) — legacy 3-arm framework + nextgen 2-flavor mapping
- `macros/comparison/circulating_residual.sql` — derivation macro driving `nextgen_scrubbed_value` for supply + holders
- `models/quality_hub/comparison/agg_comparison_chain_contract_date.sql` — SSOT cube SQL + `status_overall` dispatch CASE
- `contracts/validation_thresholds.yml` `modules.comparison.metrics.*` — per-metric warn / fail / absolute_floor bands

Cross-link by PR # where stable:
- #5066 — cube naming + grain refactor (post-rename cube aliases)
- #5128 — cross-fleet routing companion (SSOT → frontend boundary)
- #5147 — quality_hub group warehouse migration to NEXTGEN_EVM_XL

---

## §9 — How to extend this audit

When a new metric ships into the SSOT, re-run §6.1 to confirm the baseline FAIL rate is stable (or to surface the new metric's behavior). Add the metric's row to §2's table.

When a threshold band changes, re-run §6.6 against the new bands.

When the supply-cube component set extends (e.g., a 6th component lands per §4.1 recommendation (a)), re-run §6.5 to confirm the `circulating_residual` macro subtracts the new component correctly.

The framing — 3 cluster shapes: real divergence / threshold-band artifact / methodology-gap — generalizes. Future audits should classify each FAIL cluster into one of those three shapes before proposing fixes.
