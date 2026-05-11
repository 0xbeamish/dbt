# Equities — CLAUDE.md

Guidance for the equities models under `nextgen_dbt/models/equities/`. Read alongside the parent `nextgen_dbt/CLAUDE.md`.

## Pricing pipelines — v1 and v2

Equities pricing currently runs as two parallel pipelines under `nextgen_dbt/models/equities/price_data/`. They source from different upstreams, target different Snowflake locations, and serve different consumer surfaces.

### v1 pipeline (`price_data/massive/`)

The original pipeline. Sources from the Massive provider via the legacy `RAW_EQUITIES` source schema. Feeds the established price/comps/financial-metrics consumers across the equities stack. No changes here as a result of v2.

### v2 pipeline (`price_data/v2/`)

A newer Postgres-first pipeline added to the repo as a parallel surface. Source contract and target shape:

| Layer | Object | Notes |
|-------|--------|-------|
| Source | `EQUITIES_V2` source — schema `RAW_EQUITIES_V2_PG_TO_SF` (declared in `equities_v2_sources.yml`) | dlt-from-Heroku-Postgres ingestion writes the raw daily-bar table here. |
| Gold | `gold_equities_daily_historical_v2` (`GOLD.EQUITIES.gold_equities_daily_historical_v2`) | Daily OHLCV bars with `daily_price_id = date \|\| '_' \|\| current_ticker` as unique key + resolved ticker. Materialized as table; warehouse `EQUITIES_XS`. |

Schema declarations live under `price_data/v2/__equities_v2_pricing__schema.yml`. Tag `nextgen_equities_historical_pricing` + group `nextgen_equities_historical_pricing` scope the v2 surface for selection.

### When to use which

- **Existing consumers** continue against the v1 surface. No automatic cutover.
- **New consumers** can pick the v2 surface when they want the Postgres-first ingestion characteristics (ticker resolution at source, no Snowflake-side dedup) and the simpler daily-bar shape.
- **Coexistence is intentional.** Until a planned consolidation moves the remaining consumers to v2, both pipelines run and their gold tables are independent — never JOIN one to the other for cross-pipeline reconciliation; use the appropriate single surface for each consumer.

## Documentation surfaces

- `nextgen_dbt/models/equities/docs/guide__equities.md` — broader equities guide (financial-metrics + comps + price data + dim reference).
- `nextgen_dbt/models/equities/financial_metrics/all/__financial_metrics__schema.yml` — schema + docstrings for the financial-metrics pipeline (XBRL, IR extracts, private-company data, concept_dimension-based resolution).
- `nextgen_dbt/models/equities/price_data/v2/__equities_v2_pricing__schema.yml` — schema for the v2 gold table.
- `nextgen_dbt/models/equities/equities_v2_sources.yml` — `EQUITIES_V2` source declaration.
