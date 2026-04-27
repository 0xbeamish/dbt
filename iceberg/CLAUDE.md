# CLAUDE.md — Iceberg Sub-Project

This sub-project mirrors specific Snowflake Gold tables into Catalog-Linked Iceberg tables in Unity Catalog (Databricks), exposed to external consumers via Delta Share. Schema and data changes must preserve the share contract.

## Critical Constraints

- **NEVER `DROP` an iceberg target table.** Doing so breaks the Delta Share. Always work in-place via `ALTER`.
- **NEVER `--full-refresh` an iceberg model when the source schema has drifted.** The `incremental_unity_catalog_delete_insert` materialization's full-refresh path is `TRUNCATE + INSERT` — it does NOT modify the target's DDL. If the source has a new column the target lacks, `TRUNCATE` succeeds, `INSERT` fails on column-mismatch, and the target is left empty.
- **Identifier case matters.** Existing target columns are stored UPPERCASE (`DATE_DAY`, `CHAIN_NAME`, ...). dbt's INSERT references columns as quoted-uppercase. Adding a new column quoted-lowercase (`"pair"`) will silently break the next dbt run with `invalid identifier 'PAIR'`.

## Architecture

```
Snowflake Gold (PC_DBT_DB.PROD.<table>)               source of truth
        │
        ▼  CTAS into staging tmp (PC_DBT_DB.PROD.<table>__dbt_tmp_*)
        │
        ▼  TRUNCATE + INSERT (full-refresh) or DELETE + INSERT (incremental)
Iceberg targets (Catalog-Linked, Unity Catalog):
   ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.<schema>.<table>
   ARTEMIS_ICEBERG_UNITY_CATALOG_EU_WEST_1.<schema>.<table>
        │
        ▼  Delta Share
Databricks consumers
```

## Playbook: Adding a Column to a Mirrored Table

Order matters. Source first, then schema reconcile on iceberg, then iceberg refresh.

### 1. Update the source model and full-refresh on Snowflake (alone)

The iceberg model and the source model often share a name (e.g. `dexs_swap_pairs`). A naive `dbt run -s <model>` matches BOTH and fires them in parallel — the iceberg run will CTAS from the still-being-rebuilt source and lock in the wrong schema. Always exclude the iceberg package:

```bash
dbt run -s <model_name> --exclude package:artemis_dbt_iceberg --full-refresh --target prod
```

Verify the new column landed on the source:

```sql
SELECT column_name FROM PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'PROD' AND table_name = '<TABLE_UPPER>' AND column_name = '<NEW_COL_UPPER>';
```

### 2. ALTER each iceberg target — UPPERCASE, UNQUOTED

For each target (eu_central_1 AND eu_west_1):

```sql
ALTER ICEBERG TABLE ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."<schema>"."<table>"
  ADD COLUMN <NEW_COL> <TYPE>;

ALTER ICEBERG TABLE ARTEMIS_ICEBERG_UNITY_CATALOG_EU_WEST_1."<schema>"."<table>"
  ADD COLUMN <NEW_COL> <TYPE>;
```

**Critical:** the column name must be **unquoted** so Snowflake folds it to UPPERCASE, matching the existing DDL. Do NOT do `ADD COLUMN "pair" STRING` — quoted lowercase will break the next dbt run.

Verify (column should appear UPPERCASE):

```sql
SELECT column_name, ordinal_position FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = '<schema>' AND table_name = '<table>' ORDER BY ordinal_position;
```

### 3. Full-refresh each iceberg target (separately)

The eu_central_1 model is exposed in the root project's manifest via the `artemis_dbt_iceberg` package. The eu_west_1 model lives only in the iceberg sub-project's manifest.

For eu_central_1 (root project):
```bash
dbt run -s <model_name> --exclude package:artemis_dbt --full-refresh --target prod
```

For eu_west_1 (iceberg sub-project):
```bash
dbt run --project-dir iceberg -s <model_name>_eu_west_1 --full-refresh --target prod
```

After this, `TRUNCATE + INSERT` succeeds because target schema matches the tmp's schema.

### 4. Verify

```sql
SELECT COUNT(*), COUNT(<new_col>)
FROM ARTEMIS_ICEBERG_UNITY_CATALOG_EU_CENTRAL_1."<schema>"."<table>";
```

Both counts should match the source's row count.

## Recovery: Lowercase Column Already on Target

Symptoms: dbt INSERT fails with `invalid identifier '<COL_UPPER>'`; `INFORMATION_SCHEMA.COLUMNS` shows the column as lowercase.

```sql
ALTER ICEBERG TABLE <fqn> RENAME COLUMN "<col_lower>" TO "<COL_UPPER>";
```

If RENAME isn't supported on the Catalog-Linked Iceberg flavor, fall back to:

```sql
ALTER ICEBERG TABLE <fqn> DROP COLUMN "<col_lower>";
ALTER ICEBERG TABLE <fqn> ADD COLUMN <COL_UPPER> <TYPE>;
```

`DROP COLUMN` on an Iceberg target is safe — it does NOT break the Delta Share. (Only `DROP TABLE` does.)

`ordinal_position` gaps after this are cosmetic; Iceberg uses monotonically-increasing column IDs that don't reuse.

## Why the Materialization Doesn't Auto-Evolve

`iceberg/macros/materializations/incremental_unity_catalog_delete_insert.sql`:
- Full-refresh branch: `TRUNCATE + INSERT` (preserves Delta Share — no `DROP`).
- Incremental branch: `DELETE + INSERT` for the lookback window.
- Neither branch runs `ALTER TABLE`.

Schema evolution is a deliberate human-in-the-loop step. The materialization treats target DDL as a stable contract with downstream consumers.

## Selector Reference

| What you want to run | Command |
|---|---|
| Source only (Snowflake Gold) | `dbt run -s <model> --exclude package:artemis_dbt_iceberg ...` |
| eu_central_1 iceberg target only | `dbt run -s <model> --exclude package:artemis_dbt ...` |
| eu_west_1 iceberg target only | `dbt run --project-dir iceberg -s <model>_eu_west_1 ...` |
| Both source and eu_central_1 (avoid for full-refresh!) | `dbt run -s <model> ...` |

## Reference: dexs_swap_pairs Migration (April 2026)

PR #3885 added a canonical `pair` column to `dexs_swap_pairs`. The rollout flushed out the gotchas above:
- Initial parallel run rebuilt source and eu_central_1 simultaneously, locking the iceberg target into the old schema.
- The `--full-refresh` on iceberg `TRUNCATE`d the target then failed at INSERT, leaving it temporarily empty.
- Schema reconcile via `ALTER ... ADD COLUMN` had to be done with unquoted/uppercase identifiers to match dbt's INSERT.

This playbook is the codification of those lessons.
