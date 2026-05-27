# Pipeline Arms — Legacy + Nextgen (Canonical Reference)

**Status:** ratified canonical reference 2026-05-18. Self-contained per the durable-source-of-truth rule.
**Purpose:** authoritative documentation of the legacy stablecoin metrics pipeline arms + their nextgen equivalents. per ratified clarification: `_all`, `_p2p`, and `_artemis` are SEPARATE PIPELINE ARMS in legacy (not just filter labels on a shared pipeline). This doc inventories all three arms with empirical SQL cites + maps them to the nextgen `_observed` / `_filtered` flavor design.

## TL;DR

Legacy stablecoin metrics ship in **THREE SEPARATE PIPELINE ARMS** per chain (e.g., for Ethereum: `fact_ethereum_stablecoin_metrics_all`, `fact_ethereum_stablecoin_metrics_p2p`, `fact_ethereum_stablecoin_metrics_artemis`). Each arm has its own macro chain with its own filter set; they are not different filter applications of a shared base.

Nextgen ships **TWO FLAVORS** as paired columns in a single materialized cube:
- **`_observed`** — truly raw, no filters
- **`_filtered`** — legacy `_all` arm mirror (NULL/zero + COALESCE-to-1 minimum, scope details below)

**Mapping:**

| Legacy arm | Filter signature | Nextgen equivalent | Sunset status |
|---|---|---|---|
| `_all` | `transfer_volume > 0` + COALESCE-to-1 pricing | `_filtered` column on production cube | active (target of `_filtered` mirror) |
| `_p2p` | Transfer-type subset (p2p + cex_deposit + cex_withdrawal) + tx-level intra-CEX exclusion | NONE — sunset per ratified design | retired from QH/production consumption; legacy fact retained on disk |
| `_artemis` | `_all` base + MEV category exclusion + intra-CEX/MM same-app tx-level exclusion + rank-1 transfer collapse | NONE — sunset per ratified design | retired from QH/production consumption; legacy fact retained on disk |

## Legacy `_all` arm

**Macro:** `macros/stablecoins/stablecoin_metrics_all.sql`
**Output:** `fact_<chain>_stablecoin_metrics_all` table per chain (27 chains across legacy stack — see `agg_daily_stablecoin_breakdown_with_labels_silver.sql:35` `chain_list`)
**Upstream:** `fact_<chain>_stablecoin_transfers` (the chain-specific base transfers fact)

### Filter set (verified empirically)

The metric macro itself is thin:

```sql
-- stablecoin_metrics_all.sql:14-26 (paraphrased shape)
stablecoin_transfers as (
 select
 block_timestamp, tx_hash, from_address, contract_address, symbol, transfer_volume, to_address
 from {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }}
 where transfer_volume > 0
)
```

Filters applied at this layer:
1. **`transfer_volume > 0`** — NULL/zero amount filter
2. **COALESCE-to-1 for missing prices** — via `waterfall_stablecoin_prices.sql:39` `else 1` fallback (downstream USD pricing step)

That's it at the metric-macro layer. Upstream `fact_<chain>_stablecoin_transfers` may apply additional row-level filters (e.g., premint / bridge / peg_stability_mechanism address exclusion via the legacy `_premint_addresses` / `_bridge_addresses` dim joins). Those are inherited transparently by `_all`.

### Notably NOT in `_all`'s filter set

The `_all` arm metric macro does NOT apply:
- Self-transfer exclusion (`from_address != to_address`) at the macro layer
- Intra-CEX same-app exclusion
- MEV category exclusion
- Rank-1 transfer collapse
- Transfer-type subsetting

These are `_artemis` arm or `_p2p` arm exclusives (see below).

## Legacy `_p2p` arm

**Macro:** `macros/stablecoins/stablecoin_metrics_p2p.sql`
**Output:** `fact_<chain>_stablecoin_metrics_p2p` table per chain
**Status:** SUNSET ENTIRELY in nextgen consumption (Chris's ratify). Legacy fact retained on disk for historical reference; no nextgen mirror.

### Filter signature

The `_p2p` arm reads from a different upstream than `_all`: `fact_<chain>_p2p_stablecoin_transfers` (via the legacy macro chain). It applies a transfer-type subset on top:
- Wallet-to-wallet (`p2p`) + `cex_deposit` + `cex_withdrawal`
- Excludes `cex_internal` (intra-CEX tx-level same-app filter)

The specific filter SQL lives in the upstream `fact_<chain>_p2p_stablecoin_transfers` macro chain — a separate pipeline from the `_all` base.

### Nextgen correspondence

NONE. The `_p2p` arm is sunset entirely. Consumers needing the historical `_p2p` semantic continue to query the legacy fact on disk; no nextgen `_p2p` cube or column is planned.

The 8 wallet-dependent `labeled_transfer_type` values (`p2p`, `cex_deposit`, `cex_withdrawal`, `cex_internal`, `defi_deposit`, `defi_withdrawal`, `wallet_to_contract`, `contract_to_wallet`) continue to emit in nextgen labeled views per [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md) Option C ratify, but no metric-tier consumer aggregates on them in nextgen post-cutover.

Empirical magnitude (USDe ETH 2026-05-16): legacy `_p2p` arm = $16.6M (~4% of `_all` baseline) — transfer-type subset is small relative to `_all`.

## Legacy `_artemis` arm

**Macro:** `macros/stablecoins/stablecoin_metrics_artemis.sql` (~130 LOC)
**Output:** `fact_<chain>_stablecoin_metrics_artemis` table per chain
**Status:** SUNSET ENTIRELY in nextgen consumption (Chris's ratify). Legacy fact retained on disk for historical reference; no nextgen mirror. **Distinguishing methodology NOT inherited into `_scrubbed`** per ratified design.

### Filter signature (verified empirically)

The `_artemis` arm reads the same base transfers as `_all` and applies three additional layered filters NOT present in `_all`:

```sql
-- stablecoin_metrics_artemis.sql:39-76 (paraphrased shape)
artemis_mev_filtered as (
 -- Filter 1: MEV category exclusion (line 51)
 select st.*, ...
 from stablecoin_transfers st
 left join filtered_contracts dl on ...
 left join filtered_contracts dlt on ...
 where lower(from_category) != 'mev'
 and lower(to_category) != 'mev'
),
artemis_cex_filters as (
 -- Filter 2: intra-CEX/MM same-app exclusion (lines 53-65)
 select distinct tx_hash
 from artemis_mev_filtered
 where from_app = to_app
 and lower(from_sub_category) in ('cex', 'market_maker')
),
artemis_ranked_transfer_filter as (
 -- Filter 3: rank-1 transfer collapse per tx (lines 59-76)
 select artemis_mev_filtered.*,
 row_number() over (partition by tx_hash order by transfer_volume desc) AS rn
 from artemis_mev_filtered
 where tx_hash not in (select tx_hash from artemis_cex_filters)
)
-- Final: keep only rn = 1 per tx
```

Distinguishing filters NOT in `_all`:
1. **MEV category exclusion** — drop transfers where from_category or to_category is `'mev'`
2. **Intra-CEX/MM same-app exclusion** — drop entire tx_hash when from + to are within the same application AND in CEX or market_maker sub-categories
3. **Rank-1 transfer collapse** — per surviving tx_hash, keep only the highest-volume transfer (drops other transfers in the same tx)

### Nextgen correspondence

**NONE.** per ratified design: `_scrubbed` is the legacy `_all` filter set ONLY — nothing from `_artemis`. The three distinguishing `_artemis` filters above are NOT inherited into `_scrubbed` or any other nextgen column.

Consumers needing legacy `_artemis` values continue to query `fact_<chain>_stablecoin_metrics_artemis` on disk; no nextgen rebuild planned.

Empirical magnitude (USDe ETH 2026-05-16): legacy `_artemis` arm = $294.5M (-28% vs `_all` baseline $409.8M). The 28% reduction is the cumulative effect of MEV + intra-CEX + rank-1 collapse filters.

## Nextgen `_observed` flavor

**Materialization:** column in `agg_daily_token_transfer_metrics` (paired with `_filtered`) per the single-cube architecture (Chris's ratify + ratify ratify). See [`flavors/observed.md`](flavors/observed.md) for full definition.

**Filter set:** NONE. Pure aggregation over the labeled view with only universe filter (`token_asset_class = 'stablecoin'` for v1).

**Legacy correspondence:** NONE — `_observed` is a new shape. No legacy pipeline arm applied zero filters; `_observed` exposes the honest flow without methodology bias.

**Empirical magnitude (USDe ETH 2026-05-16):** `_observed` = $579M (+41% larger than `_all`). The +41% gap is `contract_to_contract` flows from Ethena mint/redeem mechanics that legacy `_all` drops via amount > 0 + upstream filters.

## Nextgen `_filtered` flavor

**Materialization:** column in `agg_daily_token_transfer_metrics` (paired with `_observed`). See [`flavors/filtered.md`](flavors/filtered.md) for full definition.

**Filter set:** legacy `_all` arm mirror. Per ratified design — nothing more, nothing less than legacy `_all`. Confirmed filters at the macro layer:
1. `coalesce(amount_usd, amount_native) IS NOT NULL AND > 0` (NULL/zero filter, mirrors `_all`'s `transfer_volume > 0`)
2. COALESCE-to-1 for missing prices (mirrors `_all`'s `waterfall_stablecoin_prices` fallback)

**OPEN: parity cube vs `legacy_all_filter.sql` macro scope reconciliation.** The parity cube `parity_agg_daily_evm_token_transfer_metrics.sql` may apply inline self-transfer + intra-CEX filters that the thinner `legacy_all_filter.sql` macro does not. Empirical match within 0.05% on USDe ETH 2026-05-16 (parity $409.6M vs `_all` $409.8M) suggests the over-filtering (if any) is small at scale for USDe, but may diverge for contracts with more self-transfer / intra-CEX flow. **Peter audit recommended pre-cutover** to confirm filter scope match between parity cube SQL + `legacy_all_filter.sql` macro + the upstream `fact_<chain>_stablecoin_transfers` filter inventory.

**Legacy correspondence:** `_all` arm (NOT `_artemis`, NOT `_p2p`).

**Empirical magnitude (USDe ETH 2026-05-16):** `_filtered` (via parity cube proxy) = $409.6M ≈ legacy `_all` $409.8M.

## Per-metric arm mapping

For each stablecoin metric, the legacy pipeline arm + nextgen equivalent:

| Metric | Legacy arm | Legacy macro | Nextgen flavor | Sunset? |
|---|---|---|---|---|
| `stablecoin_transfer_volume_all` | `_all` | `stablecoin_metrics_all.sql` | `_scrubbed` column on production cube | NO — active |
| `stablecoin_transfer_volume_p2p` | `_p2p` | `stablecoin_metrics_p2p.sql` | (none) | YES — retired (Chris's ratify) |
| `stablecoin_transfer_volume_artemis` | `_artemis` | `stablecoin_metrics_artemis.sql` | (none) | YES — retired (Chris's ratify) |
| `stablecoin_supply` | `_all` arm cousin (supply via stablecoin_breakdown chain) | various | `_scrubbed` column on supply cube | NO — active |
| `stablecoin_tokenholder_count` | `_all` arm cousin | various | `_scrubbed` column on supply cube | NO — active |
| `stablecoin_dau` | `_all` arm | computed via address-grain | `_scrubbed` column on transfer/address cubes | NO — active |
| `stablecoin_daily_txns` | `_all` arm | derived from transfer count | `_scrubbed` column | NO — active |

## Sunset implications

per ratified design:

1. **`_p2p` arm sunsets from QH/production:** the legacy `fact_<chain>_stablecoin_metrics_p2p` table remains on disk. No nextgen cube or column mirrors `_p2p`. Cleanup status of metric-tier consumers as of 2026-05-20:
   - ✅ `vw_comparison_stablecoin_transfer_volume_p2p.sql` — already deleted from `models/quality_hub/comparison/`.
   - ✅ `p2p_supply_*` columns + `eoa_addresses` join — already removed from supply cubes (PR #4736).
   - 📋 `vw_evm_p2p_transfer_metrics.sql`, `macros/comparison/legacy_p2p_filter.sql`, the `p2p` branch in `compare_stablecoin_volume_for_branch.sql`, and 6 `p2p_stablecoin_*` rows in `metric_catalog_seed.csv` are STILL PRESENT pending Option C cleanup.

2. **`_artemis` arm retired from QH/production:** the legacy `fact_<chain>_stablecoin_metrics_artemis` table remains on disk. No nextgen cube or column mirrors `_artemis`. The three distinguishing `_artemis` filters (MEV exclusion, intra-CEX same-app, rank-1 collapse) are NOT inherited anywhere in nextgen. Cleanup pending: the `artemis` branch in `compare_stablecoin_volume_for_branch.sql` and 4 `artemis_stablecoin_*` rows in `metric_catalog_seed.csv`.

3. **Consumer rebuild path:** when nextgen needs `_p2p` or `_artemis` semantic in the future, a separate ratify pass is required. Wallet tagging (`eoa_addresses`) trust concerns drove the sunset; rebuild trigger is when `eoa_addresses` is regenerated from a higher-trust source (per [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md)).

## Cross-references (in-repo only)

- [`flavors/README.md`](flavors/README.md) — canonical `_observed` + `_filtered` design overview
- [`flavors/observed.md`](flavors/observed.md) — `_observed` flavor definition
- [`flavors/filtered.md`](flavors/filtered.md) — `_filtered` flavor definition + open audit items
- [`flavors/migration_from_legacy.md`](flavors/migration_from_legacy.md) — migration sequencing
- [`flavors/decisions_log.md`](flavors/decisions_log.md) — chronological ratifications with tg msg IDs
- [`sunset_decisions_log.md`](sunset_decisions_log.md) — historical sunset log
- [`wallet_label_utilization_audit.md`](wallet_label_utilization_audit.md) — 8 wallet-dependent labels + Option C ratify
- [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) §"eoa_addresses assessment" — canonical EOA-join verdict (PR #4736)
- [`legacy_consumption_inventory.md`](legacy_consumption_inventory.md) — empirical `_p2p`/`_artemis` consumption inventory
- [`legacy_methodology/`](legacy_methodology/) — historical SQL archaeology (per-arm filter rationale + per-chain dispatch details)
- [`definitions/`](definitions/) — per-metric pages (arm-aware mapping per the table above)
- [`INDEX.md`](INDEX.md) — engineering team nav-pointer

## Relevant PRs

- **#4724** — D1 dispatch
- **#4727** — Bootstrap
- **#4731** — `trace-contract-pair-upstream` methodology skill
- **#4733** — `flavors/` ratified design docs
- **#4734** — A1 spine bug fix (supply rows expand 34x post-merge)
- **#4735** — drift-fix (this PR family) + INDEX + this `pipeline_arms.md` doc
- **#4736** — EOA partial drop + canonical `legacy_consumption_inventory.md` §"eoa_addresses assessment"
