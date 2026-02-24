# Databricks Unity Catalog Iceberg Models

This folder contains dbt models that write to Databricks Unity Catalog via Snowflake's Catalog-Linked Database (CLD) feature.

## Problem

Snowflake's Catalog-Linked Databases connected to Unity Catalog have several limitations:
1. **No CTAS support**: `CREATE TABLE AS SELECT` is not allowed
2. **No CREATE OR REPLACE for shared tables**: Tables in a Delta Share cannot be dropped/recreated
3. **Case-sensitive identifiers**: Schema and table names must be quoted to preserve case

## Solution

Two custom materializations that work around these limitations:

| Materialization | Strategy | Use Case |
|----------------|----------|----------|
| `incremental_unity_catalog` | MERGE | When you need upsert behavior based on unique keys |
| `incremental_unity_catalog_delete_insert` | DELETE + INSERT | When you want to replace data for a time window |

## How It Works

```
┌─────────────────────────────────────────────────────────────────────────┐
│                        Materialization Flow                              │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  1. STAGING (PC_DBT_DB.PROD)                                           │
│     ┌──────────────────────────────┐                                   │
│     │  CREATE TABLE __dbt_tmp      │  ← Standard Snowflake table       │
│     │  AS SELECT ...               │    (CTAS works here)              │
│     └──────────────────────────────┘                                   │
│                     │                                                   │
│                     ▼                                                   │
│  2. TARGET (Unity Catalog CLD)                                         │
│     ┌──────────────────────────────┐                                   │
│     │  If table doesn't exist:     │                                   │
│     │    CREATE ICEBERG TABLE      │  ← Explicit DDL (no CTAS)         │
│     │  If full refresh:            │                                   │
│     │    TRUNCATE TABLE            │  ← Preserves Delta Share          │
│     └──────────────────────────────┘                                   │
│                     │                                                   │
│                     ▼                                                   │
│  3. LOAD DATA                                                          │
│     ┌──────────────────────────────┐                                   │
│     │  MERGE / DELETE+INSERT /     │  ← Based on materialization       │
│     │  INSERT INTO                 │                                   │
│     └──────────────────────────────┘                                   │
│                     │                                                   │
│                     ▼                                                   │
│  4. CLEANUP                                                            │
│     ┌──────────────────────────────┐                                   │
│     │  DROP TABLE __dbt_tmp        │                                   │
│     └──────────────────────────────┘                                   │
│                                                                         │
└─────────────────────────────────────────────────────────────────────────┘
```

## Configuration

### incremental_unity_catalog (MERGE strategy)

```sql
{{
    config(
        materialized='incremental_unity_catalog',
        unique_key=['TX_HASH', 'INDEX'],   -- Column(s) for merge deduplication
        partition_by='DATE',               -- Optional: partition column(s)
        database='ARTEMIS_ICEBERG_UNITY_CATALOG_US_WEST_2',  -- Target CLD
        schema='prod'                       -- Target schema in Unity Catalog
    )
}}
```

### incremental_unity_catalog_delete_insert (DELETE + INSERT strategy)

```sql
{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        incremental_key='DATE',            -- Column for delete cutoff
        partition_by='DATE',               -- Optional: partition column(s)
        database='ARTEMIS_ICEBERG_UNITY_CATALOG_US_WEST_2',
        schema='prod'
    )
}}
```

### Staging Configuration (Optional)

By default, tmp tables are created in `PC_DBT_DB.PROD`. Override if needed:

```sql
staging_database='PC_DBT_DB',  -- Default: 'PC_DBT_DB'
staging_schema='PROD',          -- Default: 'PROD'
```

### Partitioning

Use `partition_by` to create partitioned Iceberg tables:

```sql
-- Single column partition
partition_by='DATE'

-- Multiple columns or expressions
partition_by='DATE, SYMBOL'

-- With Iceberg partition transforms
partition_by='month(DATE), SYMBOL'
```

Note: Partitioning is only applied when creating new tables. Existing tables will not be re-partitioned on full refresh (TRUNCATE preserves table structure).

### Partitioned Writes

For optimal write performance to partitioned tables, order your data by the partition column(s) in your model's SELECT statement:

```sql
{{
    config(
        materialized='incremental_unity_catalog_delete_insert',
        partition_by='DATE',
        ...
    )
}}

select *
from SOURCE_TABLE
where "DATE" >= '2024-01-01'
{% if is_incremental_unity_catalog() %}
    and "DATE" >= '{{ var("backfill_date") }}'::date
{% endif %}
order by "DATE"  -- Order by partition column for efficient writes
```

This ensures data is written in partition order, minimizing the number of files created and improving query performance.

## Incremental Logic

Use `is_incremental_unity_catalog()` instead of `is_incremental()` in your models:

```sql
select *
from PC_DBT_DB.PROD.SOURCE_TABLE
where "DATE" >= '2024-01-01'
{% if is_incremental_unity_catalog() %}
    and "DATE" >= dateadd('day', -3, sysdate())
{% endif %}
```

## Backfill Date

For the delete+insert materialization, you can specify a custom backfill date:

```bash
# Via dbt var (recommended for ad-hoc backfills)
dbt run -s my_model --vars '{"backfill_date": "2024-01-01"}'
```

The model should reference this var:

```sql
{% set backfill_date = var('backfill_date', none) %}

select *
from SOURCE_TABLE
where "DATE" >= '2024-01-01'
{% if is_incremental_unity_catalog() %}
    and "DATE" >= (
        {% if backfill_date %}
            '{{ backfill_date }}'::date
        {% else %}
            -- Default: Sunday = 14 days back (self-heal), other days = 1 day back
            case
                when dayofweek(sysdate()) = 0
                then dateadd('day', -14, sysdate())
                else dateadd('day', -1, sysdate())
            end
        {% endif %}
    )
{% endif %}
```

## Full Refresh Behavior

When running with `--full-refresh`:
- **Table exists**: `TRUNCATE` then `INSERT` (preserves Delta Share setup)
- **Table doesn't exist**: `CREATE ICEBERG TABLE` then `INSERT`

This is important because tables in a Delta Share cannot be dropped/recreated.

## Type Conversions

Snowflake types are automatically converted to Iceberg-compatible types:

| Snowflake Type | Iceberg Type |
|---------------|--------------|
| TIMESTAMP_NTZ(9) | TIMESTAMP_NTZ(6) |
| TIMESTAMP_TZ(9) | TIMESTAMP_TZ(6) |
| TIMESTAMP_LTZ(9) | TIMESTAMP_LTZ(6) |
| NUMBER(38,0) | BIGINT |
| VARCHAR(n) | STRING |
| VARIANT | STRING |
| FLOAT | DOUBLE |

## Schema Naming

The `generate_schema_name` macro handles Unity Catalog databases specially:
- For databases containing "UNITY_CATALOG": uses `schema` config directly (e.g., `prod`)
- For other databases: uses standard dbt behavior with prefix (e.g., `PROD_schema`)

## Files

| File | Description |
|------|-------------|
| `macros/materializations/incremental_unity_catalog.sql` | MERGE-based materialization |
| `macros/materializations/incremental_unity_catalog_delete_insert.sql` | DELETE+INSERT materialization |
| `macros/utils/is_incremental_unity_catalog.sql` | Custom incremental check for CLD tables |
| `macros/utils/iceberg_type_utils.sql` | Snowflake to Iceberg type conversions |
| `macros/admin/generate_schema_name.sql` | Schema naming for Unity Catalog |
