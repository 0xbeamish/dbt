# Snowflake Query

Execute ad-hoc Snowflake queries with proper formatting and query discipline.

## Usage

```
/sf-query <sql_query_or_description>
```

**Examples:**
```
/sf-query SELECT * FROM PC_DBT_DB.PROD.fact_ethereum_stablecoin_transfers LIMIT 10
/sf-query show me the latest data in fact_compound_v3_lending
/sf-query count rows by chain in all_chains_gas_dau_txns_by_contract_v2
```

---

## Query Execution

### Step 1: Parse the Request

**If raw SQL provided:**
- Validate the query has appropriate LIMIT clause
- Add LIMIT if missing (default: 100 for SELECT *, 1000 for aggregations)

**If natural language description:**
- Identify the target table(s)
- Construct appropriate SQL query
- Always include LIMIT clause

### Step 2: Validate Query Safety

**MUST include LIMIT for:**
- `SELECT *` queries
- Non-aggregated queries on fact tables
- Any query that could return unbounded rows

**Exceptions (LIMIT optional):**
- Aggregations with `GROUP BY` and constrained date range
- `COUNT(*)` queries
- `INFORMATION_SCHEMA` queries

**NEVER execute:**
- DROP, DELETE, TRUNCATE, CREATE statements
- Queries without schema qualification (must use `DATABASE.SCHEMA.TABLE`)

### Step 3: Execute Query

Use the `sf-query` bash function:

```bash
sf-query "<SQL_QUERY>"
```

**Parameters:**
- Default warehouse: `ANALYTICS_XL`
- Default database: `PC_DBT_DB`

**For custom warehouse/database:**
```bash
sf-query "<SQL_QUERY>" <WAREHOUSE> <DATABASE>
```

### Step 4: Format Results

Present results in a clear, readable format:
- Use markdown tables for small result sets (<20 rows)
- Summarize large result sets with key statistics
- Highlight NULL values and data quality issues

---

## Common Query Patterns

### Check table freshness
```sql
SELECT
    MAX(date) as latest_date,
    MIN(date) as earliest_date,
    COUNT(*) as total_rows
FROM PC_DBT_DB.PROD.<TABLE_NAME>
LIMIT 1;
```

### Check data by chain
```sql
SELECT
    chain,
    COUNT(*) as row_count,
    MAX(date) as latest_date
FROM PC_DBT_DB.PROD.<TABLE_NAME>
GROUP BY chain
ORDER BY row_count DESC
LIMIT 50;
```

### Sample recent data
```sql
SELECT *
FROM PC_DBT_DB.PROD.<TABLE_NAME>
WHERE date >= CURRENT_DATE - 7
ORDER BY date DESC
LIMIT 100;
```

### Check for NULLs
```sql
SELECT
    COUNT(*) as total,
    COUNT(<COLUMN>) as non_null,
    COUNT(*) - COUNT(<COLUMN>) as null_count,
    ROUND(100.0 * (COUNT(*) - COUNT(<COLUMN>)) / COUNT(*), 2) as null_pct
FROM PC_DBT_DB.PROD.<TABLE_NAME>
LIMIT 1;
```

### Compare dev vs prod
```sql
SELECT 'dev' as env, COUNT(*) as rows FROM PC_DBT_DB.DEV.DEV_<USER>.<MODEL>
UNION ALL
SELECT 'prod' as env, COUNT(*) as rows FROM PC_DBT_DB.PROD.<MODEL>
LIMIT 10;
```

### Table metadata
```sql
SELECT
    table_name,
    row_count,
    bytes / (1024*1024*1024) as size_gb,
    created,
    last_altered
FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD'
AND table_name ILIKE '%<PATTERN>%'
ORDER BY row_count DESC
LIMIT 20;
```

### Column info
```sql
SELECT
    column_name,
    data_type,
    is_nullable
FROM PC_DBT_DB.INFORMATION_SCHEMA.COLUMNS
WHERE table_schema = 'PROD'
AND table_name = '<TABLE_NAME>'
ORDER BY ordinal_position
LIMIT 100;
```

---

## Query Discipline Rules

Per CLAUDE.md, all queries must follow these rules:

| Purpose | LIMIT |
|---------|-------|
| Quick sanity check | 10 |
| Pattern exploration | 100 |
| Sample analysis | 1,000 |
| Full export (rare) | User must explicitly request |

**Always use full FQN:** `PC_DBT_DB.PROD.<TABLE>` or `PC_DBT_DB.DEV.DEV_<USER>.<TABLE>`

---

## Troubleshooting

### "User is empty" error
- Ensure `gokustats-back-end/.env.local` has Snowflake credentials set

### Query timeout
- Add date filters to reduce scan
- Use smaller warehouse for simple queries
- Check if table is clustered and filter by cluster key

### Large result set
- Add or reduce LIMIT
- Use aggregations instead of raw SELECT
- Filter by date range

---

## See Also

- [SNOWFLAKE_QUERY_GUIDE.md](../../SNOWFLAKE_QUERY_GUIDE.md) - Full sf-query documentation
- [dbt/CLAUDE.md](../../CLAUDE.md) - Query discipline rules
