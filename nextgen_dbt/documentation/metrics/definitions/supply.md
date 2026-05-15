# `stablecoin_supply`

Point-in-time stablecoin supply per (date, chain, contract) — `SUM(balance)` across every holder address at a given date, with premint/bridge addresses zeroed per the per-chain umbrella defined in `stablecoin_metrics_automatic_labels`.

## Legacy

Source: [`models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql`](../../../models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql) — rolls up `ez_<chain>_stablecoin_metrics_by_address_with_labels` per-chain models, each of which is materialized via `stablecoin_metrics_automatic_labels` macro.

The supply-zeroing logic lives in [`macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`](../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) — the row-level CASE that zeros `stablecoin_supply` for premint/bridge dim members:

```sql
-- macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39
{% if chain in ('ethereum', 'tron') %}
    , case
        when (
            lower(address) in (
                select lower(premint_address) from {{ ref("fact_"~chain~"_stablecoin_bridge_addresses") }}
                union all
                select lower(premint_address) from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
            )
            and not (
                lower(address) = lower('0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503')
                and lower(contract_address) = lower('0xc5f0f7b66764F6ec8C8Dff7BA683102295E16409')
            )
        ) then 0
        else stablecoin_supply
    end as stablecoin_supply
{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near') %}
    , case
        when lower(address) in (select lower(premint_address) from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}) then 0
        else stablecoin_supply
    end as stablecoin_supply
{% else %}
    , stablecoin_supply
{% endif %}
```

The chain-asymmetric umbrella here is the core Lens 1 archaeology finding — see [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md) for the chain-by-chain coverage matrix and [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) for empirically verified gaps that prompted GitHub issues #4567, #4568, #4569.

## Nextgen

Production cube: [`nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql).

Post-PR #4559 (ART-7631), the cube reads `vw_evm_address_balances_enriched` directly (not the labeled view) and constructs forward-filled snapshots inline via LEAD over `(artemis_chain_id, address, contract_address)`:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql:226-235
sum(balance_usd) as supply_usd,
sum(balance_native)::float as supply_native,
sum(case when is_wallet then balance_usd else 0 end) as p2p_supply_usd,
sum(case when is_wallet then balance_native else 0 end)::float as p2p_supply_native,
count(distinct address) as holder_count,
count(distinct case when is_wallet then address end) as p2p_holder_count
```

The forward-fill addresses the pre-ART-7631 bug where the event-driven enriched view emitted one row per (address, contract) only on dates with transfer activity — dormant holders disappeared on dormant days, causing USDT to swing from $84B to -$82B on 2026-05-08. The `build_supply_date_spine` macro emits a per-day date axis, joined against the LEAD-derived `[valid_from, valid_to_exclusive)` intervals via the half-open-interval predicate.

Production does **not** apply Fork F zeroing — treasury/bridge/pegkeeper/premint addresses contribute to `supply_usd` because legacy `stablecoin_supply` *includes* them (the zeroing only applies to specific premint dim members, not the entire umbrella). The intentional production divergence is documented in the cube docstring.

Parity sibling: [`nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_supply.sql`](../../models/metrics/evm/parity/parity_agg_daily_evm_token_supply.sql). Applies Fork F CASE-WHEN zeroing on `is_circulating_for_this_token`:

```sql
-- nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_supply.sql (post Round 1.5)
sum(case when is_circulating_for_this_token then balance_usd else 0 end)     as parity_supply_usd,
sum(case when is_circulating_for_this_token then balance_native else 0 end)::float as parity_supply_native,
count(distinct case when is_circulating_for_this_token then address end)     as parity_holder_count
```

The umbrella `('treasury', 'bridge', 'pegkeeper', 'premint')` per Fork C5 captures more than just premint addresses — this is the deliberate parity-vs-legacy delta documented in the rollout playbook.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: legacy mostly matches because premint coverage is small relative to total supply. ETH on USDT/USDC: within parity-warn band post the seed reclassification (PR #4581 — 18 ETH protocol_contracts seed rows). Non-ETH chains may have residual gaps per `../legacy_methodology/asymmetries_verified.md` (sei, arbitrum, avalanche, polygon, sui).
- **Parity vs legacy (lg ↔ parity)**: cent-perfect on ratified contracts. Empirically validated on USDC/USDT/DAI ethereum 2025-2026 windows.
- **Production vs parity (nx ↔ parity)**: deliberate delta — parity zeros `('treasury', 'bridge', 'pegkeeper', 'premint')` addresses; production includes them. The gap is the supply held by Fork C5 umbrella addresses.

## Status

**Phase 1 covered** (parity cube cent-perfect on ETH post-Phase-2 + Phase 1 ops sequence). **Phase 2 covered** for the comparison signal — `parity_agg_daily_evm_token_supply` ships via PR #4559.

## Cross-refs

- Parity cube: `nextgen_dbt/models/metrics/evm/parity/parity_agg_daily_evm_token_supply.sql`
- Date-spine macro: `nextgen_dbt/macros/incremental/build_supply_date_spine.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_supply.sql`
- Chain-grain cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql`
- Lens 1 archaeology: [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md), [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F) + §A (ETH seed reclassification per PR #4581).
- Decisions: [`../decisions_log.md`](../decisions_log.md) Fork C=C5 (4-arm umbrella), Fork F (fix-on-fold-in).
