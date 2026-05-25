---
title: FE-breakage pre-scope inventory for quality_hub full-refresh (#5128 §B1.H1/H2/H3)
description: Empirical inventory of FE service-account queries that will break when the quality_hub full-refresh fires as a forcing function against the post-#5066 + post-#4988 cube surface. Pre-scoped so the frontend fleet can dispatch §B1.H1/H2/H3 rename/drop sweeps with zero scoping latency.
audience: frontend fleet (rework dispatch) + Chris (route confirmation)
last_updated: 2026-05-25
---

# FE-breakage pre-scope inventory — `quality_hub` full-refresh (#5128 §B1.H1/H2/H3)

Per the cross-fleet routing companion in [#5128](https://github.com/Artemis-xyz/dbt/pull/5128) §B1.H1/H2/H3, the upcoming `dbt run --select group:quality_hub --target prod --full-refresh` is positioned as a forcing function to surface FE references against:

- The 11 pre-#5066 cube-alias renames (§B1.H1)
- The 7 dropped supply-column flavors (§B1.H2)
- `token_asset_class` filters on the 7 token-grain cubes from the #5066 selective DROP (§B1.H3)

This doc captures the empirical inventory of FE breakage that the forcing function will trigger — pre-scoped so the frontend fleet can dispatch §B1.H1/H2/H3 sweeps with zero scoping latency.

## Headline finding

**Zero observed FE breakage in trailing 7 days** across all three surveyed surfaces. The FE backend (`SERVICE_BACKEND`) does not consume EVM token-grain metric cubes (old OR new naming) in this 7-day window at all — its query traffic targets other surfaces entirely.

Recommendations + load-bearing caveats below — **do NOT declare all-clear without addressing the four caveats** before standing down the FE-side rework lane.

## Survey methodology

- **Source:** `SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY`, `execution_status = 'SUCCESS'`
- **Window:** trailing 7 days
- **User scope:** the artemis-quality-hub FE backend service account
- **Aggregation:** per-signature (deduped via query-text hash), capped at top-100 signatures per survey
- **Match shape:** case-insensitive substring + RLIKE word-boundary matching (disambiguates prefix overlaps such as `daily_token_supply` vs `daily_token_supply_chain`)

## FE user identification

**Identified user:** `SERVICE_BACKEND`

Confirmation:

- `SNOWFLAKE.ACCOUNT_USAGE.USERS.comment` = `"stored in heroku config vars"` — matches the heroku-hosted artemis-quality-hub backend pattern
- `type` = `LEGACY_SERVICE`
- 29,928 queries in trailing 7 days (9,824 distinct signatures)
- Sample query-shape inspection confirms FE-backend traffic: stablecoin tile aggregates, bridge-flow dashboards, equities ticker pulls, investment-memo content, narrative metric snapshots

Candidates ruled out: no Snowflake user matched the `%FE%`, `%QH%`, `%QUALITY%`, `%ARTEMIS_QH%` patterns; FE-tier siblings (`SERVICE_HEX`, `SERVICE_SIGMA`, `SERVICE_STREAMLIT`) are separate consumer surfaces (BI tools, not the FE backend in this scope).

## Survey 2a — pre-#5066 cube-alias readers (11 renames)

| Survey | Original target | Post-#5066 replacement | Hit count | Last executed | Query signature |
|---|---|---|---|---|---|
| 2a | any of the 11 renamed cubes (see #5128 §B1.H1 for the full alias list) | (see #5128 §B1.H1 replacement map) | **0** | n/a | n/a |

**No hits.** SERVICE_BACKEND made zero successful queries referencing any of the 11 renamed cubes in the trailing 7 days.

## Survey 2b — dropped supply-column readers (7 columns)

| Survey | Original column | Post-#5066 replacement | Hit count | Last executed | Query signature |
|---|---|---|---|---|---|
| 2b | `supply_usd_scrubbed`, `supply_usd_raw`, `supply_native_scrubbed`, `supply_native_raw`, `holder_count_scrubbed`, `holder_count_raw`, `holder_count_dust_filtered` | Read `nextgen_scrubbed_value` from `agg_comparison_chain_contract_date` SSOT, or replicate the `circulating_residual` macro: `total_supply_usd - bridged_supply_usd - treasury_supply_usd - premint_supply_usd - peg_stability_supply_usd - wrap_mint_supply_usd` | **0** | n/a | n/a |

**No hits.** Zero references to any of the 7 dropped supply/holder columns in the trailing 7 days.

## Survey 2c — `token_asset_class` filter on token-grain cubes (7 cubes)

| Survey | Original surface | Post-#5066 replacement | Hit count | Last executed | Query signature |
|---|---|---|---|---|---|
| 2c | `token_asset_class` on any of the 7 token-grain cubes | Column DROPPED from token-grain. JOIN to `gold_protocol_contracts` if asset-class filtering is needed | **0** | n/a | n/a |

**No hits.** Broader scan confirms SERVICE_BACKEND has zero `token_asset_class` references anywhere in the window, against any cube.

## Unexpected findings

**No FE-class consumers of pre-#5066 surfaces were found.** Belt-and-suspenders surface scan results:

| Surface scan on SERVICE_BACKEND | Hit count |
|---|---|
| `agg_daily_evm_transfer_metrics%` (any token-grain cube) | 0 |
| `agg_daily_evm_supply%` | 0 |
| `daily_supply_metrics%` (post-#5066 naming) | 0 |
| `daily_transfer_metrics%` (post-#5066 naming) | 0 |
| `daily_fees_metrics%` (post-#5066 naming) | 0 |

The FE backend does not consume EVM token-grain metric cubes (old OR new naming) in this 7-day window. The 30k queries it does run target other surfaces entirely — stablecoin aggregates (`agg_daily_stablecoin_*`), bridge flows (`agg_daily_bridge_flows_metrics`), equities (`GOLD.EQUITIES.*`), bespoke FE templates not in #5066 / #4988 scope.

## Summary

| Metric | Value |
|---|---|
| FE user identified | `SERVICE_BACKEND` (heroku-hosted backend) |
| Total SERVICE_BACKEND queries (window) | 29,928 |
| Distinct query signatures (window) | 9,824 |
| Survey 2a hits (cube aliases) | 0 distinct, 0 executions |
| Survey 2b hits (dropped supply columns) | 0 distinct, 0 executions |
| Survey 2c hits (`token_asset_class` on token-grain) | 0 distinct, 0 executions |
| **Total broken queries observed** | **0 distinct, 0 executions** |
| Unexpected findings | None |

## Recommendations for the frontend fleet pre-Op-fire

The empirical 7-day signal is "no breakage to fix" — but **do not declare all-clear** without addressing the four caveats below. Each is a load-bearing precondition for the finding's validity.

### Confirm `SERVICE_BACKEND` is the live FE read user

Quick check with the frontend fleet: "is `SERVICE_BACKEND` your live read user, or are FE reads multi-tenanted under other accounts?" If the FE recently switched users (or runs partially under personal accounts during dev), the survey scope is wrong and the inventory under-counts.

### Extend the survey window to 30 or 90 days to catch cold-path endpoints

A 7-day window will miss:

- Weekly reports (e.g., Monday-morning dashboards)
- Infrequently visited pages
- Monthly snapshots
- Quarterly investment memos that may regenerate on cron

Recommended follow-up: re-run the three surveys against `SERVICE_BACKEND` widening the window to `DATEADD('day', -30, …)` or `-90`. Same survey shape; just expand the lookback. Any signature that fired even once in the longer window represents a live code path that will eventually re-execute.

### Cache-warm read risk

If the FE has client-side or Redis-cached results from old-surface queries that haven't been re-fetched in 7d but will refresh on stale-cache eviction post-Op, those re-fetches will fail. The 30/90-day re-scan addresses this too.

### Other FE-tier users not in this survey

Hex notebooks (`SERVICE_HEX`), Sigma dashboards (`SERVICE_SIGMA`), Streamlit apps (`SERVICE_STREAMLIT`) are FE-tier consumers in a broader sense. This survey scoped specifically to the artemis-quality-hub FE backend; if the frontend fleet wants belt-and-suspenders, these warrant a parallel scan with the same three surveys.

## Cross-references

- [#5128](https://github.com/Artemis-xyz/dbt/pull/5128) — cross-fleet routing companion to `qh_post_5066_rework` (parent)
- [#5066](https://github.com/Artemis-xyz/dbt/pull/5066) — naming refactor + 14 cube renames (3 new entity-family cubes)
- [#4988](https://github.com/Artemis-xyz/dbt/pull/4988) — supply component-enumeration redesign (drops `_scrubbed`/`_raw` flavor; replaces with `total_*` + 5 components; circulating supply DERIVED via `circulating_residual` macro at the comparison-view layer)
- [`qh_post_5066_rework.md`](qh_post_5066_rework.md) §B1.H1/H2/H3 — original rename/drop inventory
