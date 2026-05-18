> **📍 Pipeline arm:** DAU is sourced from the `_all` arm. See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** `unique_senders` column on the transfer-volume cube; will be paired with a `_scrubbed`-flavored variant post-Phase-2 cutover.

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

Production chain-grain DAU: column [`unique_senders` on `agg_daily_evm_token_metrics_chain.sql:122`](../../models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql) — `COUNT(DISTINCT from_address)` at chain×date grain over the labeled view filtered to `token_asset_class = 'stablecoin'`:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql:119-123
sum(amount_usd) as transfer_volume_usd,
count(*) as transfer_count,
count(distinct transaction_hash) as unique_transactions,
count(distinct from_address) as unique_senders,
count(distinct to_address) as unique_receivers,
```

Production does **not** apply the legacy `_all` filter chain (NULL/zero amount + COALESCE-to-1); it counts every transfer row including price-gap-NULL contributions. This is the `_raw`-flavor semantic.

Parity sibling (current, pre-cutover): [`parity_agg_daily_evm_token_metrics_chain.unique_senders`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain.sql) — chain-grain parity DAU cube created on PR #4559. Applies `legacy_all_filter` macro inside the cube so methodology drift is contained at the cube layer. This is the `_scrubbed`-flavor semantic for DAU.

Post-Phase-2 cutover (per [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md)), the production cube will gain paired `unique_senders_raw` + `unique_senders_scrubbed` columns; the parity sibling retires.

The quality_hub comparison view `agg_comparison_chain_date` has three DAU arms:
- `dau_legacy` — reads `fact_ethereum_stablecoin_metrics_all` (per-address legacy grain rolled up).
- `dau_nextgen` — SELECT `unique_senders` from `agg_daily_evm_token_metrics_chain` (= `_raw`-flavor).
- `dau_parity` — SELECT `unique_senders` from `parity_agg_daily_evm_token_metrics_chain` (= `_scrubbed`-flavor, current pre-cutover materialization).

The contract-grain DAU view (`vw_comparison_stablecoin_dau.sql`) retains an inline `legacy_all_filter` parity arm because `COUNT(DISTINCT from_address)` at contract-grain is non-additive across `labeled_transfer_type` rows — no cube can serve. Intentionally documented at the view's header.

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
- Parity cube (chain-grain, pre-cutover): `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain.sql`
- Filter macro: `nextgen_dbt/macros/comparison/legacy_all_filter.sql`
- Chain-grain comparison: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_date.sql` (dau_legacy + dau_parity + dau_nextgen arms)
- Contract-grain comparison (intentional inline): `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_dau.sql`
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F)
