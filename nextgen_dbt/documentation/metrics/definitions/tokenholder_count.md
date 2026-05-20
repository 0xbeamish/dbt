> **📍 Pipeline arm:** holder count is a sibling of `stablecoin_supply` (same `_all` arm cousin pipeline). See [`../pipeline_arms.md`](../pipeline_arms.md) for the 3-arm framework. **PR #4736 update:** the `p2p_holder_count` column has been DROPPED from `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain` cubes (it was a `_p2p` arm mirror; sunset with `_p2p` retirement per ratified design). See [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" for the canonical EOA-join verdict.

---

# `stablecoin_tokenholder_count`

Count of distinct holder addresses with `stablecoin_supply > 0` per (date, chain, contract). Both legacy and nextgen compute this against the *same* supply universe used for `stablecoin_supply` — it's a sibling metric, not an independent rollup.

## Legacy

Source: same `agg_daily_stablecoin_breakdown_with_labels_silver` used for supply — the holder count is `COUNT(DISTINCT address) WHERE stablecoin_supply > 0` taken over the same per-(date, contract, address) breakdown. The breakdown's row-level zeroing in [`macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`](../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql) means premint/bridge dim members have `stablecoin_supply = 0` and are therefore *excluded* from the holder count by the `> 0` filter.

The downstream rollup that surfaces a chain-grain holder count is the parity-index legacy query for `stablecoin_tokenholder_count` — verbatim:

```sql
-- metrics_parity_index legacy query pattern (also in vw_comparison_stablecoin_tokenholder_count.sql)
count(distinct case when stablecoin_supply > 0 then address end)::float as value
from {{ source('LEGACY_PROD', 'agg_daily_stablecoin_breakdown_with_labels_silver') }}
where chain = 'ethereum'
 and lower(contract_address) in (select contract_address from stablecoin_universe)
```

The `case when stablecoin_supply > 0` predicate is load-bearing — it propagates the supply zeroing into the holder count, so premint addresses don't show up as "holders" even though they appear in the breakdown rows.

## Legacy `> 0` predicate is an accidental dust floor (~$0.005)

The `WHERE stablecoin_supply > 0` predicate is not an intentional analytical threshold — it is a side effect of `agg_daily_stablecoin_breakdown_with_labels_silver` storing the USD-denominated `stablecoin_supply` column at **2-decimal precision** (cent-rounded). Empirically, `MIN(stablecoin_supply WHERE stablecoin_supply > 0) = $0.01` on every stablecoin tested (USDT / DAI / DOLA) — addresses whose true on-chain USD balance is between $0 and ~$0.005 round to `$0.00` and silently fall out of the filter.

The cube's full address universe (legacy `COUNT(DISTINCT address)` with no predicate) is comparable to the nextgen `holder_count_raw` column — the gap between legacy's `> 0` count and nextgen's raw count is therefore almost entirely the cent-rounding artifact, not a real semantic disagreement about who is a "holder."

**Empirical breakdown** of nextgen-exclusive addresses (addresses present in `holder_count_raw` but missing from legacy's `> 0` set) on the sampled-token cut:

| USD-balance bucket | Pct of extras |
|---|---:|
| Under $0.005 (sub-cent dust) | ~64% |
| $0.005 – $0.01 (borderline cent) | ~0.5% |
| $0.01 – $1 (small) | ~2.3% |
| $1 – $100 | ~17% |
| $100 – $10K | ~15% |
| $10K+ | ~1% |

~64% are sub-cent dust — explains the bulk of the legacy gap. The remaining ~35% have meaningful USD balances and represent a SECOND coverage gap (addresses with non-trivial balances that legacy is missing for unrelated reasons — pipeline-snapshot lag, labeled-source filter drift, or genuine legacy coverage holes). The second gap is tracked separately and does not motivate the dust-filtered arm.

The deep-dive cross-section (sample queries, per-token reproducers, decision-path framing) is anchored to a single point-in-time investigation; the dust-floor mechanism itself is structural and does not depend on the snapshot date.

## Nextgen (post PR #4736)

Production: column [`holder_count` on `agg_daily_evm_token_supply.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql) — `COUNT(DISTINCT address)` taken at the cube's contract-day grain over the forward-filled snapshot:

```sql
-- nextgen_dbt/models/metrics/evm/cubes/agg_daily_evm_token_supply.sql (post PR #4736 — p2p_holder_count column dropped)
-- Distinct-count discipline: holder counts are recomputed fresh at this grain
-- against the per-address forward-filled source. balance_native > 0 is already
-- filtered above, so `count(distinct address)` suffices.
count(distinct address) as holder_count
```

The `balance_native > 0` filter is applied earlier in the `stablecoin_balances` CTE, so by the time the COUNT(DISTINCT) runs every row already meets the positive-balance requirement.

**PR #4736 update:** the `p2p_holder_count` column (which was `COUNT(DISTINCT address) WHERE is_wallet`) has been DROPPED. The `is_wallet` flag came from the `eoa_addresses` LEFT JOIN, which was a `_p2p` arm mirror. With `_p2p` sunset, both the column and the join retire. Canonical verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment".

Chain-grain holder count: column `holder_count` on [`agg_daily_evm_token_supply_chain.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql) — `COUNT(DISTINCT address)` at chain-grain. This is the non-additive computation that motivated the chain-grain cube's existence (SUM-of-contract-grain rollup would double-count cross-token wallets). Similarly `p2p_holder_count` chain-grain column dropped per PR #4736.

**Parity sibling retired.** `parity_agg_daily_evm_token_supply` was sunset during the single-cube refactor — the production `agg_daily_evm_token_supply` cube now emits paired `_raw` + `_scrubbed` + `_dust_filtered` columns from a single GROUP BY pass. The `holder_count_scrubbed` column on the production cube is the canonical `reserve_address_exclusion`-mirror surface; the legacy-comparability surface lives on `holder_count_dust_filtered` (added per Chris ratify tg 5620). Both replace the prior production+parity sibling architecture.

## Compositional holder_count semantic — `_raw` → `_scrubbed` → `_dust_filtered`

Three nextgen arms stack additively. Each suffix ADDS a filter to the prior arm:

- **`holder_count_raw`** — every address with `balance_native > 0`. The on-chain truth, no filter applied.
- **`holder_count_scrubbed`** — `_raw` PLUS `reserve_address_exclusion` umbrella. Reserve / bridge / peg-stability-mechanism / premint addresses zero out via the `is_circulating_for_this_token` flag. Mirrors the legacy `_scrubbed`/circulating semantic from `stablecoin_metrics_automatic_labels.sql:12-39` but applied SYMMETRICALLY across all chains (legacy applies asymmetrically — see `supply.md` "Legacy chain-asymmetric vs nextgen symmetric").
- **`holder_count_dust_filtered`** — `_scrubbed` PLUS `balance_usd >= 0.005`. The compositional shape: addresses that survive the `reserve_address_exclusion` umbrella AND clear the $0.005 USD floor. A reserve address with $1M USD is EXCLUDED here (`reserve_address_exclusion` zeros it via `_scrubbed`); a circulating address holding $0.001 USD is EXCLUDED here (dust floor); a circulating address holding $10 is INCLUDED. This composition matches legacy `stablecoin_supply > 0` effective filter exactly — legacy zeros `reserve_address_exclusion` contributions upstream + has 2-decimal storage precision floor; both jointly applied.

The QH comparison view emits all three nextgen arms in long form alongside legacy. Four QH arms:

| Arm | Source | Aggregation | Parity question |
|---|---|---|---|
| `legacy` | `agg_daily_stablecoin_breakdown_with_labels_silver` | `COUNT(DISTINCT address WHERE stablecoin_supply > 0)` — cent-rounded, with chain-asymmetric premint(/bridge) zeroing baked in | (reference) |
| `nextgen_scrubbed` | `agg_daily_evm_token_supply.holder_count_scrubbed` | `COUNT(DISTINCT CASE WHEN is_circulating_for_this_token THEN address END)` — `reserve_address_exclusion` umbrella symmetric | Drift driven by chain-asymmetric vs symmetric reserve treatment |
| `nextgen_all` | `agg_daily_evm_token_supply.holder_count_raw` | `COUNT(DISTINCT address)` over positive-balance addresses — no `reserve_balance_zeroing` | Canonical raw; drift vs legacy is mostly the cent-rounding artifact |
| `nextgen_dust_filtered` | `agg_daily_evm_token_supply.holder_count_dust_filtered` | `COUNT(DISTINCT CASE WHEN is_circulating_for_this_token AND balance_usd >= 0.005 THEN address END)` — `reserve_address_exclusion` umbrella + $0.005 USD floor, compositional | Tightest legacy parity surface — matches legacy's effective filter (`reserve_address_exclusion` zeroed upstream + cent-rounding floor) |

The current parity_index entry for `stablecoin_tokenholder_count` reads `GOLD.EVM.VW_ADDRESS_BALANCES_LABELED` directly (labeled-view direct read). Per the architectural principle "QH consumes ONLY from `METRICS.<VM>.<table>` surfaces," this entry MUST migrate to read from `METRICS.EVM.DAILY_TOKEN_SUPPLY.holder_count_dust_filtered` (for legacy-mirror) or `holder_count_scrubbed` (for `reserve_address_exclusion` mirror) post-cutover. Documented in `metrics_parity_index.yml` as a cutover task.

**Tolerance band per-chain calibration**: the published tolerance (`0.001 relative / 100 absolute / bidirectional`) is ETH-calibrated. On chains where legacy applies no zeroing but nextgen `_scrubbed` zeroes the full `reserve_address_exclusion` umbrella (Avalanche, Sei, Plume, etc.), structural delta may exceed the band. Recommendation: downgrade these chains to `parity_drift_known` with documented expected-delta notes, mirroring the supply-class `Drift expectation` pattern in [`supply.md`](supply.md).

### Comparison view column-name nuance

The QH comparison view [`vw_comparison_stablecoin_tokenholder_count.sql`](../../models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql) exposes a `nextgen_scrubbed_value` column whose NAME is preserved across the compositional rollout, while the COLUMN CONTENT shifts to the compositional `holder_count_dust_filtered` semantic. The historical `_scrubbed` label remains on the wire so the SSOT pivot ([`agg_comparison_chain_contract_date.sql`](../../models/quality_hub/comparison/agg_comparison_chain_contract_date.sql)) and downstream FE consumers do not need coordinated edits to consume the corrected parity value.

| Aspect | Value |
|---|---|
| Column NAME | `nextgen_scrubbed_value` |
| Column CONTENT (post compositional rollout) | nextgen `holder_count_dust_filtered` = `reserve_address_exclusion` + `$0.005` USD floor (compositional per the ladder above) |
| Effective parity mirror of | legacy `stablecoin_supply > 0` (`reserve_address_exclusion`-equivalent zeroing baked in upstream + 2-decimal storage precision floor; both jointly applied) |
| Pure `reserve_address_exclusion`-only-no-dust surface | `agg_daily_evm_token_supply.holder_count_scrubbed` (cube column, available as analyst diagnostic — NOT surfaced via this comparison view) |

Future readers should know: `"scrubbed"` in this comparison view's column name is a HISTORICAL label from the four-arm intent, not a literal `reserve_address_exclusion`-only semantic. The view returns the COMPOSITIONAL value via the legacy-named column for zero-churn FE consumption.

### Naming-vs-semantic convention

When a column's CONTENT semantic evolves but downstream consumers depend on the column NAME (FE wire schema, BI dashboards, parity-index entries), the convention is:

1. **Preserve the column name.** Renaming forces coordinated edits across every consumer in lockstep — high churn, high regression risk.
2. **Update the column CONTENT to the corrected semantic** at the materialization layer.
3. **Document the name-vs-content drift explicitly** at the canonical metric definition (this doc + the model docstring) so future readers do not assume the column name accurately describes its content.
4. **Keep the historical-name semantic available via a sibling column** (here: `holder_count_scrubbed` directly on the cube) for the rare analyst who needs the pre-evolution view.

This pattern surfaces wherever a semantic refinement (compositional ladder, threshold change, methodology fix) lands on a column whose name was set at an earlier point in the design. The trade is intentional: zero-churn FE consumption beats wire-schema purity.

## Drift expectation

- **`legacy ↔ nextgen_all`**: nextgen counts EVERY address with `balance_native > 0`; legacy applies the cent-rounding `> 0` predicate. Drift is dominated by sub-cent dust (~64% of extras on the sampled tokens). Expect nextgen > legacy by ~1.4–1.9x on high-volume tokens; up to 100x+ on small-cap tokens with high dust accumulation. NOT a real semantic disagreement — both pipelines agree on the underlying address universe; the gap is the legacy storage-precision artifact.
- **`legacy ↔ nextgen_scrubbed`**: nextgen `reserve_address_exclusion` umbrella applies symmetrically; legacy applies premint(/bridge) zeroing chain-asymmetrically. On ETH/Tron, both apply premint+bridge → similar magnitudes; on chains where legacy zeros nothing, `nextgen_scrubbed` < legacy by the umbrella size; on small-cap tokens, the cent-rounding effect dominates over the umbrella delta in either direction.
- **`legacy ↔ nextgen_dust_filtered`**: tightest legacy parity surface. Both apply `reserve_address_exclusion` + $0.005 floor jointly (legacy via upstream zeroing + cent-rounding; nextgen via the compositional CASE-WHEN). Residual drift is the second-order coverage gap (legacy missing addresses with above-floor balances for non-dust reasons unrelated to either filter) — the floor for genuine legacy coverage quality.

## Status

**Phase 1 covered**. The holder count is a column on the supply cube rather than a dedicated cube — adequate for current cardinality (parity-index, comparison views, ad-hoc queries). A dedicated `agg_daily_evm_token_holder_count` cube is on the table if access patterns shift; tracked in [`../gaps/dedicated_tokenholder_count_cube.md`](../gaps/dedicated_tokenholder_count_cube.md).

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- EOA partial drop verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" (canonical, PR #4736)
- Production columns: `agg_daily_evm_token_supply.{holder_count_raw, holder_count_scrubbed, holder_count_dust_filtered}` (paired-column architecture; `p2p_holder_count` dropped per PR #4736; parity sibling retired in the single-cube refactor)
- Chain-grain columns: `agg_daily_evm_token_supply_chain.{holder_count_raw, holder_count_scrubbed, holder_count_dust_filtered}`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql` (four-arm shape)
- Gap entry: [`../gaps/dedicated_tokenholder_count_cube.md`](../gaps/dedicated_tokenholder_count_cube.md)
- Supply definition (sibling): [`supply.md`](supply.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F
