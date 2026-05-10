# CoinGecko Token Prices — Seed Operational Guide

## Charter

One seed in this directory: `coingecko_price_overrides_seed.csv`. Charter is narrow and load-bearing: corrective price overrides at `(coingecko_id, date)` grain when CG returned a wrong, missing, or pre-feed-era price.

This is NOT a place for chain-level or contract-level pricing — see "Limitation" below.

---

## `coingecko_price_overrides_seed.csv`

### Schema

| column | type | nullable | description |
|--------|------|----------|-------------|
| `coingecko_id` | varchar | NO | CG token id (lowercased on read in silver) |
| `date` | date | NO | The price date the override applies to |
| `price` | float | NO | The override price (USD) |
| `source` | varchar | NO | Where the override price came from (e.g., `genesis_presale`, `cg_correction_2026-04-12`) |
| `notes` | varchar | NO | Free-text rationale; required for audit trail |

Loaded into `RAW.COINGECKO_TOKEN_PRICES.coingecko_price_overrides_seed` via the standard dbt seed pipeline. Read by `silver_coingecko_daily_token_observations`'s `override_rows` CTE — UNIONed with bronze price feeds; takes precedence over CG's daily endpoint when both have a row for the same `(coingecko_id, price_date)` (per silver's QUALIFY ORDER BY: `override_seed > coingecko_api`).

### Purpose

CG's daily endpoint occasionally returns:
- Wrong price (rare; CG sometimes corrects historical data after-the-fact, but their correction may itself need a fix-up at our layer).
- Missing price (cg_id existed before CG started tracking; the daily endpoint's coverage doesn't reach back that far).
- Pre-feed-era genesis price (e.g., Ethereum's 2015-07-29 presale price; CG historical begins 2015-08-07, leaving a 9-day gap covering block 0).

This seed lets us pin a specific `(coingecko_id, date)` to a known-correct price, propagated through silver → gold → downstream cubes via the standard delete+insert + correction-bridge mechanism.

### When to add a row

Rare. Triggers:

- A SPECIFIC `(coingecko_id, date)` has a known-wrong CG-returned price and a stakeholder has flagged it (e.g., quality-hub alert, downstream pricing parity check fails on a known token-date).
- A token genuinely existed before CG's daily endpoint coverage starts and we need to fill the gap (genesis-era prices).
- CG corrected a historical price after we'd already cached the wrong value, and the correction-bridge mechanism didn't pick it up (rare; should be self-healing per the silver model's correction bridge logic — investigate first).

Workflow:

1. **Verify the override is the right fix layer.** Per the project-wide UPSTREAM-FIRST FIX DISCIPLINE: don't paper over a CG-side bug at the dim layer if upstream extraction can be fixed instead. Check the `bronze_coingecko_daily_observations` row for the date in question first; if extraction is correct, then proceed with the override.
2. **Add the row** with a precise `source` (so the audit trail traces back to whoever ratified the override) and a `notes` field documenting the WHY.
3. **Verify**: `dbt seed -s coingecko_price_overrides_seed && dbt run -s +gold_coingecko_daily_token_observations`. Inspect `gold_coingecko_daily_token_observations` for the `(coingecko_id, date)` pair — confirm the override price is what landed.

Do NOT add a row here when:
- A `(chain, contract_address)` is missing a cg_id mapping — that's `dim_chain_contract_addresses_seed.csv` in the sibling `coingecko_token_contracts/seeds/` dir.
- 2+ cg ids claim the same `(chain, contract_address)` — that's `coingecko_canonical_overrides_seed.csv`, also in the sibling `coingecko_token_contracts/seeds/` dir.
- An entire chain's pricing is broken — fix the chain-config or extraction layer; this seed corrects per-token-per-date, not per-chain.

### Examples

```csv
ethereum,2015-07-29,0.31,genesis_presale,Ethereum presale price on launch day 2015-07-29. CoinGecko historical begins 2015-08-07 so this row fills the pre-feed gap for block 0.
```

(One row in production today — that's the canonical example, intentionally narrow.)

### Gotchas

- The override applies to a SINGLE `(coingecko_id, date)` row. To override multiple dates for the same token, add multiple rows (one per date).
- The override propagates via silver's `delete+insert` with a `_cg_correction_bridge` mechanism. If you add a row for a date OUTSIDE the standard 3-day lookback window, the bridge picks it up — but only when the correction-detection pipeline runs. See parent `coingecko_token_prices/CLAUDE.md` for the bridge mechanics.
- `notes` is operational, not optional — documents the rationale so future engineers can audit / unwind / extend without re-deriving the decision.

### LIMITATION — schema CANNOT bridge to contract-level price overrides

The seed is keyed on `(coingecko_id, date)`. Silver's `override_rows` CTE reads on `coingecko_id` only. **This seed cannot price a `(chain, contract_address)` that lacks a cg_id mapping.**

Concrete case (canonical example): Tempo's pathUSD contracts (`0x20c0...01eb73` and `0x20c0...0e8b50`) per `gold_protocol_contracts` are stablecoin tokens, but CG metadata has no correct cg_id for them. The `coingecko_canonical_overrides_seed` excludes both pairs from the canonical view (NULL `canonical_coingecko_token_id`). Pricing for those contracts is now stranded — there's no cg_id to anchor a row in this seed to.

To handle this case requires a model-level refactor:

- **Option A** — extend the seed schema with optional `chain` + `contract_address` columns, and adapt silver to use them when populated. Existing rows stay valid (NULL chain/contract); new contract-level rows are keyed on `(chain, contract_address, date)` instead of `(coingecko_id, date)`.
- **Option B** — sibling seed `coingecko_price_overrides_by_contract_seed.csv` with its own dedicated CTE in silver, joining on `(chain, contract_address, date)`.

Both are model-level work, not landed yet. Out of scope for PR #4398. Until one ships, contract-level price overrides go unpriced in the canonical CG dim — downstream consumers either inherit NULL or pin a stablecoin peg in the cube layer. **Do not silently extend the override-by-cg_id pattern to handle contract-level cases** — the seed's `coingecko_id` column NOT NULL constraint will reject those rows, and even if you bypassed it, the silver `override_rows` CTE wouldn't read them correctly.

If this limitation becomes load-bearing for more cases beyond Tempo pathUSD, surface to Lumbergh — the broader first-principles redesign discussion (msg 2577) is the right venue.

---

## Architecture rationale

### Fail-loud + explicit-override pattern

Same principle as the contracts-seed dir: detective tests at the gold/cube layer fail loud when override is missing; engineer adds an explicit, audit-trailed row rather than a silent heuristic correction.

Specifically, `assert_coingecko_price_coverage_per_active_chain.sql` (severity=warn) and `assert_coingecko_ath_*` and `assert_coingecko_atl_*` tests in `tests/dimensions/coingecko_token_prices/` fire when prices look wrong. The override seed is the operational response.

### Cross-references to other CG seeds

Two seeds live in `models/dimensions/coingecko_token_contracts/seeds/`:

- **`dim_chain_contract_addresses_seed.csv`** — supplements CG's contract metadata. Adds `(coingecko_token_id, chain, contract_address)` mappings CG misses. **Identity layer**.
- **`coingecko_canonical_overrides_seed.csv`** — picks the canonical `coingecko_token_id` when 2+ cg ids claim the same `(chain, contract_address)`. NULL means EXCLUDE. **Resolution layer**.

This seed (`coingecko_price_overrides_seed`) is the **price-correction layer** — orthogonal to identity + resolution. The three together form the operational override surface for CG's data quality issues.

See `models/dimensions/coingecko_token_contracts/seeds/CLAUDE.md` for the full charter on the contract-side seeds.

### SCD2 invariants (principle pointer)

Per Bolton's SCD2 audit, the invariants stack relevant here:

1. **Silver natural key includes the SCD2 dim's identity columns** — for `silver_coingecko_daily_token_observations`, that's `(coingecko_token_id, price_date)`. The override seed's grain matches this exactly.
2. **JOIN-key invariants live at the canonical surface, not the SCD2 base** — for prices, the canonical surface is `vw_coingecko_daily_token_observations_by_chain` (price + chain expansion). Pricing tests live there.
3. **Fail-loud over heuristic fallback** — when prices diverge from invariants (ATH/ATL bounds, coverage), the test errors/warns; engineer adds an override row rather than relying on silent forward-fill defaults.
4. **Explicit override seeds for known exceptions** — `coingecko_price_overrides_seed` IS the explicit surface; the `notes` field is the audit trail.

---

## Tests + invariants

### Preventive (seed-level)

- Per-row `not_null` on `coingecko_id`, `date`, `price` (the price-anchor triple).
- The bronze + silver paths handle deduplication implicitly via SCD2 + correction-bridge mechanics; no seed-level uniqueness test needed today (the genesis-presale row is currently the only entry).

### Detective (gold + cube side)

- `assert_coingecko_ath_gte_price.sql` — ATH ≥ price invariant (severity=warn).
- `assert_coingecko_atl_lte_price.sql` — ATL ≤ price invariant (severity=warn).
- `assert_coingecko_ath_is_positive.sql`, `assert_coingecko_atl_is_positive.sql` — non-negative price invariants (severity=warn).
- `assert_coingecko_price_coverage_per_active_chain.sql` — every active non-testnet chain that declares `gas_token_coingecko_id` should have a price observation for yesterday (severity=warn).
- `dbt_utils_recency_gold_coingecko_daily_token_observations_day__price_date__2` — staleness alarm.
- `dbt_utils_unique_combination_of_columns_silver_coingecko_daily_token_observations_coingecko_token_id__price_date` — dup detection on silver's natural key (severity=error per PR #4394).

When any of these fire, the response usually does NOT involve adding a row to this seed — investigate the upstream cause first. The seed is for genuine corrections (genesis era, known-wrong CG values), not test-band-aids.

---

## Maintenance cadence

No regular cadence. Edits triggered by:

- A specific `(coingecko_id, date)` having a known-wrong CG-returned value, with stakeholder ratification.
- Pre-feed-era price gaps (rare; the genesis-presale row covers the canonical case).

When in doubt: don't add a row. Defer to upstream fix or surface to Bolton/Lumbergh for ratification.
