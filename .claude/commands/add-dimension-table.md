# Add Dimension Table

Create a new dimension table (ez_metrics_by_<dimension>) for an asset, including all required files across dbt and gokustats-back-end repositories.

## Required Context

**Repositories needed (all in same workspace):**
- Current directory (dbt repo) - dbt models, macros, iceberg
- `../gokustats-back-end` - Catalog adapters, metrics, models

**Source of Truth PRs:**
- dbt: https://github.com/Artemis-xyz/dbt/pull/1957
- gokustats: https://github.com/Artemis-xyz/gokustats-back-end/pull/4293

---

## Information Gathering

### Step 1: Collect Required Information

Ask the user for:

1. **Asset name** (e.g., `solana`, `maple`, `aerodrome`)
2. **Dimension type** (e.g., `CATEGORY`, `CHAIN`, `TOKEN`, `POOL`, `POOL_TYPE`)
3. **Metric name** (e.g., `REAL_PAYMENT_VOLUME`, `SPOT_VOLUME`, `TVL`)
4. **Metric details:**
   - Title (display name)
   - Description
   - Unit type (`CURRENCY`, `NOMINAL`, `PERCENTAGE`)
   - Aggregation type (`SUM`, `AVERAGE`, `MAX`, `MIN`)
   - Tags (e.g., `STABLECOINS`, `USAGE_DATA`, `FINANCIAL_METRICS`)

### Step 2: Verify Dimension Type Exists

Check if the dimension type exists in `../gokustats-back-end/artemis/core/models.py`:

```python
class DimensionTypes(models.TextChoices):
    TOTAL = "TOTAL"
    CHAIN = "CHAIN"
    TOKEN = "TOKEN"
    POOL = "POOL"
    CATEGORY = "CATEGORY"
    # ... etc
```

**If dimension type does NOT exist:**
- Add it to `DimensionTypes` enum in `models.py`
- Inform user that frontend changes may also be needed in `artemis-data-svc` and `artemis-dashboard-frontend`

### Step 3: Verify Metric Name Exists

Check if the metric name exists in `../gokustats-back-end/artemis/core/models.py`:

```python
class MetricNames(models.TextChoices):
    # Search for the metric name
```

**If metric name does NOT exist:**
- Add it to `MetricNames` enum in `models.py`
- Add metric definition to `../gokustats-back-end/artemis/catalog/metric.py`

### Step 4: Check for Fact Tables

Ask the user:
> "Do the fact tables for this dimension already exist in `models/staging/<asset>/`? If not, I'll help you create them."

**If fact tables need to be created:**
- Ask user for the SQL logic for each fact table
- Create files in `models/staging/<asset>/fact_<asset>_<description>.sql`
- Use incremental materialization pattern
- Ensure proper `{{ ref() }}` and `{{ source() }}` usage

**If fact tables exist:**
- Ask user for the fact table names to reference
- Verify they exist with `{{ ref('fact_table_name') }}`

---

## File Creation Workflow

### Phase 1: dbt Files

#### 1.1 Create EZ Metrics Model

**Location:** `models/projects/<asset>/core/ez_<asset>_metrics_by_<dimension>.sql`

**First check if file exists - if so, ERROR and stop.**

**Template:**
```sql
{{
    config(
        materialized="incremental",
        unique_key=["date", "<dimension>"],
        snowflake_warehouse="<ASSET_UPPER>",
        database="<asset>",
        schema="core",
        alias="ez_metrics_by_<dimension>",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", modules.datetime.date.today() - modules.datetime.timedelta(days=3)) %}

with <cte_name> as (
    select date, <dimension>, sum(<metric_column>) as <metric_name>
    from {{ ref('<fact_table>') }}
    group by 1, 2
),

-- Add more CTEs as needed for each fact table

all_data as (
    select * from <cte_name>
    union all
    -- Add more CTEs
),

date_spine as (
    {{ custom_date_spine(ctes_list=['all_data'], column_name='<dimension>') }}
)

select
    date_spine.date,
    date_spine.<dimension>,
    coalesce(<cte_name>.<metric_name>, 0) as <metric_name>,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join <cte_name> using (date, <dimension>)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
```

#### 1.2 Create Iceberg Model

**Location:** `iceberg/models/ez_metrics/<asset>/ez_<asset>_metrics_by_<dimension>_iceberg.sql`

**Template:**
```sql
{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="<ASSET_UPPER>",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="EZ_METRICS_BY_<DIMENSION_UPPER>",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'date, <dimension>'
        }) }}"
    )
}}

SELECT
    * EXCLUDE(DATE),
    DATE::TIMESTAMP_NTZ(6) AS DATE
FROM <asset>.prod_core.ez_metrics_by_<dimension>
```

---

### Phase 2: gokustats-back-end Files

#### 2.1 Update MetricNames Enum (if new metric)

**Location:** `../gokustats-back-end/artemis/core/models.py`

Add to `MetricNames` class:
```python
<METRIC_NAME> = "<METRIC_NAME>"
```

#### 2.2 Update DimensionTypes Enum (if new dimension)

**Location:** `../gokustats-back-end/artemis/core/models.py`

Add to `DimensionTypes` class:
```python
<DIMENSION_TYPE> = "<DIMENSION_TYPE>"
```

#### 2.3 Add Metric Definition

**Location:** `../gokustats-back-end/artemis/catalog/metric.py`

Add new Metric entry:
```python
Metric(
    MetricNames.<METRIC_NAME>,
    "<description>",
    MetricType.PERIOD_OF_TIME,
    Granularity.DAY,
    DimensionTypes.<DIMENSION_TYPE>,
    title="<Title>",
    aggregation_type=models.MetricAggregationTypes.<AGGREGATION>,
    unit=models.UnitTypes.<UNIT>,
    tags=[MetricTag.<TAG>],
),
```

#### 2.4 Update Asset Adapter

**Location:** `../gokustats-back-end/artemis/catalog/adapters/<asset>.py`

Add to `register_metrics()`:
```python
(
    find_metric(
        MetricNames.<METRIC_NAME>,
        Granularity.DAY,
        DimensionTypes.<DIMENSION_TYPE>,
    ),
    self.return_none,
),
```

If `return_none` method doesn't exist, add it:
```python
def return_none(self, **kwargs):
    return None
```

---

## Build and Validation Workflow

### Phase 3: Build dbt Models

#### 3.1 Build Main EZ Model

```bash
cd <dbt_directory>
source syncenv <<< "n"
dbt build -s ez_<asset>_metrics_by_<dimension> --target dev --full-refresh
```

#### 3.2 Build Iceberg Model

```bash
cd <dbt_directory>/iceberg
dbt build -s ez_<asset>_metrics_by_<dimension>_iceberg --profiles-dir ../
```

### Phase 4: Generate Schema

```bash
cd <dbt_directory>
echo "<asset>" | python3 dbt_scripts/generate_schema.py
```

### Phase 5: Run Django Migrations

```bash
cd ../gokustats-back-end
python manage.py makemigrations --name alter_catalogmetrics_name
```

---

## Checklist Summary

### dbt Files
- [ ] `models/staging/<asset>/fact_*.sql` (if needed)
- [ ] `models/projects/<asset>/core/ez_<asset>_metrics_by_<dimension>.sql`
- [ ] `iceberg/models/ez_metrics/<asset>/ez_<asset>_metrics_by_<dimension>_iceberg.sql`

### gokustats-back-end Files
- [ ] `artemis/core/models.py` - MetricNames enum (if new metric)
- [ ] `artemis/core/models.py` - DimensionTypes enum (if new dimension)
- [ ] `artemis/catalog/metric.py` - Metric definition
- [ ] `artemis/catalog/adapters/<asset>.py` - Register metric

### Build Steps
- [ ] `dbt build` - Main EZ model
- [ ] `dbt build` - Iceberg model (from iceberg/ directory)
- [ ] `echo "<asset>" | python3 dbt_scripts/generate_schema.py` - Schema tests
- [ ] `python manage.py makemigrations` - Database migration

---

## Example Invocation

```
/add-dimension-table

I want to add a new dimension table for tracking payment volumes by category on Solana.
```

The agent will then:
1. Ask for asset name, dimension type, metric details
2. Check if dimension/metric exist
3. Create all required files
4. Build the models
5. Generate schema
6. Run migrations
