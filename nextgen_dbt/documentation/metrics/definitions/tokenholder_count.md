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

The cube's full address universe (legacy `COUNT(DISTINCT address)` with no predicate) is comparable to the nextgen `total_holders` column — the gap between legacy's `> 0` count and nextgen's raw count is therefore almost entirely the cent-rounding artifact, not a real semantic disagreement about who is a "holder."

**Empirical breakdown** of nextgen-exclusive addresses (addresses present in `total_holders` but missing from legacy's `> 0` set) on the sampled-token cut:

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

## Nextgen

Production columns on [`agg_daily_evm_token_supply.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply.sql): `total_holders` plus five named component columns, each capturing a specific issuer-controlled or reserve category (component-enumeration redesign):

| Column | Counts | Classification |
|---|---|---|
| `total_holders` | All addresses with `balance_native > 0` | No filter |
| `bridged_holders` | Bridge-locked addresses | `contract_type='bridge'` + `relationship_type='token_bridge_lock'` |
| `treasury_holders` | Issuer treasury addresses | `contract_type='treasury'` + `relationship_type='token_issuer_held'` |
| `premint_holders` | Premint addresses | `contract_type='premint'` + `relationship_type='token_issuer_held'` |
| `peg_stability_holders` | Peg-stability-mechanism addresses | `contract_type='peg_stability_mechanism'` + `relationship_type='token_issuer_held'` |
| `wrap_mint_holders` | Wrapper mint addresses | `contract_type='wrapper'` + `relationship_type='token_wrap_mint'` |

Circulating holder count is **not a column on the cube** — it is derived at the comparison-view layer:

```
circulating_holders = total_holders
    - coalesce(bridged_holders, 0)
    - coalesce(treasury_holders, 0)
    - coalesce(premint_holders, 0)
    - coalesce(peg_stability_holders, 0)
    - coalesce(wrap_mint_holders, 0)
```

via `{{ circulating_residual('holders') }}` (`macros/comparison/circulating_residual.sql`). The prior `holder_count_raw` / `holder_count_scrubbed` / `holder_count_dust_filtered` paired-column approach is retired.

Chain-grain holder count: `total_holders` + the same five component columns on [`agg_daily_evm_token_supply_chain.sql`](../../models/metrics/evm/cubes/agg_daily_evm_token_supply_chain.sql) at chain-grain. The non-additive computation (SUM of contract-grain would double-count cross-token wallets) motivated the chain-grain cube's existence.

**Parity sibling retired.** `parity_agg_daily_evm_token_supply` was sunset in the single-cube refactor. The production cube's component-enumeration shape (see `models/metrics/evm/cubes/__supply_holders_component_enumeration.md`) supersedes both the prior parity sibling and the prior paired-column approach.

## QH comparison arms (component-enumeration)

The `nextgen_dust_filtered` arm from the prior architecture is retired. The QH comparison view now exposes two nextgen arms alongside legacy:

| Arm | Source | Derivation | Parity question |
|---|---|---|---|
| `legacy` | `agg_daily_stablecoin_breakdown_with_labels_silver` | `COUNT(DISTINCT address WHERE stablecoin_supply > 0)` — cent-rounded, chain-asymmetric premint(/bridge) zeroing baked in | (reference) |
| `nextgen_scrubbed` | `circulating_residual('holders')` macro | `total_holders - (bridged + treasury + premint + peg_stability + wrap_mint)` — explicit 5-component subtraction at the view layer | Primary parity arm; replaces prior `holder_count_dust_filtered` read — the five components reproduce the reserve-address exclusion that legacy's `stablecoin_supply > 0` predicate achieves implicitly |
| `nextgen_raw` | `total_holders` | `COUNT(DISTINCT address)` over all positive-balance addresses | Canonical raw; drift vs legacy is mostly the cent-rounding artifact (see "Legacy `> 0` predicate" above) |

The `nextgen_scrubbed_value` wire column in the comparison view carries the circulating-residual value — not the prior `holder_count_scrubbed` (umbrella-only, no dust floor). The column NAME is preserved for zero-churn FE consumption; the CONTENT is now the 5-component residual, which is the tightest legacy-parity surface.

**Tolerance band per-chain calibration**: the published tolerance (`0.001 relative / 100 absolute / bidirectional`) is ETH-calibrated. On chains where legacy applies no zeroing but the nextgen circulating residual excludes the full 5-component set (Avalanche, Sei, Plume, etc.), structural delta may exceed the band. Recommendation: downgrade these chains to `parity_drift_known` with documented expected-delta notes, mirroring the `Drift expectation` pattern in [`supply.md`](supply.md).

### Comparison view column-name note

The QH comparison view [`vw_comparison_stablecoin_tokenholder_count.sql`](../../models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql) exposes `nextgen_scrubbed_value` as the primary parity arm column. The column NAME is preserved from the prior architecture for zero-churn FE consumption; the CONTENT is now the 5-component circulating residual (`circulating_residual('holders')`) rather than the prior `holder_count_dust_filtered` cube column.

| Aspect | Value |
|---|---|
| Column NAME | `nextgen_scrubbed_value` |
| Column CONTENT | `circulating_residual('holders')` = `total_holders - (bridged + treasury + premint + peg_stability + wrap_mint)` |
| Effective parity mirror of | legacy `stablecoin_supply > 0` — both exclude the reserve-address set via different mechanisms |

Future readers: `"scrubbed"` in this column name is a historical label, not a literal `reserve_address_exclusion`-only semantic. The view returns the 5-component circulating residual.

### Naming-vs-semantic convention

When a column's CONTENT semantic evolves but downstream consumers depend on the column NAME (FE wire schema, BI dashboards, parity-index entries), the convention is:

1. **Preserve the column name.** Renaming forces coordinated edits across every consumer in lockstep — high churn, high regression risk.
2. **Update the column CONTENT to the corrected semantic** at the materialization layer.
3. **Document the name-vs-content drift explicitly** at the canonical metric definition (this doc + the model docstring) so future readers do not assume the column name accurately describes its content.
4. **Keep the historical-name semantic available via a sibling column or diagnostic query** for the rare analyst who needs the pre-evolution view.

This pattern surfaces wherever a semantic refinement (compositional ladder, threshold change, methodology fix) lands on a column whose name was set at an earlier point in the design. The trade is intentional: zero-churn FE consumption beats wire-schema purity.

## Drift expectation

- **`legacy ↔ nextgen_raw`**: nextgen counts EVERY address with `balance_native > 0`; legacy applies the cent-rounding `> 0` predicate. Drift is dominated by sub-cent dust (~64% of extras on the sampled tokens). Expect nextgen > legacy by ~1.4–1.9x on high-volume tokens; up to 100x+ on small-cap tokens with high dust accumulation. NOT a real semantic disagreement — both pipelines agree on the underlying address universe; the gap is the legacy storage-precision artifact.
- **`legacy ↔ nextgen_scrubbed`** (circulating residual): nextgen excludes the five reserve-address components symmetrically across all chains; legacy applies premint(/bridge) zeroing chain-asymmetrically. On ETH/Tron, both apply premint+bridge → similar magnitudes; on chains where legacy zeros nothing, `nextgen_scrubbed` < legacy by the 5-component exclusion size; on small-cap tokens, the cent-rounding effect may dominate over the component delta in either direction. This is the primary parity arm — the 5-component subtraction approximates legacy's effective holder-exclusion filter.

## Status

**Phase 1 covered**. The holder count is a column on the supply cube rather than a dedicated cube — adequate for current cardinality (parity-index, comparison views, ad-hoc queries). A dedicated `agg_daily_evm_token_holder_count` cube is on the table if access patterns shift; tracked in [`../gaps/dedicated_tokenholder_count_cube.md`](../gaps/dedicated_tokenholder_count_cube.md).

## Cross-refs

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- EOA partial drop verdict: [`../legacy_consumption_inventory.md`](../legacy_consumption_inventory.md) §"eoa_addresses assessment" (canonical, PR #4736)
- Production columns: `agg_daily_evm_token_supply.{total_holders, bridged_holders, treasury_holders, premint_holders, peg_stability_holders, wrap_mint_holders}` (component-enumeration shape; see `models/metrics/evm/cubes/__supply_holders_component_enumeration.md`)
- Chain-grain columns: `agg_daily_evm_token_supply_chain.{total_holders, bridged_holders, treasury_holders, premint_holders, peg_stability_holders, wrap_mint_holders}`
- Comparison view: `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql` (four-arm shape)
- Gap entry: [`../gaps/dedicated_tokenholder_count_cube.md`](../gaps/dedicated_tokenholder_count_cube.md)
- Supply definition (sibling): [`supply.md`](supply.md)
- Rollout sequencing: [`../rollout_playbook.md`](../rollout_playbook.md) §F
