> **📍 Pipeline arm:** supply derives from the `_all` arm cousin (stablecoin_breakdown chain). See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **Nextgen equivalent:** `_scrubbed` column on the supply cube (paired with `_raw`) per the ratified single-cube architecture. **PR #4736 update:** the `p2p_supply_usd` / `p2p_supply_native` / `p2p_holder_count` columns (and the `eoa_addresses` join that backed them) have been DROPPED from `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain` cubes — those columns were `_p2p` arm mirrors and sunset with the `_p2p` retirement. See [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical EOA-join verdict.

---

# `stablecoin_supply`

Point-in-time stablecoin supply per (date, chain, contract) — `SUM(balance)` across every holder address at a given date, with premint/bridge addresses zeroed per the per-chain umbrella defined in `stablecoin_metrics_automatic_labels`.

## Legacy

Source: [`models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql`](../../../models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql) — rolls up `ez_<chain>_stablecoin_metrics_by_address_with_labels` per-chain models, each of which is materialized via `stablecoin_metrics_automatic_labels` macro.

The supply-zeroing logic lives in [`macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`](../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) — the row-level CASE that zeros `stablecoin_supply` for premint/bridge dim members:

```sql
-- macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39
{% if chain in ('ethereum', 'tron') %}, case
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
{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near') %}, case
 when lower(address) in (select lower(premint_address) from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}) then 0
 else stablecoin_supply
 end as stablecoin_supply
{% else %}, stablecoin_supply
{% endif %}
```

The chain-asymmetric umbrella here is the core Lens 1 archaeology finding — see [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md) for the chain-by-chain coverage matrix and [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) for empirically verified gaps that prompted GitHub issues #4567, #4568, #4569.

## Nextgen (post PR #4736)

Production cube: [`nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql).

Post-PR #4559 (ART-7631), the cube reads `vw_evm_address_balances_enriched` directly (not the labeled view) and constructs forward-filled snapshots inline via LEAD over `(artemis_chain_id, address, contract_address)`. Post-PR #4736, the `p2p_supply_*` + `p2p_holder_count` columns + `eoa_addresses` LEFT JOIN have been dropped (those were `_p2p` arm mirrors, sunset with the broader `_p2p` retirement per ratified design). The wide-cube refactor has since landed paired `_raw` + `_scrubbed` columns directly on the production cube:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql (paired-column shape)
sum(case when is_circulating_for_this_token then balance_usd_legacy else 0 end) as supply_usd_scrubbed,
sum(case when is_circulating_for_this_token then balance_native else 0 end)::float as supply_native_scrubbed,
sum(balance_usd) as supply_usd_raw,
sum(balance_native)::float as supply_native_raw,
count(distinct address) as holder_count_raw,
count(distinct case when is_circulating_for_this_token then address end) as holder_count_scrubbed,
count(distinct case when balance_native > 0.01 then address end) as holder_count_dust_filtered
```

(Schema reference — see the live file for the exact CASE-WHEN ladder.)

**Why p2p columns dropped:** the `p2p_supply_*` + `p2p_holder_count` columns depended on the `is_wallet` flag from the `eoa_addresses` join. They were a `_p2p` arm mirror (not a `_scrubbed` mirror as initially mis-classified in my earlier verdict per ratified design). With `_p2p` sunset, these columns retire and the supporting EOA join drops. See [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical PARTIAL DROP verdict (PR #4736 author).

The forward-fill addresses the pre-ART-7631 bug where the event-driven enriched view emitted one row per (address, contract) only on dates with transfer activity — dormant holders disappeared on dormant days, causing USDT to swing from $84B to -$82B on 2026-05-08. The `build_supply_date_spine` macro emits a per-day date axis, joined against the LEAD-derived `[valid_from, valid_to_exclusive)` intervals via the half-open-interval predicate.

**A1 spine fix (PR #4734 — internal label from the supply-pipeline iteration sequence; distinct from the QH taxonomy `pricing_feed_daily_lag` formerly also called A1):** Peter's fix to `ROW_NUMBER` partition-by-chain causes supply rows to expand 34x post-merge. Expected; pre-merge cube row counts were under-reporting due to the spine bug. Query plans may shift; warehouse-size adjustment may be needed.

**Production cube applies `reserve_balance_zeroing` on the `_scrubbed` half of each pair**, not on `_raw`. The `reserve_address_exclusion` umbrella `('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')` flows through `is_circulating_for_this_token` on the upstream `vw_evm_address_balances_enriched` view via `scrubbed_exclusion_contract_types()`. `_raw` keeps the unfiltered SUM; `_scrubbed` zeros the `reserve_address_exclusion` umbrella balances.

## Nextgen — `_scrubbed` semantic (LANDED)

Per the ratified single-cube architecture, the supply cube has paired `_raw` + `_scrubbed` columns. `_scrubbed` applies the `reserve_address_exclusion` umbrella zeroing via the upstream `is_*_circulating` flags + `legacy_all_filter()`. The standalone parity sibling has been retired in favor of the paired-column shape. See [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md) for the per-phase status.

The umbrella `('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')` per `reserve_address_exclusion` + Phase 4 captures more than just premint addresses — this is the deliberate parity-vs-legacy delta documented in the rollout playbook.

### Legacy chain-asymmetric vs nextgen symmetric — explicit framing

The two-tier divergence is intentional and durable. To make it scannable for engineers reading without external context:

| Chain category | Legacy zeroes (per `automatic_labels.sql:12-39`) | Nextgen `_scrubbed` zeroes (per `reserve_address_exclusion`) |
|---|---|---|
| **ETH + TRON** | premint + bridge addresses (chain-level address-list lookup) | full `reserve_address_exclusion` umbrella: `('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` |
| **SOL / CELO / TON / SUI / POLYGON / AVALANCHE / APTOS / KAIA / KATANA / NEAR** | premint only | full `reserve_address_exclusion` umbrella |
| **All other chains** (no chain match in legacy) | NO zeroing | full `reserve_address_exclusion` umbrella |

Three structural implications:
1. **Treasury + peg_stability_mechanism categories have no legacy analog.** Adding them via `reserve_address_exclusion` makes nextgen `_scrubbed` more comprehensive than legacy on every chain.
2. **Symmetric umbrella application** — `reserve_address_exclusion` runs on ALL chains regardless of category, while legacy applies asymmetrically. This collapses chain-by-chain semantic drift into a single ratified umbrella mechanism (`is_circulating_for_this_token`).
3. **Empirical impact**: ETH USDT/USDC within parity-warn band post-#4581 seed reclassification (the 18 protocol_contracts seed rows aligned the umbrella to legacy's existing premint+bridge coverage on ETH). Non-ETH/TRON chains carry structural drift attributable to the umbrella expansion — see [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) per-chain coverage matrix.

The QH three-arm comparison surface (`legacy | nextgen_scrubbed | nextgen_all`) surfaces this delta cleanly: `nextgen_all` matches legacy on chains with no legacy zeroing; `nextgen_scrubbed` diverges by the `reserve_address_exclusion` umbrella balance share on those chains. The wide-cube cutover preserves this surface — both columns emit from one SELECT pass; both consumable from the QH comparison.

## Drift expectation

- **Production vs legacy (lg ↔ nx)**: legacy mostly matches because premint coverage is small relative to total supply. ETH on USDT/USDC: within parity-warn band post the seed reclassification (PR #4581 — 18 ETH protocol_contracts seed rows). Non-ETH chains may have residual gaps per `../legacy_methodology/asymmetries_verified.md` (sei, arbitrum, avalanche, polygon, sui).
- **Parity vs legacy (lg ↔ parity)**: cent-perfect on ratified contracts.
- **Production vs parity (nx ↔ parity)**: deliberate delta — parity zeros `('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` addresses; production includes them. The gap is the supply held by `reserve_address_exclusion` umbrella addresses.

## Pricing snapshot lifecycle

`supply_usd_*` derives from `supply_native × token_price`. The price half comes from CoinGecko via [`vw_coingecko_daily_token_observations_by_chain`](../../models/dimensions/coingecko/token_prices/gold/vw_coingecko_daily_token_observations_by_chain.sql), whose daily-grain row for date D finalizes at T+1 (vendor-side rollup over intraday observations).

The supply cube `LEFT JOIN`s the pricing view. When the daily row is absent or partial, `balance_usd` is NULL and `sum(balance_usd) AS supply_usd_raw` skips NULLs from the aggregate — under-stating `supply_usd_*` on the current date. `supply_native_*` and `holder_count_*` are unaffected (no pricing dependency).

**Self-heal:** the cube's `lookback_days = 7` causes every standard daily Dagster run to re-materialize the prior 7 days via `delete+insert` on `metric_hash`. The next cron pass after date D closes overwrites D's row with finalized prices — intraday-snapshot artifacts resolve one cron cycle later.

**Off-cron caveat:** the race only surfaces under intraday rebuilds — slim-slice runs (per [`../../models/metrics/CLAUDE.md`](../../models/metrics/CLAUDE.md) §"Slim-slice runbook"), ad-hoc backfills, or post-merge regens dispatched while the current date is still open. Analysts inspecting `supply_usd_*` for the current date during such windows should rely on native-denominated columns instead.

**See also**: the operator-facing docstring at the top of [`../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql).

## Status

**Wide-cube refactor LANDED.** Paired `_raw` + `_scrubbed` columns ship on `agg_daily_evm_token_supply` and `agg_daily_evm_token_supply_chain`. Parity sibling source files retired. See [`../flavors/migration_from_legacy.md`](../flavors/migration_from_legacy.md) for the per-phase status.

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- EOA partial drop verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" (canonical, PR #4736)
- Canonical `_scrubbed` definition: [`../flavors/scrubbed.md`](../flavors/scrubbed.md)
- Production cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql`
- Date-spine macro: `nextgen_dbt/macros/incremental/build_supply_date_spine.sql`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_supply.sql`
- Chain-grain cube: `nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql`
- Lens 1 archaeology: [`../legacy_methodology/supply_zeroing.md`](../legacy_methodology/supply_zeroing.md), [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F (Fork F — the decision-history "Option F" resolution, distinct from the C-series Fork F renamed to `reserve_balance_zeroing`) + §A (ETH seed reclassification per PR #4581)
- Decisions: [`../decisions_log.md`](../decisions_log.md) Fork C=C5 (the C-series 4-arm umbrella, renamed to `reserve_address_exclusion` in the taxonomy doc), Fork F (fix-on-fold-in — decision-history series); [`../flavors/decisions_log.md`](../flavors/decisions_log.md) (canonical comprehensive log)
