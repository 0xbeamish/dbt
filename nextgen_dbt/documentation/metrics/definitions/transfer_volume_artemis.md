> **⚠️ SUNSET STATUS:** the `_artemis` pipeline arm is **SUNSET ENTIRELY in nextgen consumption** per ratified design (2026-05-18 ratify). Legacy `fact_<chain>_stablecoin_metrics_artemis` table remains on disk for historical reference; no nextgen mirror is planned. **The `_artemis` arm's distinguishing methodology** (MEV exclusion + intra-CEX/MM same-app exclusion + rank-1 transfer collapse) is **NOT inherited into `_scrubbed`** — `_scrubbed` mirrors legacy `_all` arm ONLY (per ratified design). See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework.

---

# `stablecoin_transfer_volume_artemis`

Artemis-labeled MEV-filtered transfer volume — the `_all` universe minus rows where either side is labeled MEV, minus intra-CEX/MM round-trips, deduped to the max-volume transfer per `tx_hash`. Surfaces "economically meaningful" transfer activity for analytics products.

**Important:** legacy `_artemis` is a SEPARATE PIPELINE ARM (not a filter label on the shared base). It reads the same base transfers as `_all` and applies three additional layered filters NOT present in `_all`.

## Legacy `_artemis` arm

Source: [`macros/stablecoins/stablecoin_metrics_artemis.sql:1-130`](../../../macros/stablecoins/stablecoin_metrics_artemis.sql) — per-chain macro invoked by `fact_<chain>_stablecoin_metrics_artemis`.

Three load-bearing filters layered on the `_all` universe:

```sql
-- macros/stablecoins/stablecoin_metrics_artemis.sql:39-65
artemis_mev_filtered as (
 select ...
 from stablecoin_transfers st
 left join filtered_contracts dl on lower(st.from_address) = lower(dl.address)
 left join filtered_contracts dlt on lower(st.to_address) = lower(dlt.address)
 where lower(from_category) != 'mev' and lower(to_category) != 'mev'
),
artemis_cex_filters as (
 select distinct tx_hash
 from artemis_mev_filtered
 where from_app = to_app
 and lower(from_sub_category) in ('cex', 'market_maker')
),
artemis_ranked_transfer_filter as (
 select artemis_mev_filtered.*,
 row_number() over (partition by tx_hash order by transfer_volume desc) AS rn
 from artemis_mev_filtered
 where tx_hash not in (select tx_hash from artemis_cex_filters)
),
artemis_max_transfer_filter as (
 ...
 from artemis_ranked_transfer_filter
 where rn = 1
)
```

Joins `dim_all_addresses_labeled_gold` for the Artemis address labels (app + category + sub_category). The MEV exclusion is a direct WHERE on `from_category != 'mev'`; the intra-CEX/MM filter is a transaction-level exclusion (whole `tx_hash` dropped if both sides resolve to the same CEX or market_maker app); the max-transfer-per-tx rule collapses multi-leg transactions to a single representative leg.

Empirical magnitude (USDe ETH 2026-05-16): legacy `_artemis` = $294.5M (-28% vs `_all` baseline $409.8M). The 28% reduction is the cumulative effect of MEV + intra-CEX + rank-1 collapse filters.

## Nextgen — NO mirror (sunset)

Per ratified design ratify: the `_artemis` arm is sunset entirely from nextgen consumption. No nextgen cube or column mirrors legacy `_artemis`.

**Critically, the `_artemis` distinguishing filters are NOT inherited into nextgen `_scrubbed`.** per ratified design, `_scrubbed` is the legacy `_all` arm filter set ONLY — nothing from `_artemis`. The three `_artemis` filters (MEV exclusion, intra-CEX/MM same-app exclusion, rank-1 transfer collapse) are NOT reproduced anywhere in nextgen.

**Why sunset:** combination of (a) wallet-tagging trust concern (the `_artemis` filter chain depends on the same `is_wallet` derivation that underlies the `_p2p` sunset — see [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md)), and (b) labels-dim integration complexity (the `dim_all_addresses_labeled_gold` legacy dim isn't directly available in nextgen).

**Sunset cleanup status** (as of 2026-05-20):
- 📋 `_artemis` branch in `macros/comparison/compare_stablecoin_volume_for_branch.sql` macro — STILL PRESENT
- 📋 4 `artemis_stablecoin_*` entries in `nextgen_dbt/models/metrics/seeds/metric_catalog_seed.csv` — STILL PRESENT
- 📋 Per-chain `compare_*_stablecoin_volume.sql` test files — still carry `_artemis` branch invocation in many cases (Phase 5 Option C cleanup pending)

**What stays:** legacy `fact_<chain>_stablecoin_metrics_artemis` table remains on disk for historical reference.

**Consumer rewrite:** there is no nextgen equivalent. Consumers needing legacy `_artemis` values continue to query the legacy fact directly. No rewrite recipe.

## Rebuild path

A nextgen `_artemis` cube would require:
1. Wallet tagging rebuild (same prerequisite as `_p2p`)
2. Labels-dim integration into nextgen (`dim_all_addresses_labeled_gold` or equivalent)
3. New ratify pass on whether the `_artemis` semantic is still valuable post-cutover

No rebuild planned in the near term.

## Status

**SUNSET** (Chris's ratify ratify, 2026-05-18). No nextgen consumption. Legacy facts on disk for historical reference only. **Methodology NOT inherited into `_scrubbed`.**

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Why `_scrubbed` is NOT `_artemis`: [`../flavors/scrubbed.md`](../flavors/scrubbed.md) "What is EXPLICITLY NOT in `_scrubbed`" section
- Wallet label sunset audit: [`../wallet_label_utilization_audit.md`](../wallet_label_utilization_audit.md)
- Sunset decisions log: [`../flavors/decisions_log.md`](../flavors/decisions_log.md)
- Legacy dim source: `models/dimensions/dim_all_addresses_labeled_gold.sql` (legacy tree)
