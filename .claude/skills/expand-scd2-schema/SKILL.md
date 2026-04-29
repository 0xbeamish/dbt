---
name: expand-scd2-schema
description: Use when adding a column to a dim seed CSV in nextgen_dbt/models/dimensions/, or recovering from "invalid identifier" errors on a raw_<dim> view caused by seed schema drift. Covers SCD2-history-preserving recovery and the correct first-time procedure.
---

# Expand SCD2 Schema

For dim chains shaped: `<dim>_seed.csv` -> `raw_<dim>` (view) -> `bronze_<dim>` (incremental) -> `silver_<dim>` (incremental SCD2) -> `gold_<dim>` (incremental). Adding a column to the seed CSV alone does NOT propagate. This skill covers both the forward path (do it right) and the recovery path (it's already broken in prod).

## Forward mode — adding a new column the right way

### 1. Edit the seed CSV
Add the column to `nextgen_dbt/models/dimensions/<dim>/seeds/<dim>_seed.csv` (header + values).

### 2. Edit the medallion SQL
Project the new column through every layer:
- `raw/raw_<dim>.sql` — `<col>::<type> as <col>,`
- `bronze/bronze_<dim>.sql` — passthrough (apply `nullif`/casts as the dim convention requires)
- `silver/silver_<dim>.sql` — passthrough AND add to the `attribute_hash` `concat_ws(...)` argument list (otherwise SCD2 won't fire on column-only changes)
- `gold/gold_<dim>.sql` — passthrough

### 3. Add the schema.yml column definition (each layer's schema.yml)

### 4. Verify on_schema_change is configured on bronze/silver/gold
Each `{{ config(...) }}` block must contain:
```sql
on_schema_change="append_new_columns",
```
If missing, add it. (See PR #4134 for the canonical example; PR #4136 patched the rest.) Without this, dbt's default `ignore` silently drops the new column from incremental writes.

### 5. Reseed (REQUIRED — `--full-refresh`)
Without `--full-refresh`, `dbt seed` will not recreate the seed table and the new column never lands physically.
```bash
cd ~/dbt && source syncenv
dbt seed --project-dir nextgen_dbt -s <dim>_seed --target prod --full-refresh
```

### 6. Run the chain incrementally — NEVER `--full-refresh`
```bash
dbt run --project-dir nextgen_dbt -s +gold_<dim> --target prod
```

### 7. Verify
See the validation query at the bottom.

## Recovery mode — asset is already broken in prod

Symptom: `Database Error in model raw_<dim> ... invalid identifier '<NEW_COL>'`

Caused by: someone merged a PR adding `<new_col>` to the seed CSV + medallion SQL, but did NOT reseed. Optionally compounded by missing `on_schema_change` on bronze/silver/gold.

### 1. Confirm the seed table is missing the column
```sql
DESCRIBE TABLE RAW.<SCHEMA>.<DIM>_SEED;
-- new column should be absent
```

### 2. Reseed with `--full-refresh`
```bash
cd ~/dbt && source syncenv
dbt seed --project-dir nextgen_dbt -s <dim>_seed --target prod --full-refresh
```
Verify: re-run `DESCRIBE TABLE`. Column must now be present.

### 3. ALTER bronze/silver/gold (preserves SCD2 history)
Snowflake `ALTER TABLE ADD COLUMN` is metadata-only. Existing rows keep their `effective_start_ts`, `effective_end_ts`, `change_id`, `attribute_hash` — full timeline intact. New column is NULL on history rows; populated forward by the next incremental run.
```sql
ALTER TABLE BRONZE.<SCHEMA>.<DIM>  ADD COLUMN <new_col> <TYPE>;
ALTER TABLE SILVER.<SCHEMA>.<DIM>  ADD COLUMN <new_col> <TYPE>;
ALTER TABLE GOLD.<SCHEMA>.<DIM>    ADD COLUMN <new_col> <TYPE>;
```

> Note: if `on_schema_change="append_new_columns"` is set on the model configs, dbt would auto-ALTER on the next incremental run anyway. Doing the ALTERs explicitly is faster + deterministic and confirms history is intact before any model writes.

### 4. Run the chain incrementally — NEVER `--full-refresh`
```bash
dbt run --project-dir nextgen_dbt -s +gold_<dim> --target prod
```
Expect: bronze appends a fresh `observed_at` snapshot per contract; silver writes new SCD2 versions for contracts whose `<new_col>` changed via `attribute_hash`; gold merges through.

### 5. Verify with the validation query

### 6. Re-trigger the failing asset in Dagster Cloud

## Validation query

```sql
SELECT 'BRONZE' AS layer, COUNT(*) AS total_rows, COUNT(<new_col>) AS not_null,
       NULL AS current_rows, NULL AS current_and_not_null
FROM BRONZE.<SCHEMA>.<DIM>
UNION ALL
SELECT 'SILVER', COUNT(*), COUNT(<new_col>),
       SUM(IFF(is_current = TRUE, 1, 0)),
       SUM(IFF(is_current = TRUE AND <new_col> IS NOT NULL, 1, 0))
FROM SILVER.<SCHEMA>.<DIM>
UNION ALL
SELECT 'GOLD', COUNT(*), COUNT(<new_col>),
       SUM(IFF(is_current = TRUE, 1, 0)),
       SUM(IFF(is_current = TRUE AND <new_col> IS NOT NULL, 1, 0))
FROM GOLD.<SCHEMA>.<DIM>;
```

What you want to see:
- All three queries return without "invalid identifier" — column is physically present on every layer
- Current rows have `<new_col>` populated for the relevant subset (e.g., stablecoins)
- Silver `total_rows > current_rows` — SCD2 history retained (older versions exist)
- Gold matches silver on the not-null counts

## Anti-patterns (do not)

| Don't | Why |
|---|---|
| `dbt seed` without `--full-refresh` | No-op for new columns; dbt-snowflake won't recreate the seed table, so the new column never materializes |
| `dbt run --full-refresh` on silver/gold | Wipes SCD2 timeline. `effective_start_ts` and `change_id` regenerate from scratch — every contract gets one current row at "now," all prior versions destroyed |
| Run `dbt seed` from repo root (no `--project-dir nextgen_dbt`) | Selector matches the legacy project, not nextgen — silently no-ops with "selection criterion does not match any enabled nodes" |
| Skip adding the column to silver's `attribute_hash` | SCD2 won't transition on column-only changes; updates appear to "disappear" downstream |
| Delete the seed table to force a "reseed" | Safe ONLY for the seed; never drop bronze/silver/gold — SCD2 history lives there |

## Reference

- PR #4134 — initial fix on protocol_contracts after `peg_currency` outage
- PR #4136 — applied `on_schema_change="append_new_columns"` to remaining medallion incrementals
