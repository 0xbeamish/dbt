> **📍 Pipeline arm:** DAU is sourced from the `_all` arm. See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** paired `unique_senders_raw` + `unique_senders_scrubbed` columns on the chain-grain cube (wide-cube refactor has landed).

---

# `stablecoin_dau`

Daily active users — count of distinct `from_address` per (date, chain). The `_all` arm semantic: no MEV filter, no intra-CEX/MM exclusion (legacy `fact_<chain>_stablecoin_metrics_all` has no `labeled_transfer_type` column, so its `COUNT(DISTINCT from_address)` is taken across every transfer row).

## Legacy `_all` arm

Source: `fact_<chain>_stablecoin_metrics_all` (per-chain) materialized via [`macros/stablecoins/stablecoin_metrics_all.sql`](../../../macros/stablecoins/stablecoin_metrics_all.sql). The chain-grain DAU rollup is then `COUNT(DISTINCT from_address)` taken at the chain×date grain — verbatim from `vw_comparison_stablecoin_dau.sql`:

```sql
-- legacy chain-grain DAU rollup pattern
count(distinct from_address)::float as value
from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
where date >= dateadd('day', -90, current_date)
  and lower(contract_address) in (select contract_address from stablecoin_universe)
```

Aligned to the `_all` arm (not `_p2p` or `_artemis`) — the per-chain `_all` macro at line 16 applies only `where transfer_volume > 0`. No self-transfer exclusion, no intra-CEX/MM filter. This is the load-bearing decision that motivated the `legacy_all_filter` + `legacy_p2p_filter` macro split in #4516.

## Nextgen

Production chain-grain DAU: paired columns [`unique_senders_raw` + `unique_senders_scrubbed` on `agg_daily_evm_token_metrics_chain.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql) — `COUNT(DISTINCT from_address)` at chain×date grain over the labeled view filtered to `token_asset_class = 'stablecoin'`:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql (paired-column shape)
count(distinct from_address) as unique_senders_raw,
-- _scrubbed variant applies legacy_all_filter + transfer_category NOT IN ('mint','burn')
count(distinct case when amount_usd_legacy > 0 and transfer_category not in ('mint','burn') then from_address end) as unique_senders_scrubbed,
```

`_raw` keeps every distinct sender; `_scrubbed` mirrors legacy `_all`'s effective semantics by applying the NULL/zero filter and excluding mint/burn rows (the latter mirrors legacy's upstream zeroing chain — see "Mint/burn handling" below).

The parity-cube sibling for DAU has been retired in favor of this paired-column shape.

The quality_hub comparison view `agg_comparison_chain_date` reads both arms:
- `dau_legacy` — reads `fact_ethereum_stablecoin_metrics_all` (per-address legacy grain rolled up).
- `dau_nextgen_all` — SELECT `unique_senders_raw` from `agg_daily_evm_token_metrics_chain`.
- `dau_nextgen_scrubbed` — SELECT `unique_senders_scrubbed` from `agg_daily_evm_token_metrics_chain`.

The contract-grain DAU view (`vw_comparison_stablecoin_dau.sql`) retains an inline `legacy_all_filter` parity arm because `COUNT(DISTINCT from_address)` at contract-grain is non-additive across `labeled_transfer_type` rows — no cube can serve. Intentionally documented at the view's header.

## Mint/burn handling in `_scrubbed` DAU

`nextgen_scrubbed` DAU additionally excludes rows where `transfer_category IN ('mint', 'burn')` from the COUNT DISTINCT aggregation. This filter sits INSIDE the CASE-WHEN on the `_scrubbed` aggregation column at the wide cube (post-cutover); pre-cutover the parity comparison view layer applies it directly. The shared `legacy_all_filter` macro does NOT apply this filter — it's metric-specific.

**Why the filter is in `_scrubbed`**: legacy `_all` arm effectively excludes mint/burn rows via a two-step upstream zeroing chain (`agg_chain_stablecoin_transfers.sql:423-425` zeros `transfer_volume` for mint/burn rows → `stablecoin_metrics_all.sql:16`'s `WHERE transfer_volume > 0` filter drops them). The nextgen `legacy_all_filter` macro mirrors only the surface `> 0` filter, so mint senders (`0x0`) and burn-receiving senders leak through `_scrubbed` aggregations without the additional category filter.

**Empirical magnitude (USDY, 30-day ETH window)**: gap between legacy and nextgen `_scrubbed` DAU was ~66 distinct senders absent the filter; closes to 0 with the mint/burn exclusion. Per-day per-stablecoin delta typically falls in the +1 to +4 sender range — small in absolute terms, large enough to push tight-tolerance parity tests into the warn/fail band.

**Filter location** — the exclusion lives INSIDE the DAU column's CASE-WHEN, NOT in the shared `legacy_all_filter.sql` macro. The macro is consumed by parity cubes that emit `mint_volume_usd` / `burn_volume_usd` per-bucket columns and need mint/burn rows present. Same architectural pattern as `vw_comparison_stablecoin_transfer_volume_all`, which applies `labeled_transfer_type NOT IN ('mint','burn')` at the view layer for the analogous reason.

**Semantic tension (durable note)**: minters and burners ARE active addresses on chain — they signal real protocol activity (Tether treasury mint, MakerDAO redeem, sUSDe minting). Legacy convention treats these as mechanical issuer-flow rather than user-activity DAU. The `_scrubbed` flavor inherits legacy convention; if the canonical definition of "active addresses" shifts to include mechanical minters in a future revision, the `_scrubbed` DAU CASE-WHEN should be revisited. For now: `nextgen_scrubbed` excludes; `nextgen_all` includes. Consumers needing "all active addresses including issuers" read `nextgen_all`; consumers needing legacy-equivalent parity read `nextgen_scrubbed`.

**Deferred follow-up**: premint-sender exclusion is OPEN (whether legacy ETH/TRON DAU additionally excludes premint senders via the supply-side zeroing chain is unverified). Investigate post-cutover if a residual gap surfaces on premint-active contracts. See [`../flavors/scrubbed.md`](../flavors/scrubbed.md) "Open audit items" §4.

Cross-reference: [`../flavors/scrubbed.md`](../flavors/scrubbed.md) "Mint/burn exclusion for DAU + chain-grain transfer" subsection — canonical filter-set definition with the same magnitude empirical reference.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: empirically validated within parity band on ETH. Pricing-gap NULL rows contribute to nextgen DAU (since `COUNT(DISTINCT)` doesn't care about price); legacy contributes them too via `transfer_volume > 0` with the waterfall fallback. Drift comes from price-feed-induced row drops, not address-set differences.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect on the `_all` filter chain post-#4516 fix (the prior `apply_legacy_methodology_filters` macro was over-filtering self-transfer + intra-CEX/MM rows that legacy `_all` keeps — caused -12.8% USDC / -14% USDT drift). Empirically aligned per validation runs.

## Status

**Phase 1 covered** — parity cube cent-perfect against legacy on ratified chains/contracts. Round 1.5 dau_parity flip closed the last in-view re-derivation on the chain-grain path.

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Canonical `_scrubbed` definition: [`../flavors/scrubbed.md`](../flavors/scrubbed.md)
- Canonical `_raw` definition: [`../flavors/raw.md`](../flavors/raw.md)
- Production cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql`
- Filter macro: `nextgen_dbt/macros/comparison/legacy_all_filter.sql`
- Chain-grain comparison: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_date.sql` (dau_legacy + dau_nextgen_scrubbed + dau_nextgen_all arms)
- Contract-grain comparison (intentional inline): `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_dau.sql`
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F)
