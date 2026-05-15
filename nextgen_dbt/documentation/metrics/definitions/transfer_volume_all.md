# `stablecoin_transfer_volume_all`

Gross stablecoin transfer volume per (date, chain, contract, from_address), summed over every transfer event the chain emits with `transfer_volume > 0`. The "all" branch — no self-transfer exclusion, no intra-CEX/MM filter, no MEV filter.

## Legacy

Source: [`macros/stablecoins/stablecoin_metrics_all.sql:1-80`](../../../macros/stablecoins/stablecoin_metrics_all.sql) — per-chain macro invoked by `fact_<chain>_stablecoin_metrics_all`.

The macro reads `fact_<chain>_stablecoin_transfers`, applies a single filter (`transfer_volume > 0`), then `SUM(transfer_volume)` grouped to per-(date, from_address, contract) grain. The full Phase 1+2 filter chain is two lines:

```sql
-- macros/stablecoins/stablecoin_metrics_all.sql:15-16
from {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }}
where transfer_volume > 0
```

Pricing is applied downstream via the `waterfall_stablecoin_prices` macro at line 50 — when the price feed has no entry the waterfall falls back to `else 1`, meaning "1 native unit = $1" for stablecoin contracts. Mirroring that fallback verbatim is what `nextgen_dbt/macros/comparison/legacy_all_filter.sql` does on the nextgen side (via `coalesce(amount_usd, amount_native) as amount_usd_legacy`).

## Nextgen

Production cube: [`nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql:103-167`](../../models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql).

Reads `vw_evm_token_transfers_labeled` (the labeled view that carries dim enrichment + EOA labels). Per-(date, chain, contract, token_symbol, asset_class, labeled_transfer_type) grain:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_transfer_metrics.sql:150-152
sum(amount_usd) as transfer_volume_usd,
sum(amount_native)::float as transfer_volume_native,
count(*) as transfer_count,
```

Production cube does **not** apply the legacy `waterfall` fallback — rows with `amount_usd IS NULL` (no price feed) drop their USD contribution. This is the intentional methodology delta vs legacy.

Parity sibling: [`nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql). Applies `legacy_all_filter` macro (Phase 1 priced + Phase 2 NULL/zero amount) + Fork F CASE-WHEN zeroing on `is_from_address_circulating AND is_to_address_circulating`. Output column `transfer_volume_usd` is the cent-perfect mirror of legacy.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: pricing-gap drift only — rows where `amount_usd IS NULL` (no coingecko price for that contract on that date) drop their contribution on the nextgen side but contribute `amount_native * 1` on the legacy side. Bounded; for ratified stablecoins ~zero.
- **Parity vs legacy (lg ↔ parity)**: cent-perfect for Phase 1 priced + Phase 2 NULL/zero filter chain. Empirically validated on USDC/USDT/DAI ethereum 2025-2026 windows; within parity band (warn_relative `0.5%`, fail_relative `1.5%` per `_validation_thresholds.yml`).

## Status

**Phase 1 covered** — parity cube cent-perfect against legacy on ratified chains/contracts. Production cube is the post-migration target and intentionally diverges on pricing-gap handling.

## Cross-refs

- Parity cube: `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_transfer_metrics.sql`
- Filter macro: `nextgen_dbt/macros/comparison/legacy_all_filter.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql`
- Chain-grain rollup: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_metrics_chain.sql` (`transfer_volume_usd` column)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F).
- Decisions: [`../decisions_log.md`](../decisions_log.md) Fork A=F (fix-on-fold-in).
