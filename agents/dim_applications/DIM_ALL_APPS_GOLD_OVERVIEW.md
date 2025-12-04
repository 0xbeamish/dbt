# DIM_ALL_APPS_GOLD Overview (Legacy Implementation)

> **Note:** This document describes the **original** `dim_all_apps_*` flow in `models/dimensions/labeling/` (part of the main `artemis_dbt` project). For the **new** RAW→BRONZE→SILVER→GOLD implementation, see `nextgen_dbt/models/dim_applications/README.md`.

## Why this dimension exists
- Single source of application metadata (IDs, categories, token info, descriptive text, developer contacts).
- Feeds every labeling flow (address labeling, stablecoin tagging, explorer/BAM apps, etc.).
- Acts as metadata hub for namespaces used across analytics, so data freshness and naming consistency are critical.

This legacy system will eventually be replaced by the Type-2 SCD implementation in `nextgen_dbt`, but remains operational during the migration period.

---

## Lineage at a glance

1. **Manual seed (`seeds/all_apps_2025_05_07_seed.csv`)**
   - Curated CSV of application metadata (application/category IDs, CoinGecko IDs, icons, websites, developer contacts, last-updated info).
   - Materialized as `all_apps_2025_05_07_seed` via dbt seed.

2. **Frontend overrides (`dim_all_frontend_labeled_applications*`)**
   - `PROD_LANDING.raw_manually_labeled_applications_parquet` → `dim_all_frontend_labeled_applications_changelog`.
   - Filters out test rows, converts JSON, retains every edit with timestamps.
   - `dim_all_frontend_labeled_applications` keeps the latest row per `artemis_application_id`.

3. **Token enrichment (`dim_coingecko_tokens`)**
   - Built on `fact_coingecko_token_metadata`, which ingests the latest extraction of CoinGecko’s API feed and flattens links, descriptions, and images.

4. **Silver layer (`dim_all_apps_silver`)**
   - Full outer join of seed (`sil`) and frontend (`ma`) keyed on `artemis_application_id`.
   - Adds CoinGecko imagery/symbol fallbacks.
   - `COALESCE` ensures `ma` values override `sil`, then token data, with default timestamps.
   - `QUALIFY ROW_NUMBER` deduplicates by keeping the freshest `last_updated_timestamp`.

5. **Gold layer (`dim_all_apps_gold`)**
   - Thin select from silver; materialized table.
   - Downstream references expect one row per application with the merged attribute set.

6. **Changelog auditing (`dim_all_apps_changelog`)**
   - `dbt_utils.union_relations` of frontend changelog + seed for time-ordered history.
   - Adds `_dbt_source_relation` and `priority` (frontend rows outrank seed) for troubleshooting lineage.

```
Seed CSV ─┬─> dim_all_apps_changelog ─┐
          ├─> dim_all_apps_silver ────┼─> dim_all_apps_gold (current canonical view)
Frontend ─┘                           │
CoinGecko tokens ─────────────────────┘
```

---

## Column status & cleanup opportunities

| Column | Notes / issues | Proposed action |
| --- | --- | --- |
| `artemis_application_id` | Natural key used everywhere | Keep as `application_id`; offer backward-compatible alias. |
| `artemis_category_id`, `artemis_sub_category_id` | Stored as opaque codes | Rename to `category_code` / `sub_category_code` and join to category dimension for display names. |
| `artemis_id` | Often duplicate slug; unclear usage | Profile downstream usage; if redundant move to `legacy_slug` or JSON of external IDs. |
| `visibility` | String `'TRUE'/'FALSE'` | Cast to boolean, rename `is_visible`. |
| `symbol`, `icon` | Mix of token/app assets | Split to `token_symbol`, `icon_url`; source priority: frontend override → CoinGecko → seed. |
| Developer contact fields | Many nulls, inconsistent semantics | Consolidate/rename to `developer_org`, `developer_contact_email`, `developer_contact_x`. Drop column if >99% null and unused. |
| `last_updated_by`, `last_updated_timestamp` | Sometimes null or string | Enforce `TIMESTAMP_NTZ`; default to `'2025-03-01'` is already present but should move to staging where we can tag `ingested_at`. |
| `_dbt_source_relation`, `priority` | Debug-only columns in changelog | Keep for auditing but exclude from business-facing silver/gold; expose `source_system`/`source_rank` when we build the Type-2 table. |

Action items (completed in `nextgen_dbt` implementation):
- ✅ Created RAW layer views to expose seed + manual feeds without transformation.
- ✅ Built BRONZE incremental models that normalize columns (`artemis_application_id` → `application_id`, cast booleans/numerics, add source metadata).
- ✅ Implemented per-source SILVER SCD2 models (`silver_applications_manual`, `silver_applications_seed`) with change detection + effective dating.
- ✅ Created unified GOLD dimension (`dim_applications`) that merges both sources with priority deduplication.
- ✅ Added silver snapshots (`silver_applications_{manual,seed}_snapshot`) for recovery if SCD2 tables are rebuilt.
- ✅ Removed timestamp column from seed CSV (now derived in pipeline).
- ⏳ Compatibility views: not yet built; legacy `dim_all_apps_gold` will need a view pointing to nextgen gold once consumers migrate.

---

## Key downstream consumers

| Model | Purpose | Dependency |
| --- | --- | --- |
| `dim_all_addresses_labeled_silver/gold` | Map addresses to friendly app metadata | Joins on `artemis_application_id` for names, icons, categories. |
| `fact_daily_bam_datahub_v2`, `all_chains_gas_dau_txns_by_application` | BAM metrics per namespace | Pulls token symbols, icons from gold. |
| `fact_daily_onchainexplorer_datahub` | Explorer charts for DAU/gas | Enriches namespaces with app name/icon/category via gold. |
| Stablecoin models (`agg_stablecoin_transfers_l30d`, `stablecoin_metrics_automatic_labels`) | Labeled inflow/outflow analytics | Uses gold to attach categories and icons when tagging addresses. |
| `dim_app_datahub` | Master app dimension for data hub exports | Selects from gold to expose metadata + earliest deployment info. |

Because so many surfaces rely on consistent columns, any schema change must be coordinated or wrapped by compatibility layers.

---

## Implementation: `dim_applications` (Type 2 SCD) in `nextgen_dbt`

The new implementation follows a clean RAW → BRONZE → SILVER → GOLD pattern:

1. **RAW layer (`nextgen_dbt/models/dim_applications/raw/`)**
   - `raw_applications_seed` (view) – exposes the seed CSV without transformation.
   - `raw_applications_manual` (view) – unpacks parquet JSON from landing zone.
   - Both land in `RAW.DIMENSIONS` schema.

2. **BRONZE layer (`nextgen_dbt/models/dim_applications/bronze/`)**
   - `bronze_applications_seed` (incremental) – normalizes seed data with column renames (`artemis_application_id` → `application_id`), type casts, filters nulls, adds `observed_at` timestamp.
   - `bronze_applications_manual` (incremental) – parallel transformations for manual feed, uses upstream `LAST_UPDATED_TIMESTAMP` as `change_ts`.
   - Both emit standardized schema with `source_system`, `source_rank`, and land in `BRONZE.DIMENSIONS`.
   - Unique keys: `(application_id, change_ts/observed_at)` preserve every snapshot.

3. **SILVER layer (`nextgen_dbt/models/dim_applications/silver/`)**
   - `silver_applications_manual` (incremental) – reads bronze manual, computes `attribute_hash` and `change_id`, detects attribute changes via `lag()`, assigns effective dates via `lead()`.
   - `silver_applications_seed` (incremental) – parallel SCD2 logic for seed feed.
   - Both implement Type-2 SCD with `effective_start_ts`, `effective_end_ts`, `is_current` flag, and land in `SILVER.DIMENSIONS`.
   - Unique key: `change_id`.

4. **GOLD layer (`nextgen_dbt/models/dim_applications/gold/`)**
   - `dim_applications` (incremental) – unions both silver sources, deduplicates by `(application_id, effective_start_ts)` with manual (source_rank=1) winning over seed (source_rank=2).
   - Lands in `GOLD.DIMENSIONS` as the canonical dimension for downstream consumption.

5. **Protection & recovery**
   - Silver snapshots (`silver_applications_{manual,seed}_snapshot`) provide weekly backups of SCD2 history.
   - Tests enforce uniqueness on `change_id`, `application_sk`, and validate not-null constraints.
   - Database/schema routing configured via `dbt_project.yml` with environment variable overrides.

6. **Next steps**
   - Build compatibility view in legacy project (`models/dimensions/labeling/dim_all_apps_gold_compat`) pointing to `GOLD.DIMENSIONS.dim_applications`.
   - Migrate downstream consumers to reference nextgen gold table.
   - Publish column rename map and document `is_current = true` filter pattern for "current view" queries.
   - Deprecate legacy `dim_all_apps_*` models once migration is complete.

---

## Quick FAQ

**Is the seed required once frontend overrides exist?**  
Yes. The seed is still the base registry and covers apps not yet labeled via the UI. It also acts as the fallback when frontend data is missing.

**How do CoinGecko IDs matter?**  
They enable icon/symbol enrichment and connect to price/time-series tables. Missing IDs should be treated as data-quality issues.

**Where to add a new app?**  
- If it needs immediate exposure everywhere, add to the seed (CSV) and/or label it via the frontend tool.  
- Ensure `artemis_application_id` matches the namespace used in other data sources to avoid duplication.

**What’s the plan for “junk” columns?**  
We’ll retain them in history for completeness but the new `dim_applications_current` view will expose a curated set. Downstream models can migrate gradually.



