# Quality Hub Comparison Cube — Materialization vs View-Mode Design Analysis

> **2026-05-26 superseded:** the `agg_comparison_chain_contract_date` and
> `vw_comparison_*` stack discussed below has been retired in favor of
> `agg_quality_hub_metric_observations` plus derived pairwise/grid views. This
> file remains as historical analysis of the prior materialization decision.

**Status:** Decision locked — keep materialized. Conditional on LEGACY comparison arm remaining active. See §Future paths for the retirement trigger.

**Purpose:** Document the view-vs-cube design question for `agg_comparison_chain_contract_date` and the five `vw_comparison_*` views that feed it. Covers source architecture, empirical scan profiles, Snowflake predicate-pushdown behavior, and the two structural changes that would make view-mode viable.

**Cross-ref:** `models/quality_hub/comparison/agg_comparison_chain_contract_date.sql` · `models/quality_hub/comparison/vw_comparison_*.sql` · `documentation/metrics/nextgen_architecture/schema.md`

---

## Source map — five comparison views and their arms

Each of the five QH comparison views reads two arms: a LEGACY arm against `PC_DBT_DB.PROD` tables and a nextgen arm against `METRICS.EVM` cubes.

| View | LEGACY arm | Nextgen arm |
|---|---|---|
| `vw_comparison_stablecoin_transfer_volume_all` | `fact_ethereum_stablecoin_metrics_all` | `daily_transfer_metrics_chain_contract_transfer_type` |
| `vw_comparison_stablecoin_transfer_count` | `fact_ethereum_stablecoin_metrics_all` | `daily_transfer_metrics_chain_contract_transfer_type` |
| `vw_comparison_stablecoin_supply` | `agg_daily_stablecoin_breakdown_with_labels_silver` | `daily_supply_metrics_chain_contract` |
| `vw_comparison_stablecoin_dau` | `fact_ethereum_stablecoin_metrics_all` | `daily_transfer_metrics_chain_contract_address_transfer_type` |
| `vw_comparison_stablecoin_tokenholder_count` | `agg_daily_stablecoin_breakdown_with_labels_silver` | `daily_supply_metrics_chain_contract` |

Read multiplicity when the cube CTAS evaluates all five views in a single UNION ALL:
- `fact_ethereum_stablecoin_metrics_all`: **3×** (transfer_volume, transfer_count, dau)
- `agg_daily_stablecoin_breakdown_with_labels_silver`: **2×** (supply, tokenholder_count)

The nextgen arms already read pre-aggregated `METRICS.EVM` cubes. All scan cost attributable to view-mode comes from the two LEGACY_PROD tables above.

---

## Empirical scan profiles

> **Snapshot note:** Numbers below were measured at a specific point in time on `NEXTGEN_EVM_XL` (single-cluster XL, 16 credits/hour) with result cache disabled (`ALTER SESSION SET USE_CACHED_RESULT = FALSE`). The warehouse's local micro-partition cache was not cleared. Use these as directional magnitude — the 100×+ order-of-magnitude gap between legacy and nextgen arms is structural, not a measurement artifact.

### Per-arm isolated reads (90-day window, ETH stablecoin universe, contract grain)

| Arm | Table | Wall time | GB scanned |
|---|---|---|---|
| Legacy arm 1 | `fact_ethereum_stablecoin_metrics_all` | 1.4s | 5.2 GB |
| Legacy arm 2 | `agg_daily_stablecoin_breakdown_with_labels_silver` | 36s | 1,634 GB |
| Nextgen (3 cubes combined) | `daily_transfer_metrics_chain_contract_transfer_type` + `daily_supply_metrics_chain_contract` + `daily_transfer_metrics_chain_contract_address_transfer_type` | 12s | 7.4 GB |

`agg_daily_stablecoin_breakdown_with_labels_silver` is the dominant cost. Read twice under the cube CTAS: ~3,270 GB from that table alone. The 90-day stablecoin-universe filter does not effectively prune its micro-partitions.

### Full view-mode expansion (cold warehouse)

All five views UNION ALL'd, no additional filtering beyond what each view applies internally:

| Query shape | Wall time | GB scanned |
|---|---|---|
| All 5 views, 90d, all contracts, no outer filter | 189s | 4,515 GB |
| 7-day outer `block_date` filter | 155s | 3,487 GB |
| Single-contract + single-day outer filter | 164s | 3,402 GB |

A second run of the no-filter shape immediately after the first (warehouse still active) produced 187s / 4,515 GB — effectively identical. The data volume exceeds what XL's local SSD cache can retain between FE sessions.

### Concurrent user test (3 simultaneous queries, NEXTGEN_EVM_XL)

| Query | Wall time | Queue time |
|---|---|---|
| 3 views (transfer + count + supply) | 124s | 0s |
| 2 views (dau + tokenholder) — both with heavy legacy arms | 285s | 0s |
| 2 views (transfer + supply), single-contract filter | 110s | 0s |

No queueing. XL has sufficient concurrency slots for at least 3 simultaneous scans of this profile. The bottleneck is per-query scan time, not concurrency headroom. Per-user latency under concurrency: 110–285s.

---

## Why predicate pushdown does not help

A key hypothesis for view-mode usability was that outer FE filters (by contract or date) would push through the view stack and reduce the `agg_daily_stablecoin_breakdown_with_labels_silver` scan. Empirically, this does not happen.

The each comparison view's legacy CTE uses this shape:

```sql
with stablecoin_universe as (
    select lower(contract_address) as contract_address
    from GOLD.PROTOCOLS_METADATA.protocol_contracts
    where chain = 'ethereum' and asset_class = 'stablecoin' and is_current = true
),
legacy as (
    select date::date as block_date, ... sum(...) as value
    from PC_DBT_DB.PROD.agg_daily_stablecoin_breakdown_with_labels_silver
    where date >= dateadd('day', -90, current_date)
      and chain = 'ethereum'
      and lower(contract_address) in (select contract_address from stablecoin_universe)
    group by 1, 2, 3
)
```

The `group by 1, 2, 3` aggregation produces a new logical relation. An outer predicate on `block_date` or `contract_address` applied to the view's output cannot be pushed back through the GROUP BY and the UNION ALL into the underlying table scan. Snowflake's optimizer does not perform this cross-aggregation predicate pushdown for this query shape.

Result: every FE query against the view stack — regardless of how narrow the filter — triggers the full 90-day scan of `agg_daily_stablecoin_breakdown_with_labels_silver`. The outer filter only reduces the returned row count, not the input scan.

The one partial exception: a date-only outer filter (no contract filter) on the CTAS's `latest_window` CTE provides a modest reduction (~23% scan reduction from 4,515 to 3,487 GB at 7-day). This is a different shape — the UNION ALL output is filtered before the GROUP BY materializes in the CTAS — but even at 3,487 GB / 155s it is not FE-usable.

---

## CTAS warm-cache vs cold view-mode: reconciling the numbers

The cube's daily incremental CTAS (as measured across production runs) scans approximately 500–940 GB per run at 110–190s. Direct view-mode queries on a cold warehouse scan 3,500–4,500 GB at 155–190s.

The CTAS figure is lower because:

1. **Warehouse cache warmth**: The CTAS runs 4–6 times/day on `NEXTGEN_EVM_XL`. Between runs, recently accessed micro-partitions from both LEGACY tables remain in the warehouse's local SSD cache. Repeated CTAS scans hit cached partitions, reporting lower bytes read from remote storage. FE sessions do not benefit from this warming — they encounter a cold or evicted cache.

2. **Query plan scope**: The CTAS applies a 7-day `latest_window` filter which, combined with warm cache, reduces effective remote I/O. An FE query issuing a standalone 7-day filter against a cold warehouse still sees ~3,487 GB because the micro-partitions for the supply table have been evicted.

The takeaway: the CTAS scan figures reflect an actively-warmed warehouse. They do not represent what the FE would see on first load or after any idle gap.

---

## Materialization amortization

The cube materializes to 2,756 rows (~245 KB). Every FE read against the materialized table scans that 245 KB in <2s regardless of filter shape. FE result cache (Snowflake result cache or application-layer cache) further reduces this.

```
Materialized refresh:  4–6 runs/day × ~0.52 credits/run ≈ 2.6 credits/day
FE queries (28/day):   28 × <0.001 credits           ≈ 0.03 credits/day
Total:                                                 ≈ 2.6 credits/day
```

View-mode at the same FE volume (using cold-query numbers as the conservative baseline):
```
28 FE queries/day × ~155s × 0.00444 cr/s ≈ 19 credits/day
```

Materialized wins 7× on credits. It wins by two orders of magnitude on per-query latency (189s vs <2s).

---

## Decision: keep materialized (current state)

**The decision to keep `agg_comparison_chain_contract_date` materialized is conditional on the LEGACY comparison arm remaining active in the five `vw_comparison_*` views.**

The logic is:

- While the LEGACY arm exists, the five views expand to ~3,500–4,500 GB per cold query. No filter shape makes this FE-usable.
- The cube refresh amortizes that cost to a single daily scan shared across all FE readers.
- Dropping the cube forces every FE query to pay the full cold scan independently.

An FE caching strategy (client-side or application-layer) can hide the materialization lag from users but does not change the underlying cost: the first load and any regenerate still pay 150–285s. That is not acceptable for an interactive tool.

This decision should be revisited when the LEGACY arm retires (see §Future paths).

---

## Future paths to view-mode viability

### Path A — LEGACY arm retirement

When the comparison migration is complete and the five `vw_comparison_*` views drop their LEGACY_PROD CTEs, the scan profile collapses:

- Legacy arm read count drops from 5 reads of two heavy tables to 0
- The UNION ALL expansion becomes 5 reads of `METRICS.EVM` cubes only
- Combined nextgen arm scan: ~7 GB, ~15s (measured)
- Per-FE-query cost in view-mode: ~15s, ~0.07 credits

At that point, view-mode becomes both cost-neutral and latency-acceptable. The cube's break-even drops from ~5 FE queries/day to ~0.1 FE queries/day — any meaningful FE traffic justifies keeping it materialized, but the penalty for dropping it becomes negligible.

**Trigger for re-evaluation:** deprecation of `fact_ethereum_stablecoin_metrics_all` and `agg_daily_stablecoin_breakdown_with_labels_silver` as QH comparison sources.

### Path B — Pre-aggregated supply table (during migration)

If view-mode is needed before LEGACY retirement, the supply table is the single lever. `agg_daily_stablecoin_breakdown_with_labels_silver` scans 1,634 GB per read because it is a wide silver table not optimized for the stablecoin-universe grain the comparison views need.

A materialized pre-aggregation at that grain — analogous to how `agg_external_peg_summary` shields the CoinGecko view cascade from `agg_quality_hub_summary` — would reduce the per-read cost from 1,634 GB to the stablecoin-universe output (~7 GB). Two views reading it twice would then scan ~14 GB instead of ~3,270 GB.

Shape:
```sql
-- new model: agg_stablecoin_breakdown_for_comparison (or similar)
-- materialized="table", refreshed daily
-- grain: (date, chain, contract_address) WHERE asset_class = 'stablecoin' AND is_current
-- columns: supply sum, holder count (what vw_comparison_stablecoin_supply + _tokenholder_count need)
```

The `vw_comparison_stablecoin_supply` and `vw_comparison_stablecoin_tokenholder_count` legacy CTEs would be re-pointed to this pre-aggregated table rather than the raw silver. Cost delta: each view's legacy scan drops from 1,634 GB to ~7 GB.

This path eliminates the dominant scan bottleneck without waiting for full legacy retirement. It is a smaller scope change than Path A and does not change the comparison semantics.

---

## Related PRs and tracking

- `#4899` — FULL OUTER JOIN refactor for comparison views (alignment of key-union logic across arms)
- `#4901` — canonical tokenholder count source (`vw_comparison_stablecoin_tokenholder_count` re-point)
- `gokustats#5620` — asset-coupling refactor (affects comparison arm source coupling to legacy asset classification)

The Path B pre-aggregated supply table is not yet tracked as a PR. If Path B is selected, a new PR should be filed targeting the `vw_comparison_stablecoin_supply` and `vw_comparison_stablecoin_tokenholder_count` legacy CTE re-points.
