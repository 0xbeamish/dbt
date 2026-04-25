# CoinGecko Token Prices — CLAUDE.md

Guidance for the CoinGecko pricing domain under `nextgen_dbt/models/dimensions/coingecko_token_prices/` and `coingecko_token_contracts/`. Read alongside the parent `nextgen_dbt/CLAUDE.md`.

## Rebuild target state (PR C — 2026-04)

The rebuild sheds the legacy NOT-IN-freeze silver pattern and consolidates the surface to three Gold artifacts + four views. Silver + Bronze layers feed them; RAW is unchanged.

| File | Alias | Database.Schema | Materialization |
|------|-------|-----------------|-----------------|
| `gold_coingecko_daily_token_observations.sql` | `daily_token_observations` | `GOLD.COINGECKO_TOKEN_PRICES` | incremental delete+insert, cluster `(price_date, coingecko_token_id)`, **contract-enforced** |
| `gold_coingecko_token_profile.sql` | `token_profile` | `GOLD.COINGECKO_TOKEN_CONTRACTS` | incremental merge on `change_id`, SCD2 |
| `gold_coingecko_token_contracts.sql` | `token_contracts` | `GOLD.COINGECKO_TOKEN_CONTRACTS` | incremental merge on `change_id`, SCD2, **contract-enforced** |
| `vw_coingecko_daily_token_observations_by_chain.sql` | same | `GOLD.COINGECKO_TOKEN_PRICES` | view — chain-expanded `(price_date, chain, contract_address)` |
| `vw_coingecko_daily_token_observations_enriched.sql` | same | `GOLD.COINGECKO_TOKEN_PRICES` | view — fact + current profile slice |
| `vw_coingecko_daily_token_observations_as_of.sql` | same | `GOLD.COINGECKO_TOKEN_PRICES` | view — fact + point-in-time SCD2 profile |
| `vw_coingecko_token_contracts_current.sql` | same | `GOLD.COINGECKO_TOKEN_CONTRACTS` | view — `WHERE is_current = true` slice |

ATH/ATL live on the base fact as point-in-time columns alongside the other CoinGecko attributes (populated on days CG reported them, NULL otherwise — consumers who want a ratcheting view can `LAST_VALUE IGNORE NULLS` at query time). There is no separate `token_extremes` SCD2 — with point-in-time semantics on the fact it would have been a redundant re-encoding of the same information, so it was dropped.

## Column naming contract (F2)

Bolton-strict naming applies across the rebuild surface. If you're tempted to reintroduce any of the rejected forms, stop — they were renamed for substantive reasons:

- `coingecko_token_id`, not `coingecko_id` (family consistency).
- `price_usd`, not `price` (explicit currency).
- `total_volume_usd`, not `daily_volume` / `vol_24h`.
- `price_date` / `metric_date` / `effective_start_ts`, never bare `date`.
- `coingecko_observed_at TIMESTAMP_NTZ`, not `coingecko_timestamp_ms BIGINT` (drops the `_ms` antipattern — encoding units in a column name blocks later type changes).
- `_ts` for SCD2 boundaries (`effective_start_ts`, `effective_end_ts`, `change_ts`); `_at` for observation / ingest timestamps.

## NOT IN antipattern — fixed

Legacy `silver_coingecko_token_unified` uses `WHERE (coingecko_id, date) NOT IN (SELECT ... FROM {{ this }})` with `incremental_strategy='merge'`. Compiled MERGE only ever takes the INSERT branch because every staging row is "new" by construction — the UPDATE path is dead. Historical corrections from CoinGecko can never propagate.

New `silver_coingecko_daily_token_observations` uses `incremental_strategy='delete+insert'` with an explicit `incremental_predicates` that (a) scopes the DELETE to the 3-day lookback, and (b) adds an OR clause pointing at the correction-detection bridge (`_cg_correction_bridge`). Upstream corrections inside the window propagate automatically; corrections outside the window propagate once `enable_coingecko_correction_detection` is flipped on for a scheduled catch-up run.

## Bridge table — `_cg_correction_bridge`

Created in a pre-hook by `create_coingecko_correction_bridge()`. Silver's pre-hook materializes it; Gold has an idempotent `CREATE TEMPORARY TABLE IF NOT EXISTS` fallback so standalone Gold runs stay evaluable.

- **Off (default `enable_coingecko_correction_detection=false`)**: empty bridge. The predicate's OR clause becomes a no-op; incremental runs stay cheap.
- **On**: bridge is populated with rows whose bronze `price_feed_hash` (4 price columns) or bronze `rollup_hash` (11 attribute columns) changed relative to what silver currently stores — specifically the set of (coingecko_token_id, price_date) pairs to re-DELETE + re-INSERT. Note the bridge does NOT compare silver's canonical `price_observation_hash`, which includes forward-filled values.
- **`fully_backfill_coingecko_ids`**: when that var is non-empty, the bridge is populated with every (token_id, price_date) pair for those IDs — forces full reprocessing without a `--full-refresh`. Macro refuses ids containing single quotes (SQL-injection guard).

Same idiom as `create_detected_events_bridge` under core/evm.

## Shape b — gap-day handling (ratified 2026-04-21)

Silver composes a per-token date spine × bronze price feed × attribute rollup, then applies per-attribute across-day rules (ATH/ATL ratcheting forward-fill; FDV / total_supply / market_cap_rank / 24h-* point-in-time). The terminal `WHERE price_usd IS NOT NULL` filter drops any spine row that received neither a CoinGecko price observation nor an override.

**Gap-day rows (dates with no CoinGecko observation or override within a token's active window) are eliminated in Silver's final SELECT; neither Silver nor Gold materializes NULL-price rows.** Legacy-parity shape (~11.6M rows matching `fact_coingecko_token_date_adjusted_gold`). `source_system = 'gap_fill'` previously existed as a default for spine rows without price; post-ratification those rows never reach silver output. Downstream consumers get one row per (token, date) where a price exists, and can trust that every materialized row carries a valid price.

## Native coin surfacing (F3)

`gold_coingecko_token_contracts` has **NO** rows for native coins. No `:native` / `:gas` synthetic addresses; no `is_native_coin` flag. Native coins (BTC, ETH, DOT, XRP, ADA, …) live only in `gold_coingecko_daily_token_observations`.

For chain-level enrichment of native transfers, the join is two-hop:

```sql
from fact f
join {{ ref('gold_chains_metadata') }} chains
    on f.chain = chains.chain and chains.is_current = true
join {{ ref('gold_coingecko_daily_token_observations') }} p
    on chains.gas_token_coingecko_id = p.coingecko_token_id
   and f.block_date = p.price_date
```

Enforced by `assert_coingecko_token_contracts_no_native_pseudo_addresses.sql` (Layer A.2).

## Full-refresh protection

All PR-C models carry `tags=['protect_from_full_refresh']` + `full_refresh=var("allow_full_refresh_coingecko", false)`. A raw `--full-refresh` won't actually drop+rebuild unless paired with:

```bash
dbt run --select <model> --full-refresh --vars '{"allow_full_refresh_coingecko": true}'
```

Intentional; protects 857 downstream consumers from accidental resets.

## T+1 date shift preserved (F6)

`bronze_coingecko_daily_observations` reads the existing `bronze_coingecko_historical_metrics_date_adjusted`, which applies the T+1 shift (CoinGecko's "March 14 price at 12:01 UTC" is what users call "end of March 13"). 857 legacy consumers expect this shift. New Gold output matches legacy price_date semantics by construction.

## Validation strategy (F7)

**Layer A — mathematical invariants (severity `error`)**:
- `assert_native_transfers_amount_usd_matches_native.sql` (under `tests/core/evm/`, merged earlier — relies on the rebuild flowing through).
- `assert_coingecko_token_contracts_no_native_pseudo_addresses.sql` (this directory) — enforces F3.

**Layer A — completeness (severity `warn`)**:
- `assert_coingecko_price_coverage_per_active_chain.sql` — every active non-testnet chain that declares `gas_token_coingecko_id` should have a price observation for yesterday.

**Layer B — legacy comparison (optional gate)**:
- `test_compare_to_legacy` against `fact_coingecko_token_date_adjusted_gold` with `lookback_days: 30`, `numeric_tolerance: 0.001`, `severity: warn`. Gated by `run_legacy_comparison: true`. Not blocking — diffs are expected (they're the corrections that legacy froze out).

**Layer C — categorical diff audit (ad-hoc post-merge)**:
- Run manually after the first full-refresh lands. See the final plan's F7 section.

## Migration shape

This is PR C of a multi-PR rollout:

| PR | Scope | Status |
|----|-------|--------|
| A  | gokustats-back-end — dimensions-job split + freshness policies | merged |
| B  | `chains_seed.csv` + 22 price-only coin rows | merged |
| C  | **this PR** — new pipeline + 4-table rebuild + +group unblock | open |
| D  | macro swap: 5 legacy CG macros → thin wrappers over the new fact | pending PR C + full-refresh |
| E  | deprecation metadata on legacy `fact_coingecko_token_*` + `dim_coingecko_token_map` | pending PR D |

Nothing in this rebuild deletes legacy data. Legacy keeps running until Chris approves the cutover.
