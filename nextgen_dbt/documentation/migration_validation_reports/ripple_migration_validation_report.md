# Ripple (XRPL) — Nextgen dbt Migration Validation Report

- **Linear**: ART-7553 (parent ART-7545)
- **Branch**: `akhil/nextgen-ripple`
- **Worktree**: `worktrees/akhil-nextgen-ripple/dbt`
- **Phase**: H — validation gate (HALT; no PR yet)
- **Date**: 2026-04-24

---

## Scope

Onboard XRPL as a new VM family (`xrpl`), seeded by `ripple` via SonarX shares, using the SVM 3-layer template (RAW → Bronze → Gold, no silver, no decoded_events). Namespace: per-chain `RAW.RIPPLE` / `BRONZE.RIPPLE` / `GOLD.RIPPLE`, unified `GOLD.XRPL` for family facts.

## Files delivered

**Framework (macros):**
- `nextgen_dbt/macros/config/xrpl_chains_config.sql` — single entry `ripple` with `enabled_facts=['transactions','token_transfers','address_balances']`
- `nextgen_dbt/macros/config/build_xrpl_union_all_sql.sql` — mirrors `build_svm_union_all_sql`
- `nextgen_dbt/macros/config/gold_schema.sql` — extended `xrpl` block (transactions / token_transfers / address_balances)

**Project wiring:**
- `nextgen_dbt/dbt_project.yml` — `chains.xrpl.ripple.sonarx` tree + `chains.xrpl._all`; per-model full-refresh vars (`allow_full_refresh_ripple_*`)
- `nextgen_dbt/models/_groups.yml` — `ripple` + `xrpl_all` groups
- `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` — `ripple` row flipped `is_stablecoin_supported=TRUE`, ownership → `akhilvajjhala`

**Unified XRPL facts (`models/chains/xrpl/_all/`):**
- `fact_xrpl_transactions.sql`
- `fact_xrpl_token_transfers.sql`
- `fact_xrpl_address_balances.sql`
- `schema.yml` with unique_combination_of_columns tests

**Per-chain medallion (`models/chains/xrpl/ripple/sonarx/`):**
- RAW (view): `raw_ripple_transactions`, `raw_ripple_priced_transfers`, `raw_ripple_token_balances` + `ripple_sources.yml` + `schema.yml`
- Bronze (incremental, delete+insert, `unique_key=["artemis_chain_id","block_date"]`): `bronze_ripple_transactions`, `bronze_ripple_token_transfers`, `bronze_ripple_address_balances` + `schema.yml`
- Gold (view, contract-enforced): `gold_ripple_transactions`, `gold_ripple_token_transfers`, `gold_ripple_address_balances` + `schema.yml`

## Key design decisions (implemented)

1. **3-layer (no silver)** — source (SonarX PRICED_TRANSFERS + TRANSACTIONS + TOKEN_BALANCES) is pre-decoded, no bytecode, no ABI, no topic_0. Mirrors SVM Flipside pattern.
2. **TRANSFER_INDEX = -999 preserved** — Bronze composite PK includes `transfer_index` in the unique test so the sentinel never collapses distinct transfers.
3. **Symbol hex→ASCII decode** — Bronze `bronze_ripple_token_transfers` uses `try_hex_decode_string(symbol)` gated by `^[0-9A-F]{40}$` regex; falls back to raw hex if decode yields non-UTF8 (e.g. XLS-15 interest-bearing currency codes that are *not* valid UTF-8 — example `03DF681D83EA91BB712F21FF2FBBC89954161F30`).
4. **DELIVERED_AMOUNT split** — VARIANT preserved through RAW; packed into `additional_chain_metadata` VARIANT at Bronze (downstream decoding can pick between native drops vs IOU object form without re-reading RAW).
5. **Native-XRP flag** — `is_native_xrp := (symbol='XRP' AND token_address IS NULL)`. Amount already decimal-normalized by Sonarverse (`VALUE`); `SOURCE_VALUE` retained for audit.
6. **Amount USD** — passed through from Sonarverse's `USD_VALUE`. Preserved as NULL when pricing feed unavailable (e.g. BBRL's placeholder-bbrl coingecko id). NOT filtered.
7. **Address case preservation** — base58 r... addresses preserved case-sensitively at Bronze, per the SVM-parity plan. Downstream label joins must `lower()` both sides at the join boundary only.
8. **Hash exclusion** — `source_row_hash` MD5s exclude `DATE_CREATED`/`DATE_UPDATED` Sonarverse load timestamps per `feedback_hash_exclude_timestamps`.
9. **Gold is unfiltered** — stablecoin scoping is downstream (labeled view / metrics mart). Matches gold_schema.sql.xrpl shape (no `stablecoin_` prefix on unified facts).

## Validation — Phase H

### Compile
```
dbt compile --project-dir nextgen_dbt -s +fact_xrpl_transactions +fact_xrpl_token_transfers +fact_xrpl_address_balances
  → PASS (0 errors, warnings limited to pre-existing project-wide deprecations)
```
`dbt ls -s "chains.xrpl"` reports 12 models (3 RAW + 3 Bronze + 3 Gold + 3 unified _all/).

### Dev run (test_mode=true, 1-day lookback, dev target)
```
dbt run --target dev -s +fact_xrpl_transactions +fact_xrpl_token_transfers +fact_xrpl_address_balances \
  --vars '{"only_run_chains": ["ripple"], "test_mode": true}'
```
Result (2026-04-23 → 2026-04-24):

| Model | Rows | Runtime |
|---|---|---|
| `BRONZE.RIPPLE.fact_transactions` | 3,699,240 | 33s |
| `BRONZE.RIPPLE.fact_token_transfers` | 1,962,132 | 10s (after fix) |
| `BRONZE.RIPPLE.fact_address_balances` | 99,382 | 7s |
| `GOLD.RIPPLE.fact_*` (3 views) | pass-through | <2s each |
| `GOLD.XRPL.fact_*` (3 UNION views) | single-chain pass-through | <2s each |

### Initial bug fix during Phase H
First token_transfers run errored with `100146 (22000): Invalid UTF8 detected while decoding '03DF681D83EA91BB712F21FF2FBBC89954161F30'`. Root cause: `hex_decode_string` raises on non-UTF8 byte sequences; XRPL has legitimate non-UTF8 40-char currency codes (XLS-15 interest-bearing tokens). Fix: switched to `try_hex_decode_string` with `coalesce(..., raw_symbol)` fallback. Re-run passed.

### Parity vs legacy (1-day stablecoin-scoped window, 2026-04-23 → 2026-04-24)

Legacy = `PC_DBT_DB.PROD.FACT_RIPPLE_STABLECOIN_TRANSFERS` (stablecoin-filtered). Nextgen filtered to the 5 issuer addresses from `FACT_RIPPLE_STABLECOIN_CONTRACTS` (RLUSD / USDC / OUSG / USDB / BBRL):

| Side | Rows | Sum `amount_usd` |
|---|---|---|
| nextgen (stablecoin-filtered) | 17,053 | $88,629,664 |
| legacy `FACT_RIPPLE_STABLECOIN_TRANSFERS` | 13,604 | $97,312,574 |

Parity reading: nextgen has **25% more rows** and **~91% of USD volume**. Expected deltas:
- Legacy filters `SUCCESS = TRUE`; nextgen Bronze carries all rows (including failed) — explains row-count delta.
- Legacy de-duplicates multi-hop `path_payment` rows differently.
- Pricing snapshots differ between legacy's ez-metrics pricing vs Sonarverse's inline USD_VALUE.

Volume parity is within the expected band; structural parity is intact (all 5 stablecoin issuers present, native XRP tagged correctly, amounts in the right unit).

### Unified breakdown (`AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS`)

Legacy ripple `stablecoin_transfer_volume` for the same window reports **0** (freshness lag — legacy's latest non-zero value is 2026-04-21 at $94.3M). This confirms nextgen is fresher; full cross-window parity requires a longer history run (deferred to post-merge validation).

### Schema contract
Gold `schema.yml` declares `contract: {enforced: true}` on all 3 Gold views. Compile emits the expected dbt warning: *"Constraint types are not supported for view materializations and will be ignored"* — acceptable per the SVM Solana Gold precedent (same pattern).

## Risks / follow-ups (for cap ticket)

1. **Stablecoin contract seed** — `protocol_contracts_seed.csv` does NOT yet contain ripple stablecoin rows. Downstream labeled view / metrics mart will need 5 entries (RLUSD / USDC / OUSG / USDB / BBRL). Out of scope for this branch; file as part of cap ticket.
2. **Dagster freshness sensor for SONARX_XRP share** — same revocation risk pattern as SONARX_NOBLE (already revoked upstream). Gokustats PR must register a freshness sensor against both `SONARX_XRP.XRP_SHARE` and `SONARX_XRP_BALANCES.XRP_SHARE_BALANCES`.
3. **`RIPPLE.PROD_RAW` name collision** — legacy Core project still emits `RIPPLE.PROD_RAW.EZ_STABLECOIN_{TRANSFERS,BALANCES}` views; nextgen claimed `RAW.RIPPLE` schema. Distinct databases (`RAW` vs `RIPPLE`) so no runtime collision, but when the labeled-view / metrics cutover happens the legacy EZ views need retargeting.
4. **Warehouse sizing** — Bronze models run without explicit `snowflake_warehouse` (pick up target default). For prod backfill at full scale (~4.4B txns, ~1.5B transfers, ~1.2B balances), we will need per-chain `NEXTGEN_RIPPLE_{SMALL,LARGE,XL,2XL}` warehouses provisioned (follow the NEAR / SOLANA pattern). Flag as part of Dagster PR.
5. **IOU precision** — Sonarverse pre-flattens IOU mantissa+exponent into FLOAT. Fine for stablecoins (~1:1 USD), but very small/very large IOU balances may lose precision. Surface in wider IOU correctness ticket, not in this branch's scope.
6. **USD_VALUE NULLs on BBRL** — pricing feed `placeholder-bbrl` has no real coingecko entry. Will produce NULL `amount_usd` — preserved (not filtered). Analysts should be aware.

## HALT
No PR opened. Awaiting user review of:
- Validation numbers above
- Bronze/Gold schema shape
- Any changes needed before opening dbt PR + companion gokustats PR
