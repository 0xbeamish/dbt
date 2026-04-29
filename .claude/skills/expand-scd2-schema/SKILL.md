---
name: expand-scd2-schema
description: Use when adding a column to a dim seed CSV in nextgen_dbt/models/dimensions/, or recovering from "invalid identifier" errors on a raw_<dim> view caused by seed schema drift. Covers SCD2-history-preserving recovery and the correct first-time procedure.
---

# Expand SCD2 Schema

For dim chains shaped: `<dim>_seed.csv` -> `raw_<dim>` (view) -> `bronze_<dim>` (incremental) -> `silver_<dim>` (incremental SCD2) -> `gold_<dim>` (incremental). Adding a column to the seed CSV alone does NOT propagate. This skill covers both the forward path (do it right) and the recovery path (it's already broken in prod).

## Forward mode — adding a new column the right way

### 1. Edit the seed CSV
Add the column to `nextgen_dbt/models/dimensions/<dim>/seeds/<dim>_seed.csv` (header + values).

### 2. Verify column name (naming-review checkpoint)
`on_schema_change=append_new_columns` is silent on names — whatever you put in the seed CSV propagates through bronze → silver → gold and is permanent. Confirm the new column conforms to nextgen naming convention BEFORE reseed:

- Snake case, no abbreviations: `revenue_amount` not `rev_amt`, `transaction_count` not `txn_ct`.
- No temp/scratch names: `data`, `value`, `temp_field`, `new_col`.
- Suffix one of `_at`, `_count`, `_usd`, `_native`, `_amount`, `_ratio` when applicable.
- Semantic clarity — a reader unfamiliar with the dim should infer the meaning from the name.

Reviewer signs off on the name in the PR BEFORE reseed. The hash-and-propagate flow makes name mistakes hard to walk back once they land in prod.

### 3. Edit the medallion SQL
Project the new column through every layer:
- `raw/raw_<dim>.sql` — `<col>::<type> as <col>,`
- `bronze/bronze_<dim>.sql` — passthrough (apply `nullif`/casts as the dim convention requires)
- `silver/silver_<dim>.sql` — passthrough AND add to the `attribute_hash` `concat_ws(...)` argument list (otherwise SCD2 won't fire on column-only changes)
- `gold/gold_<dim>.sql` — passthrough

### 4. Add the schema.yml column definition (each layer's schema.yml)
Document the column in the corresponding `schema.yml` for every layer it lands on (`raw/schema.yml`, `bronze/schema.yml`, `silver/schema.yml`, `gold/schema.yml`).

Some dim folders ship without a per-layer `schema.yml` today — `chains/{bronze,silver}` and `protocols/{bronze,silver}` have none; `chains/gold` and `protocols/gold` ship as `tests.yml`. If a layer lacks `schema.yml`, create one — see "Schema.yml scaffolds" below for the column-block template.

#### Contract-enforced models (canonical: `gold_coingecko_token_contracts`)

If the model's `schema.yml` declares `contract: enforced: true` (today: `gold_coingecko_token_contracts`, `gold_coingecko_daily_token_observations`), the contract block MUST include the new column with its `data_type` (and any `constraints`) in the SAME PR as the seed/SQL change. Otherwise `dbt compile` fails on a contract violation BEFORE `on_schema_change` can fire — blocks the whole PR.

```yaml
columns:
  - name: <new_col>
    data_type: <SNOWFLAKE_TYPE>           # e.g., NUMBER(38,0), VARCHAR, TIMESTAMP_NTZ
    description: "<one-line semantic>"
    constraints:                          # optional, only if applicable
      - type: not_null
```

### 5. on_schema_change is inherited project-level (no per-file edit needed)
As of PR #4136, `on_schema_change=append_new_columns` is set project-level under `dimensions:` in `nextgen_dbt/dbt_project.yml`. Every model under `nextgen_dbt/models/dimensions/` (current and future) inherits it automatically — no per-file `{{ config(...) }}` edit required.

If a specific dim model needs different behavior (rare: e.g., wants `sync_all_columns` to also drop renames, or `fail` to gate on human review), set it explicitly in that model's `{{ config(...) }}` to override the project-level default. Expected to be never.

Without project-level (or per-file) configuration, dbt's default `ignore` silently drops the new column from incremental writes — the original `peg_currency` outage that motivated PR #4134.

### 6. Reseed (REQUIRED — `--full-refresh`)
Without `--full-refresh`, `dbt seed` will not recreate the seed table and the new column never lands physically.
```bash
cd ~/dbt && source syncenv
dbt seed --project-dir nextgen_dbt -s <dim>_seed --target prod --full-refresh
```

### 7. Run the chain incrementally — NEVER `--full-refresh`
```bash
dbt run --project-dir nextgen_dbt -s +gold_<dim> --target prod
```

#### Expected SCD2 churn (read BEFORE the run)

If the new column is included in `silver/silver_<dim>.sql`'s `attribute_hash` `concat_ws(...)` (Step 3), every existing current row gets a new `attribute_hash` value at run time → silver writes a fresh SCD2 record for every current row. This produces a churn wave on the first post-amendment incremental run that can look like a data-quality regression. It's not — it's expected, and silver's SCD2 history is correct.

**Pre-run row-count checkpoint:**
```sql
SELECT
  (SELECT COUNT(*) FROM SILVER.<SCHEMA>.<DIM>)                             AS silver_total_before,
  (SELECT COUNT(*) FROM SILVER.<SCHEMA>.<DIM> WHERE is_current = TRUE)     AS silver_current_before;
```

**Post-run, expected delta:**
- `silver_total_after = silver_total_before + silver_current_before` (one new SCD2 record per existing current row)
- `silver_current_after = silver_current_before` (the new records become current; the prior currents close out)

If the new column is NOT included in `attribute_hash` (extraction-artifact column, intentionally excluded from history), there is no churn — `silver_total_after = silver_total_before`. Confirm this matches your design intent. Either outcome is fine; the wrong outcome is a surprise.

### 8. Verify
See the validation query at the bottom.

## Recovery mode — asset is already broken in prod

Symptom: `Database Error in model raw_<dim> ... invalid identifier '<NEW_COL>'`

Caused by: someone merged a PR adding `<new_col>` to the seed CSV + medallion SQL, but did NOT reseed. Optionally compounded by missing `on_schema_change` on bronze/silver/gold (no longer possible for dims since PR #4136 set it project-level).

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

> Note: with project-level `on_schema_change=append_new_columns` in place, dbt would auto-ALTER on the next incremental run anyway. Doing the ALTERs explicitly is faster + deterministic and confirms history is intact before any model writes.

### 4. Run the chain incrementally — NEVER `--full-refresh`
```bash
dbt run --project-dir nextgen_dbt -s +gold_<dim> --target prod
```
Expect: bronze appends a fresh `observed_at` snapshot per contract; silver writes new SCD2 versions for contracts whose `<new_col>` changed via `attribute_hash` (and one fresh version for every current row if `<new_col>` was added to `attribute_hash` — see "Expected SCD2 churn" above); gold merges through.

### 5. Verify with the validation query

### 6. Re-trigger the failing asset in Dagster Cloud

## Schema.yml scaffolds

For dim folders that don't yet have a per-layer `schema.yml` (chains/, protocols/), use these templates as the starting point. Drop into the corresponding folder, then add per-column blocks for every column the layer projects.

### Bronze layer (`bronze/schema.yml`)

```yaml
version: 2

models:
  - name: bronze_<dim>
    description: "<one-line — what this layer does>"
    columns:
      - name: <pk_col>
        description: "<semantic>"
        data_tests:
          - not_null
      - name: <new_col>
        description: "<semantic>"
      # ... add one block per column the layer projects ...
```

### Silver layer (`silver/schema.yml`)

```yaml
version: 2

models:
  - name: silver_<dim>
    description: "<one-line — SCD2 history>"
    columns:
      - name: change_id
        description: "SCD2 surrogate primary key"
        data_tests:
          - unique
          - not_null
      - name: <natural_key>
        description: "Natural key — joined to <upstream>"
      - name: effective_start_ts
        description: "SCD2 boundary — start of this version's validity"
      - name: effective_end_ts
        description: "SCD2 boundary — end of this version's validity (NULL if current)"
      - name: is_current
        description: "TRUE for the latest version of each natural key"
      - name: <new_col>
        description: "<semantic>"
      # ... add one block per column the layer projects ...
```

### Gold layer (`gold/schema.yml`)

```yaml
version: 2

models:
  - name: gold_<dim>
    description: "<one-line — query surface>"
    config:
      contract:
        enforced: false                   # set to true ONLY for interface dims (see contract-enforced models above)
    columns:
      - name: <natural_key>
        description: "Natural key"
        data_tests:
          - not_null
      - name: <new_col>
        description: "<semantic>"
        # If contract.enforced=true, also add:
        # data_type: <SNOWFLAKE_TYPE>
      # ... add one block per column the layer projects ...
```

If a dim folder ships with `tests.yml` instead of `schema.yml`, rename the file (`git mv tests.yml schema.yml`). dbt recognizes either, but contributors searching for `schema.yml` will not find column docs hiding in `tests.yml`.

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
| Add the column to silver's `attribute_hash` and panic at the churn wave | Expected — every existing current row writes a fresh SCD2 record on the first run after the column lands. See "Expected SCD2 churn" above |
| Delete the seed table to force a "reseed" | Safe ONLY for the seed; never drop bronze/silver/gold — SCD2 history lives there |
| Rename a column via the seed CSV | `append_new_columns` is purely additive — a rename creates dual columns (old + new) physically in the table while only the new shows up downstream. See the codebase rename procedure in `CLAUDE.md`, not this skill |
| Add a column to a contract-enforced gold without updating the contract `data_type` in the same PR | `dbt compile` fails on contract violation BEFORE `on_schema_change` can fire — blocks the PR |

## Reference

- PR #4134 — initial fix on protocol_contracts after `peg_currency` outage (per-file `on_schema_change` config)
- PR #4136 — moved `on_schema_change=append_new_columns` to project-level `dimensions:` in `nextgen_dbt/dbt_project.yml` (inherits to all current + future dim incrementals); also amended this skill with naming-review checkpoint, contract-interaction step, schema.yml scaffolds, and SCD2-churn warning per Bolton + Porter review feedback
- PR #4137 — initial creation of this skill
