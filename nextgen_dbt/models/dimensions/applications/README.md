# Dim Applications Flow

## Layer Responsibilities

**Raw**  
- Lightweight views over source data (seed CSV + manual parquet feed).  
- No transformations; just expose columns for bronze to consume.

**Bronze**  
- Apply column renames (`artemis_application_id` → `application_id`), type casts, and basic filtering.  
- Incremental tables keyed on `(application_id, change_ts/observed_at)` to preserve every upstream snapshot.  
- No SCD2 logic here—bronze just captures raw changes.

**Silver**  
- Per-source Type-2 SCD models (`silver_applications_manual`, `silver_applications_seed`).  
- Compute `change_id` + `attribute_hash`, detect actual attribute changes via lag/lead windowing, and emit effective dates.  
- Each source maintains its own historical dimension so you can audit manual vs seed changes independently.

**Gold**  
- `dim_applications` unions both silver sources and applies final dedup (manual wins over seed when both touch the same app at the same timestamp).  
- Materialized as incremental with `unique_key='change_id'` to efficiently merge net-new changes from silver.

**Snapshots**  
- `snapshots/dim_applications/silver_applications_{manual,seed}_snapshot.sql` archive silver SCD2 tables weekly.  
- Purpose: recovery path if silver tables are ever full-refreshed or someone accidentally drops the Type-2 history.  
- Run: `dbt snapshot --select dim_applications.*`  
- Scheduling: add a weekly Dagster job with the same env vars as your daily dbt run; monitor logs for failures.

## Workflow

1. Update `nextgen_dbt/models/dimensions/applications/seeds/dim_applications_seed.csv` or let the manual feed arrive in landing zone.
2. Run `dbt seed --select dim_applications_seed` (if seed changed).
3. Run `dbt run --select dim_applications` (builds raw views → bronze incrementals → silver SCD2 → gold unified dimension).
4. Periodically run `dbt snapshot --select dim_applications.*` (weekly or after major seed loads).

**Initial setup / full rebuild:**
```bash
cd nextgen_dbt
source ../venv/bin/activate
DBT_PROFILES_DIR=.. dbt seed --select dim_applications_seed
DBT_PROFILES_DIR=.. dbt run --full-refresh --select dim_applications
DBT_PROFILES_DIR=.. dbt test --select dim_applications
DBT_PROFILES_DIR=.. dbt snapshot --select dim_applications.*
```

**Key points:**  
- Bronze captures every upstream snapshot; incremental merges on `(application_id, change_ts/observed_at)`.  
- Silver filters for new `change_ts` values from bronze, then computes `change_id` and SCD2 effective dates.  
- Gold filters for new `change_id` values from silver, merging both sources into a unified SCD2 dimension.  
- Avoid `--full-refresh` on bronze/silver unless restoring from snapshots (bronze is the change log; silver holds SCD2 history).

---

## Roadmap & Schema Refinement

### Phase 1: Schema Standardization (Current Priority)

**a) Application metadata audit**
- Review all columns in current seed + manual feeds for usage, completeness, and naming consistency.
- Survey downstream consumers (`dim_all_addresses_labeled`, BAM models, explorer dashboards, stablecoin flows) to understand which attributes are critical.
- Document column definitions, acceptable values, and data quality expectations.
- Propose final schema with standardized naming (`application_id`, `category_code`, `is_visible`, etc.).

**b) Seed file alignment**
- Update `dim_applications_seed.csv` to match the finalized schema (we control this input).
- Remove deprecated/unused columns; add any missing standard fields.
- Ensure consistent data types (booleans as TRUE/FALSE, numeric IDs as integers, timestamps in ISO format).
- Version the seed with date suffix or semantic version for rollback capability.

**c) Pipeline schema enforcement**
- Define target schema in `GOLD.DIMENSIONS.dim_applications` as the canonical contract.
- Work backwards through layers:
  - **Silver**: Ensure both `silver_applications_manual` and `silver_applications_seed` emit identical schemas (all columns, types, nullability).
  - **Bronze**: Update transformations to handle upstream schema drift and normalize to silver requirements.
  - **Raw**: Keep as thin wrappers; any schema changes happen in bronze.
- Update tests to enforce schema contracts (not-null, unique, foreign key references to categories/ecosystems).

**d) Coordination with frontend labeling (foxxed)**
- Align manual application labeling UI with the finalized schema (add/remove fields as needed).
- Ensure `raw_manually_labeled_applications_parquet` emits columns matching the seed structure.
- Coordinate release timing: schema changes in dbt + UI updates should deploy together.
- Establish a feedback loop: if analysts request new attributes, update schema → seed → UI in lockstep.

### Phase 2: Downstream Migration

- Build compatibility view in legacy project (`models/dimensions/labeling/dim_all_apps_gold_compat.sql`) pointing to `GOLD.DIMENSIONS.dim_applications`.
- Publish column rename map and migration guide for downstream consumers.
- Gradually migrate models to reference nextgen gold table.
- Deprecate legacy `dim_all_apps_*` models once all consumers are migrated.

### Phase 3: Data Quality & Enrichment

- Implement dbt exposures to track which dashboards/reports depend on `dim_applications`.
- Add data quality checks: missing CoinGecko IDs, orphaned category codes, stale `last_updated_by` values.
- Explore automated enrichment: pull additional metadata from CoinGecko, DefiLlama, GitHub APIs.
- Consider adding application relationships (parent/child apps, protocol suites).

