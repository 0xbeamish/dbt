{% docs supply_holders_component_enumeration %}

## Supply + Holders — component enumeration (post-2026-05-20)

`agg_daily_evm_token_supply` (contract-grain) and `agg_daily_evm_token_supply_chain` (chain-grain) emit a **total column + 5 explicit components** per metric instead of the prior `_raw` / `_scrubbed` / `_dust_filtered` flavor stack. Circulating supply is derived at the comparison-view layer as the residual.

### Architectural shape — classification on the view, aggregation on the cube

Per-component classification booleans live on `vw_evm_address_balances_enriched` (next to `is_circulating_for_this_token__scrubbed`). The cubes consume the booleans directly and aggregate at the grain. This aligns with `models/core/evm/CLAUDE.md`'s architectural principle (*"views re-join to dims for current truth; cubes aggregate"*).

### Column shape (contract-grain)

| Column family | USD | Native | Holders |
|---|---|---|---|
| `total_*` (full universe — rename of prior `_raw`) | `total_supply_usd` | `total_supply_native` | `total_holders` |
| `bridged_*` | `bridged_supply_usd` | `bridged_supply_native` | `bridged_holders` |
| `treasury_*` | `treasury_supply_usd` | `treasury_supply_native` | `treasury_holders` |
| `premint_*` | `premint_supply_usd` | `premint_supply_native` | `premint_holders` |
| `peg_stability_*` | `peg_stability_supply_usd` | `peg_stability_supply_native` | `peg_stability_holders` |
| `wrap_mint_*` | `wrap_mint_supply_usd` | `wrap_mint_supply_native` | `wrap_mint_holders` |

Chain-grain (`agg_daily_evm_token_supply_chain`) drops the `_native` axis (USD-only at chain grain — see the cube's docstring for the SUM-across-tokens-mixes-denominations rationale).

### Component classification — two-filter pattern, view-layer canonical

Each `is_<component>_for_this_token` boolean on the enriched view fires TRUE only when BOTH:
- `gold_protocol_contracts.contract_type` matches the component's value, AND
- `gold_protocol_contracts_token_relationships.relationship_type` matches the component's value.

| Component | `contract_type` | `relationship_type` |
|---|---|---|
| `bridged_*` | `bridge` | `token_bridge_lock` |
| `treasury_*` | `treasury` | `token_issuer_held` |
| `premint_*` | `premint` | `token_issuer_held` |
| `peg_stability_*` | `peg_stability_mechanism` | `token_issuer_held` |
| `wrap_mint_*` | `wrapper` | `token_wrap_mint` |

The two-filter pattern is load-bearing: single-filter on `contract_type` alone would misclassify the MakerDAO USDC PSM case (`contract_type='peg_stability_mechanism'` + `relationship_type='token_collateral_circulating'` — USDC at MakerDAO PSM is third-party collateral, NOT issuer-controlled). Two-filter correctly leaves it in circulating supply.

The 5 components match `scrubbed_exclusion_contract_types()` + `scrubbed_exclusion_relationship_types()` canonical pairs. Their OR is exactly `NOT is_circulating_for_this_token__scrubbed` for canonical-pair dim rows.

See `models/dimensions/protocol_contracts/CLAUDE.md` for the full `relationship_type` vocabulary + the canonical MakerDAO USDC PSM narrative.

### Circulating — derived at comparison-view layer via `circulating_residual` macro

```
circulating_supply  = total_supply  - bridged_supply  - treasury_supply  - premint_supply  - peg_stability_supply  - wrap_mint_supply
circulating_holders = total_holders - bridged_holders - treasury_holders - premint_holders - peg_stability_holders - wrap_mint_holders
```

Three comparison views consume the 5-component subtraction via {% raw %}`{{ circulating_residual('supply_usd') }}` / `{{ circulating_residual('holders') }}`{% endraw %}:
- `vw_comparison_stablecoin_supply.sql`
- `vw_comparison_stablecoin_tokenholder_count.sql`
- `agg_comparison_chain_date.sql`

The macro is the single source of truth — a future 6th component lands by editing it + the cube CASE-WHENs + adding an EXISTS clause to the view in lockstep.

### Sum-of-parts invariant (schema test)

The schema.yml encodes `dbt_utils.expression_is_true` tests on the upper bound:
```
total >= bridged + treasury + premint + peg_stability + wrap_mint
```
(Per row, all three axes: USD, native, holders — 3 tests per cube.)

Each component is a non-negative subset of total; the residual is the implicit circulating supply, also non-negative. The test catches classification regressions where a CASE-WHEN double-counts an address into two components, or a SUM that over-allocates a single component.

### When to extend the component vocabulary

Adding a 6th component is a schema-level extension. The convention:
1. Add an EXISTS clause to `vw_evm_address_balances_enriched` emitting `is_<new>_for_this_token`.
2. Add the SUM/COUNT-DISTINCT columns to both cubes' `daily_supply` CTE + final SELECT.
3. Add the column descriptions to `schema.yml`.
4. Add the new column to the sum-of-parts upper-bound test equation.
5. Add the new component to `circulating_residual` macro's subtraction.
6. Update the vocabulary table in this doc + the dimensions CLAUDE.md.

Future components MUST follow the two-filter (`contract_type` + `relationship_type`) classification pattern — defense-in-depth on misclassified crosswalk rows.

### Cross-references

- ADR: `documentation/decisions/2026-05-20-supply-holders-component-enumeration.md`
- Enriched view (canonical home for per-component booleans): `models/core/evm/vw_evm_address_balances_enriched.sql`
- Macro (5-component subtraction SSOT): `macros/comparison/circulating_residual.sql`
- Dim vocabulary: `models/dimensions/protocol_contracts/CLAUDE.md`
- Multi-lens audit synthesis: `erlich/planning/2026-05-20-dbt-metrics-evm-multilens-synthesis.md` (cross-fleet)
- Preceding flavor-system docs: `__stablecoin_metric_branches.md` (transfer-side, unchanged by this redesign)

{% enddocs %}
