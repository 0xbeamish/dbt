# DBT Code Review

Comprehensive review of DBT model changes with data lineage analysis, pattern validation, and quality checks. Use this before submitting PRs or when reviewing others' code.

## Prerequisites

Before using this command, ensure:
- You have access to the dbt worktree/repo
- `source syncenv` has been run in the appropriate directory (legacy: `~/dbt/`, nextgen: `~/dbt/nextgen_dbt/`)
- For EXPLAIN analysis: `/snowflake-query` skill is available (managed via claudefather repo if missing)

## Usage

```
/dbt-review [model_name or path]
```

**Examples:**
```
/dbt-review fact_ethereum_stablecoin_transfers
/dbt-review models/staging/compound/
/dbt-review    # Reviews all changed files in current branch
```

---

## Review Philosophy

**The reviewer's job is to ensure:**
1. **Correctness** - Does the logic produce accurate data?
2. **Consistency** - Does it follow existing patterns?
3. **Performance** - Will it scale with production data?
4. **Maintainability** - Can another engineer understand and modify it?
5. **Safety** - Are there risks of data corruption or production incidents?

---

## Phase 1: Scope Identification

### Step 1.1: Identify Files to Review

**If model name provided:**
Use the Glob tool with pattern `**/*<model_name>*.sql` to find the model file.

**If path provided:**
Use the Glob tool with pattern `<path>/**/*.sql` to list all SQL files.

**If no argument (review current branch changes):**
```bash
# Get changed files vs main
git diff --name-only main...HEAD -- "*.sql" | grep -E "^(models|nextgen_dbt/models)/"
```

### Step 1.2: Categorize by Model Type

| Type | Pattern | Review Focus |
|------|---------|--------------|
| **Fact tables** | `fact_*.sql` | Incremental logic, deduplication, grain |
| **EZ metrics** | `ez_*.sql` | Aggregation logic, date spine, metric definitions |
| **Dimension tables** | `dim_*.sql` | SCD handling, uniqueness, foreign keys |
| **Staging** | `stg_*.sql` | Source fidelity, type casting, renaming |
| **Nextgen RAW** | `raw_*.sql` | NO transformations, type casting only |
| **Nextgen Bronze** | `bronze_*.sql` | ALL transformations, address normalization |
| **Nextgen Silver** | `silver_*.sql` | Enrichment, UNIONs, joins |
| **Nextgen Gold** | `gold_*.sql` | Business flags, thin views |

---

## Phase 2: Data Lineage Analysis

### Step 2.1: Map Upstream Dependencies

**For each model, extract all refs and sources:**

Use the Grep tool on the model file:
- Pattern for refs: `ref\(['"][^'"]+['"]\)`
- Pattern for sources: `source\(['"][^'"]+['"],\s*['"][^'"]+['"]\)`

### Step 2.2: Map Downstream Dependents

Use the Grep tool to search for models that ref() this model:
- Pattern: `ref\(['"]<model_name>['"]\)`
- Path: `models/` and `nextgen_dbt/models/`
- Output mode: `files_with_matches`

### Step 2.3: Visualize Data Flow

**Instructions for generating lineage diagram:**

1. Parse the refs/sources extracted in Step 2.1 → these are **upstream** dependencies
2. Parse the grep results from Step 2.2 → these are **downstream** dependents
3. Render an ASCII diagram connecting upstream → model → downstream

**Template:**
```
UPSTREAM                          MODEL                           DOWNSTREAM
────────                          ─────                           ──────────
<source_1> ──────┐
                 ├──▶ [<model_name>] ──┬──▶ <downstream_1>
<source_2> ──────┘                     │
                                       ├──▶ <downstream_2>
<ref_model_1> ─────────────────────────┘
                                       └──▶ <downstream_3>
```

**Example output:**
```
UPSTREAM                                    MODEL                              DOWNSTREAM
────────                                    ─────                              ──────────
ethereum_flipside.core.fact_transfers ──┐
                                        ├──▶ [fact_ethereum_stablecoin_transfers] ──┬──▶ ez_stablecoin_metrics
dim_contracts ──────────────────────────┘                                           │
                                                                                    └──▶ agg_daily_stablecoin_breakdown
```

### Step 2.4: Impact Assessment

**For each downstream model:**
- Will this change affect downstream output?
- Are there downstream models that need schema updates?
- Should downstream models be rebuilt?

**Critical downstream patterns to flag:**
- `ez_*` metrics consumed by frontend
- `fact_*` tables consumed by Dagster jobs
- Models used in UNION ALL chains (schema changes break everything)

---

## Phase 3: Model Structure Review

### Step 3.1: Config Block Validation

**Required config elements:**

| Element | Required For | Valid Values |
|---------|--------------|--------------|
| `materialized` | All models | `incremental`, `table`, `view`, `ephemeral` |
| `unique_key` | Incremental | String (single) or Array (composite) |
| `incremental_strategy` | Incremental | `delete+insert`, `merge`, `append` |
| `snowflake_warehouse` | All models | Valid warehouse name |
| `cluster_by` | Large tables | Array of columns |
| `database` | Nextgen | Database name |
| `schema` | Nextgen | Schema name |

**Validation checks:**

```sql
-- Check: Does unique_key format match table type?
-- blocks: "block_number" (string)
-- transactions: "transaction_hash" (string)
-- events: ["transaction_hash", "event_index"] (array)
-- traces: ["transaction_hash", "trace_index"] (array)
```

### Step 3.2: Incremental Logic Review

**For incremental models, verify:**

1. **Lookback window exists:**
   ```sql
   {% set lookback_days = 3 %}  -- or configurable
   ```

2. **Incremental filter is correct:**
   ```sql
   -- Preferred: Use jinja set to compute max_timestamp once (more efficient)
   {% if is_incremental() %}
       {% set max_ts_query %}
           select max(block_timestamp) - interval '{{ lookback_days }} days' from {{ this }}
       {% endset %}
       {% set max_ts = run_query(max_ts_query).columns[0][0] %}
       and block_timestamp >= '{{ max_ts }}'
   {% endif %}

   -- Alternative: Inline subquery (less efficient but simpler)
   {% if is_incremental() %}
       and block_timestamp >= (select max(block_timestamp) from {{ this }}) - interval '{{ lookback_days }} days'
   {% endif %}
   ```

3. **Deduplication handles late-arriving data:**
   ```sql
   qualify row_number() over (partition by <unique_key> order by <timestamp> desc) = 1
   ```

**Common incremental anti-patterns to flag:**

| Anti-Pattern | Problem | Fix |
|--------------|---------|-----|
| No lookback | Data gaps on delayed sources | Add `lookback_days` variable |
| Subquery without filter | Full table scan on incremental | Apply incremental filter to subqueries |
| Missing `{{ this }}` reference | Breaks incremental detection | Use `{{ this }}` in incremental block |
| `delete+insert` with composite key | May cause duplicates | Use `merge` for composite keys |

### Step 3.3: CTE Structure Review

**Good CTE patterns:**
```sql
with
-- 1. Source data extraction
source_data as (
    select ... from {{ ref('upstream') }}
),

-- 2. Filtering/transformation
filtered_data as (
    select ... from source_data
    where ...
),

-- 3. Aggregation (if needed)
aggregated as (
    select ... from filtered_data
    group by ...
),

-- 4. Final select
final as (
    select * from aggregated
)

select * from final
```

**Review checklist:**
- [ ] CTEs have descriptive names (not `cte1`, `temp`, `data`)
- [ ] Each CTE has a single responsibility
- [ ] No circular dependencies
- [ ] Comments explain complex logic

---

## Phase 4: Data Quality Checks

### Step 4.1: Address Handling (EVM Models)

**All addresses MUST be lowercase.**

Use the Grep tool on the model file:
- Pattern: `(from_address|to_address|contract_address|address)`
- Check if matches are wrapped in `LOWER()` or `lower()`

Read the file and verify each address column is normalized:
```sql
-- CORRECT
lower(from_address) as from_address

-- INCORRECT (flag as CRITICAL)
from_address  -- No normalization
```

**If any address columns are NOT lowercased, flag as CRITICAL.**

### Step 4.2: Type Safety

**Common type issues to check:**

| Column Type | Expected Cast | Common Mistake |
|-------------|---------------|----------------|
| `block_number` | `::number(38,0)` | No cast (string) |
| `gas_price` | `::number(38,0)` | Gwei vs Wei confusion |
| `value/amount` | `::number(38,18)` or `::float` | Decimal precision loss |
| `timestamp` | `::timestamp_ntz(9)` | Timezone confusion |
| `hash` | `::varchar` | No cast |

**For UNION ALL compatibility (nextgen), check type alignment:**
```sql
-- This must succeed without errors
SELECT * FROM gold_ethereum_transactions
UNION ALL
SELECT * FROM gold_<chain>_transactions
LIMIT 0;
```

### Step 4.3: NULL Handling

**Check for proper NULL handling:**

```sql
-- Coalesce for optional fields
coalesce(<column>, 0) as <column>
coalesce(<column>, '') as <column>

-- NULLIF for empty strings
nullif(trim(<column>), '') as <column>

-- Conditional NULLs
case when <condition> then <value> else null end
```

**Flag unhandled NULLs in:**
- Aggregation columns (SUM of NULL = NULL, not 0)
- Join keys (NULL != NULL breaks joins)
- Primary key columns (should never be NULL)

### Step 4.4: Date/Time Handling

**All timestamps should be UTC:**

```sql
-- Correct: Explicit UTC conversion (Dune sources)
CONVERT_TIMEZONE('America/Los_Angeles', 'UTC', block_time)::timestamp_ntz

-- Correct: Already UTC (Flipside sources)
block_timestamp::timestamp_ntz(9)
```

**Block date derivation:**
```sql
block_timestamp::date as block_date  -- Standard pattern
```

---

## Phase 5: Performance Review

### Step 5.1: Query Complexity

**Flag expensive patterns:**

| Pattern | Problem | Solution |
|---------|---------|----------|
| `SELECT *` | Reads all columns | Select only needed columns |
| `DISTINCT` without reason | Masks data quality issues | Fix duplicates at source |
| Multiple `GROUP BY` levels | Nested aggregations are slow | Flatten or use window functions |
| Correlated subqueries | N+1 query pattern | Use CTEs or window functions |
| `CROSS JOIN` without filter | Cartesian explosion | Add join conditions |

### Step 5.2: Warehouse Sizing

**Check warehouse matches workload:**

| Workload | Recommended Warehouse |
|----------|----------------------|
| Small incremental (<1M rows) | `*_SMALL` |
| Medium incremental (1-100M rows) | `*_MEDIUM` or `*_LARGE` |
| Large full refresh (>100M rows) | `*_XL` or `*_XXL` |
| Historical backfill | `*_XXL` with dynamic sizing |

**Dynamic warehouse pattern:**
```sql
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_<CHAIN>_SMALL', 'NEXTGEN_<CHAIN>_XL')],
```

> The `dynamic_warehouse_prehook` macro is defined in `nextgen_dbt/macros/dynamic_warehouse.sql`. It scales warehouse size based on whether it's a full refresh or incremental run.

### Step 5.3: Clustering

**For large fact tables, verify clustering:**

```sql
cluster_by=["block_date"]  -- Most common
cluster_by=["date", "chain"]  -- Multi-chain tables
cluster_by=["block_timestamp::date"]  -- Expression clustering
```

---

## Phase 6: Schema.yml Review

### Step 6.1: File Existence

**Every model directory should have schema.yml.**

Use the Glob tool to check for missing schema.yml files:

1. **Find all directories with SQL models:**
   - Glob pattern: `models/staging/**/*.sql`
   - Extract unique parent directories

2. **Check each directory for schema.yml:**
   - Glob pattern: `models/staging/**/schema.yml`
   - Compare lists to find gaps

**Manual verification:**
```bash
# List directories with models but no schema.yml
find models/staging -name "*.sql" -type f -exec dirname {} \; | sort -u | while read dir; do
    [ ! -f "$dir/schema.yml" ] && echo "MISSING: $dir/schema.yml"
done
```

### Step 6.2: Model Documentation

**Required elements in schema.yml:**

```yaml
models:
  - name: fact_<model>
    description: |  # REQUIRED: Multi-line description
      Brief summary of what this model contains.

      **Grain:** One row per <entity>
      **Source:** {{ ref('upstream_model') }}
      **Update frequency:** Daily incremental

    columns:
      - name: <primary_key>
        description: "Unique identifier for..."
        tests:
          - unique
          - not_null
```

### Step 6.3: Test Coverage

**Minimum tests required:**

| Column Type | Required Tests |
|-------------|----------------|
| Primary key | `unique`, `not_null` |
| Foreign key | `relationships` (to parent table) |
| Date columns | `not_null` |
| Amount columns | `not_null` (or document why nullable) |

**For nextgen models, additional tests:**
```yaml
tests:
  - dbt_utils.equal_rowcount:
      compare_model: ref('bronze_<chain>_<type>')
  - timestamp_range_match:
      compare_model: ref('bronze_<chain>_<type>')
      timestamp_column: block_timestamp
```

---

## Phase 7: Pattern Consistency

### Step 7.1: Naming Conventions

**Check naming follows conventions:**

| Pattern | Convention | Example |
|---------|------------|---------|
| Fact tables | `fact_<chain/protocol>_<entity>` | `fact_ethereum_stablecoin_transfers` |
| EZ metrics | `ez_<protocol>_metrics[_by_<dim>]` | `ez_maple_metrics_by_pool` |
| Dimensions | `dim_<entity>` | `dim_contracts` |
| Staging | `stg_<source>_<table>` | `stg_flipside_transactions` |
| Nextgen | `<layer>_<chain>_<type>` | `bronze_ethereum_transactions` |

### Step 7.2: Cross-Reference Similar Models

**Find similar models for pattern comparison:**

Use the Glob tool:
- Pattern for similar names: `models/**/*<pattern>*.sql`
- Pattern for same directory: Use the parent directory of the model file

**Compare patterns:**
- Config blocks match?
- CTE structure similar?
- Column naming consistent?
- Same grain (one row per X)?

### Step 7.3: Nextgen Layer Rules

**RAW Layer (must NOT transform):**

Validate programmatically using Grep tool on the model file:
- Pattern `lower\(` or `LOWER\(` → should return NO matches
- Pattern `case\s+when` → should return NO matches
- Pattern `join\s+` (excluding comments) → should return NO matches

Checklist:
- [ ] No `LOWER()` calls
- [ ] No computed columns (except type casting)
- [ ] No joins
- [ ] No aggregations
- [ ] Source columns extracted AS-IS

**Bronze Layer (must transform):**

Validate programmatically:
- Pattern `lower\(.*address` → should match for all address columns
- Pattern `block_date` → should exist as derived column
- Pattern `source_row_hash` → should exist if mutable fields present

Checklist:
- [ ] All addresses normalized with `LOWER()`
- [ ] `block_date` derived from `block_timestamp`
- [ ] `source_row_hash` computed for mutable fields
- [ ] Cross join to `gold_chains_metadata` for chain context
- [ ] Gas prices converted (Gwei → Wei for Flipside)

**Silver Layer:**
- [ ] Minimal transformations
- [ ] Enrichment joins if needed
- [ ] UNION for tack-in data (genesis transactions)

**Gold Layer:**
- [ ] Thin SELECT from Silver/Bronze
- [ ] Business logic flags added
- [ ] `materialized="view"` (usually)

---

## Phase 8: Risk Assessment

### Step 8.1: Breaking Changes

**High-risk changes that need extra scrutiny:**

| Change | Risk | Mitigation |
|--------|------|------------|
| Column removal | Breaks downstream | Check all downstream refs first |
| Column rename | Breaks downstream | Add alias, deprecate old name |
| Type change | May cause data loss | Verify compatibility |
| Unique key change | May cause duplicates | Full refresh required |
| Incremental strategy change | May cause data loss | Full refresh required |

### Step 8.2: Data Correctness Risks

**Flag these patterns for extra review:**

1. **Implicit type coercion:**
   ```sql
   -- RISKY: Implicit cast may lose precision
   amount / 1e18

   -- SAFER: Explicit cast
   (amount::float / 1e18)::float
   ```

2. **Division by zero:**
   ```sql
   -- RISKY
   amount / total

   -- SAFER
   amount / nullif(total, 0)
   ```

3. **Late-arriving data:**
   ```sql
   -- RISKY: No lookback
   where date >= (select max(date) from {{ this }})

   -- SAFER: With lookback
   where date >= (select max(date) from {{ this }}) - interval '3 days'
   ```

### Step 8.3: Production Safety

**NEVER approve if (per CLAUDE.md Critical Rules):**
- [ ] `--target prod` in any command - Only recommend for manual user execution
- [ ] DROP/CREATE DDL statements - These should only be performed by dbt or manually by user
- [ ] Manual DELETE statements - Never execute DELETE on production
- [ ] Warehouse set to production values without dynamic hook

---

## Phase 9: Query Plan Verification (EXPLAIN)

**After passing all structural checks, verify the query will perform well before running.**

This phase uses Snowflake's [EXPLAIN](https://docs.snowflake.com/en/sql-reference/sql/explain) to analyze the execution plan WITHOUT actually running the query.

### Step 9.1: Compile the Model

```bash
cd ~/dbt && source syncenv  # Answer 'n' when prompted to preserve dev schema

# Compile the model to get the actual SQL
dbt compile -s <model_name>

# The compiled SQL is at:
# target/compiled/<project>/models/.../<model_name>.sql
```

### Step 9.2: Run EXPLAIN

**Option 1: Using /snowflake-query skill (recommended)**

Save compiled SQL with EXPLAIN prefix to a temp file, then run:
```bash
# Create temp file with EXPLAIN prefix
echo "EXPLAIN USING TABULAR" > /tmp/explain_query.sql
cat target/compiled/<project>/models/.../<model_name>.sql >> /tmp/explain_query.sql

# Run via /snowflake-query (managed via claudefather repo if missing)
/snowflake-query "$(cat /tmp/explain_query.sql)"
```

**Option 2: Manual in Snowflake worksheet**

For complex queries, copy the compiled SQL to Snowflake worksheet and prepend:
```sql
EXPLAIN USING TABULAR
<paste_compiled_sql_here>;

-- For detailed analysis, use JSON
EXPLAIN USING JSON
<paste_compiled_sql_here>;
```

**Option 3: Using dbt_scripts/artemis.py**
```bash
# Compile and wrap with EXPLAIN
cd ~/dbt && source syncenv
python3 dbt_scripts/artemis.py --sql "EXPLAIN USING TABULAR $(cat target/compiled/<project>/models/.../<model_name>.sql)"
```

### Step 9.3: Analyze the Execution Plan

**Key metrics to evaluate:**

| Metric | ✅ Good | ⚠️ Warning | ❌ Critical |
|--------|---------|------------|-------------|
| **Partitions scanned** | <10% of total | 10-50% | >50% (full scan) |
| **Bytes scanned** | <1GB (incremental) | 1-100GB | >100GB |
| **Join type** | Hash join | Nested loop (small tables) | Cartesian product |
| **Spilling** | None | To local disk | To remote disk |

**Red flags to watch for:**

| EXPLAIN Output | Problem | Solution |
|----------------|---------|----------|
| `TableScan` with high partition ratio | Full table scan | Add date filters, improve clustering |
| `CartesianJoin` | Row explosion (M×N) | Add proper join conditions |
| `SortWithLimit` on large input | Sorting entire dataset | Filter before sorting |
| `Aggregate` without filter pushdown | Aggregating too much | Move filters earlier in CTEs |
| High `partitionsTotal` vs `partitionsAssigned` | Poor partition pruning | Add clustering key filters |

### Step 9.4: Check Source Table Sizes

```sql
-- Understand the data volume you're working with
SELECT
    table_name,
    row_count,
    bytes / (1024*1024*1024) as size_gb,
    clustering_key
FROM information_schema.tables
WHERE table_schema = 'PROD'
AND table_name IN ('<SOURCE_TABLE_1>', '<SOURCE_TABLE_2>')
ORDER BY bytes DESC;
```

### Step 9.5: Verify Partition Pruning

```sql
-- Check how many partitions will actually be scanned
EXPLAIN USING TABULAR
SELECT * FROM <source_table>
WHERE block_timestamp >= CURRENT_DATE - 7;

-- Look for: partitionsAssigned << partitionsTotal
-- Good: partitionsAssigned=50, partitionsTotal=5000 (1% scanned)
-- Bad: partitionsAssigned=4500, partitionsTotal=5000 (90% scanned)
```

### Step 9.6: When EXPLAIN is MANDATORY

| Scenario | Requirement |
|----------|-------------|
| **Full refresh** | ✅ MUST run EXPLAIN first |
| **Backfill >30 days** | ✅ MUST run EXPLAIN first |
| **New model (first prod run)** | ✅ MUST run EXPLAIN first |
| **Changed JOIN logic** | ✅ MUST run EXPLAIN to verify |
| **Model touches >1B source rows** | ✅ MUST run EXPLAIN first |
| **Incremental run (<7 days)** | Optional but recommended |

### Step 9.7: Document EXPLAIN Results in PR

**For any full refresh or backfill, include in PR description:**

```markdown
## EXPLAIN Analysis

**Source tables:**
| Table | Rows | Size |
|-------|------|------|
| fact_ethereum_transactions | 2.1B | 450GB |

**Partition pruning:**
- partitionsAssigned: 150
- partitionsTotal: 12,000
- Scan ratio: 1.25% ✅

**Estimated cost:** Low/Medium/High

**Warehouse recommendation:** ANALYTICS_XL for full refresh
```

---

## Phase 10: Generate Review Report

### Report Template

```markdown
## DBT Code Review: <model_name>

**Reviewer:** Claude Code
**Date:** <date>
**Status:** ✅ APPROVED / ⚠️ NEEDS CHANGES / ❌ BLOCKED

---

### Summary
<1-2 sentence summary of what the model does and the changes being reviewed>

### Data Lineage
```
<ASCII diagram of upstream/downstream>
```

### Findings

#### Critical (Must Fix)
- [ ] <Issue description> (Line X)

#### High Priority (Should Fix)
- [ ] <Issue description> (Line X)

#### Medium Priority (Consider Fixing)
- [ ] <Issue description> (Line X)

#### Suggestions (Optional)
- [ ] <Suggestion>

### Test Coverage
| Column | Tests | Status |
|--------|-------|--------|
| <pk> | unique, not_null | ✅/❌ |

### Performance Notes
- Warehouse: <size>
- Estimated incremental cost: <low/medium/high>
- Clustering: <yes/no>

### EXPLAIN Analysis (for full refresh/backfill)
| Metric | Value |
|--------|-------|
| Source table size | X GB |
| Partitions scanned | X / Y (Z%) |
| Join type | Hash / Nested / Cartesian |
| Spilling risk | None / Low / High |

**Recommendation:** Safe to run / Needs optimization / Block until fixed

### Pre-Merge Verification Required
```bash
# Build and verify in dev
dbt build -s <model_name> --target dev

# Verify row counts
/snowflake-query "SELECT COUNT(*) FROM PC_DBT_DB.DEV.DEV_<USER>.<MODEL>"

# Compare with prod (if exists)
/snowflake-query "
SELECT 'dev' as env, COUNT(*) FROM PC_DBT_DB.DEV.DEV_<USER>.<MODEL>
UNION ALL
SELECT 'prod' as env, COUNT(*) FROM PC_DBT_DB.PROD.<MODEL>
"
```

### Post-Merge Commands
```bash
# After merge, run:
dbt build -s <model_name> --target prod [--full-refresh]
```
```

---

## Quick Reference: Common Review Flags

### CRITICAL (Block PR)
- Missing address normalization (LOWER)
- No incremental filter on large tables
- Breaking downstream schema changes
- Production warehouse without dynamic hook
- DROP/DELETE statements
- **EXPLAIN shows Cartesian join**
- **EXPLAIN shows >50% partition scan on full refresh**

### HIGH (Require Changes)
- Missing unique_key tests
- Missing lookback window
- Unfiltered subqueries in incremental
- Type mismatches for UNION compatibility
- **No EXPLAIN provided for full refresh/backfill PR**
- **EXPLAIN shows spilling to remote disk**

### MEDIUM (Request Changes)
- Missing documentation
- Inconsistent naming
- Suboptimal clustering
- Missing NULL handling

### LOW (Suggestions)
- CTE naming improvements
- Comment additions
- Performance micro-optimizations

---

## Example Invocation

```
/dbt-review fact_compound_v3_lending_optimism
```

The agent will:
1. Find the model file
2. Map upstream/downstream dependencies
3. Analyze model structure and patterns
4. Check data quality patterns
5. Review schema.yml
6. Assess performance characteristics
7. **Run EXPLAIN** to verify query plan (for full refresh/backfill)
8. Generate a comprehensive review report

---

## Integration with PR Workflow

After completing review:

1. **If reviewing your own code:**
   - Address all Critical/High issues before PR
   - Document any intentional deviations from patterns
   - Include verification evidence in PR description

2. **If reviewing others' code:**
   - Comment on PR with review findings
   - Request changes for Critical/High issues
   - Suggest improvements for Medium/Low issues

3. **PR checklist items to verify:**
   - [ ] `dbt build -s <model>` succeeds
   - [ ] Row counts verified
   - [ ] Schema.yml updated if columns changed
   - [ ] Downstream models checked for compatibility
