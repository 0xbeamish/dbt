# `stablecoin_dau`

Daily active users — count of distinct `from_address` per (date, chain). The "all" semantic: no MEV filter, no intra-CEX/MM exclusion (legacy `fact_<chain>_stablecoin_metrics_all` has no `labeled_transfer_type` column, so its `COUNT(DISTINCT from_address)` is taken across every transfer row).

## Legacy

Source: `fact_<chain>_stablecoin_metrics_all` (per-chain) materialized via [`macros/stablecoins/stablecoin_metrics_all.sql`](../../../macros/stablecoins/stablecoin_metrics_all.sql). The chain-grain DAU rollup is then `COUNT(DISTINCT from_address)` taken at the chain×date grain — verbatim from `vw_comparison_stablecoin_dau.sql`:

```sql
-- legacy chain-grain DAU rollup pattern
count(distinct from_address)::float as value
from {{ source('LEGACY_PROD', 'fact_ethereum_stablecoin_metrics_all') }}
where date >= dateadd('day', -90, current_date)
  and lower(contract_address) in (select contract_address from stablecoin_universe)
```

Aligned to the `_all` branch (not `_p2p` or `_artemis`) — the per-chain `_all` macro at line 16 applies only `where transfer_volume > 0`. No self-transfer exclusion, no intra-CEX/MM filter. This is the load-bearing decision that motivated the `legacy_all_filter` + `legacy_p2p_filter` macro split in #4516.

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

Production does **not** apply the legacy `_all` filter chain (Phase 1 priced + Phase 2 NULL/zero amount filter); it counts every transfer row including price-gap-NULL contributions.

Parity sibling: [`parity_agg_daily_evm_token_metrics_chain.unique_senders`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain.sql) — chain-grain parity DAU cube I created in commit `d787b0714` on PR #4559. Applies `legacy_all_filter` macro inside the cube so methodology drift is contained at the cube layer.

The quality_hub comparison view `agg_comparison_chain_date` had three DAU arms post-thinning:
- `dau_legacy` — reads `fact_ethereum_stablecoin_metrics_all` (per-address legacy grain rolled up).
- `dau_nextgen` — SELECT `unique_senders` from `agg_daily_evm_token_metrics_chain`.
- `dau_parity` — SELECT `unique_senders` from `parity_agg_daily_evm_token_metrics_chain` (the chain-grain parity cube). Flipped from inline `legacy_all_filter` to cube SELECT in commit `18e1c50d9` (PR #4559 Round 1).

The contract-grain DAU view (`vw_comparison_stablecoin_dau.sql`) retains an inline `legacy_all_filter` parity arm because `COUNT(DISTINCT from_address)` at contract-grain is non-additive across `labeled_transfer_type` rows — no cube can serve. Intentionally documented at the view's header.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: empirically validated within parity band on ETH (Joanna decomp 2026-05-13). Pricing-gap NULL rows contribute to nextgen DAU (since `COUNT(DISTINCT)` doesn't care about price); legacy contributes them too via `transfer_volume > 0` with the waterfall fallback. Drift comes from price-feed-induced row drops, not address-set differences.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect on the `_all` filter chain post-#4516 fix (the prior `apply_legacy_methodology_filters` macro was over-filtering self-transfer + intra-CEX/MM rows that legacy `_all` keeps — caused -12.8% USDC / -14% USDT drift). Empirically aligned per Joanna validation runs.

## Status

**Phase 1 covered** — parity cube cent-perfect against legacy on ratified chains/contracts. Round 1.5 dau_parity flip (commit `18e1c50d9`) closed the last in-view re-derivation on the chain-grain path.

## Cross-refs

- Production cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql`
- Parity cube (chain-grain): `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_metrics_chain.sql`
- Filter macro: `nextgen_dbt/macros/comparison/legacy_all_filter.sql`
- Chain-grain comparison: `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_date.sql` (dau_legacy + dau_parity + dau_nextgen arms)
- Contract-grain comparison (intentional inline): `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_dau.sql`
- Decomp evidence: `~/farm-artemis-data/lumbergh/planning/2026-05-13-parity-filter-decomposition-joanna.md`
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F.
