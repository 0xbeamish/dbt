# Stablecoin / Token-Transfer Cubes — CLAUDE.md

Guidance for cube authors under `nextgen_dbt/models/metrics/cubes/`. Read alongside the parent `nextgen_dbt/CLAUDE.md` and the upstream `dimensions/coingecko/{token_contracts,token_prices}/CLAUDE.md` files for the pricing-pipeline narrative.

## Canonical-view exclusion → no-row behavior at the pricing surface

The pricing view cubes typically JOIN — `vw_coingecko_daily_token_observations_by_chain` — performs an INNER JOIN against `vw_coingecko_token_contracts_canonical` for chain-expansion. The canonical view in turn EXCLUDES `(chain, contract_address)` pairs whose row in `coingecko_canonical_overrides_seed.csv` carries `canonical_coingecko_token_id IS NULL` (the explicit-exclusion semantic for cases where CG has no correct cg_id for the on-chain token — e.g. Tempo `pathUSD`).

**Net effect for downstream cubes: NO row is emitted for excluded `(chain, contract_address, price_date)` tuples — not a row with NULL `price_usd`, but row absence entirely.**

- A cube that **LEFT JOINs** to `vw_coingecko_daily_token_observations_by_chain` sees the underlying transfer / balance row pass through with NULL `price_usd` (and NULL `token_symbol`) for excluded pairs — the LEFT JOIN preserves the cube's left-side rows but contributes nothing from the right.
- A cube that **INNER JOINs** to the pricing view silently drops the entire transfer / balance row for excluded pairs. **This is the failure mode to watch for:** a contract downstream analytics expect to be priced ends up entirely missing from the cube's output, with no error surfaced by dbt or Snowflake.

### Cube-author choices when an excluded pair must be covered

If your cube needs to surface rows for currently-excluded `(chain, contract_address)` pairs, three options:

1. **JOIN `gold_coingecko_token_contracts` directly** (not the canonical view) to preserve the excluded pair, then handle the multi-cg_id ambiguity yourself — e.g. pick by symbol against `gold_protocol_contracts`, or apply a cube-local heuristic. Document the choice in the cube's docstring.
2. **Apply a stablecoin-floor mechanism in the cube layer** — pin `price_usd = 1.00` when `gold_protocol_contracts.is_stablecoin = TRUE` and pricing is absent. Cube-local override; doesn't propagate back to the pricing view.
3. **Wait for the contract-level price-override path.** `coingecko_price_overrides_seed` is currently keyed on `(coingecko_id, date)` and can't express contract-level overrides for the NULL-cg_id exclusion case. Schema-extension follow-up tracked separately; once landed, excluded contracts gain proper pricing rows and the exclusion reverts to a pure-identity decision.

### Identifying excluded pairs

The current set of excluded pairs lives in `coingecko_canonical_overrides_seed.csv` under `dimensions/coingecko/token_contracts/seeds/` — filter for rows where `canonical_coingecko_token_id` is empty. The seed's `reason` column explains why each pair is excluded and names the alternate pricing source the exclusion assumes.
