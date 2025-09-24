# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

This is the Artemis DBT repository that transforms raw blockchain data (transactions, traces, and decoded event logs) into high-fidelity metrics for the Artemis analytics platform. The repository uses DBT (data-build-tool) with Snowflake SQL syntax to build modular SQL models that power the Artemis Terminal, Sheets, and Snowflake integrations.

## Common Development Commands

### Environment Setup
```bash
# Initial setup - installs dependencies and configures environment
source syncenv

# Clean development schema (removes personal dev objects)
make clean-dev-schema
```

### DBT Commands
```bash
# Compile DBT models
dbt compile

# Run tests
dbt test

# Build specific models and their dependencies
make build-models <model_name>
# Example: make build-models ez_uniswap_metrics

# Build only modified models compared to production
make build_dev_schema_target

# Compare your changes with production
make compare_dev_schema_target

# Grant permissions
make dbt-perms

# Generate schema files
make generate_schema
```

### Testing and Validation
```bash
# Run SQLFluff linting on changed files
./dbt_scripts/run_sqlfluff_on_changed_files.sh

# Add a new snapshot
python3 dbt_scripts/add_snapshot.py
```

## Architecture and Data Flow

### Data Model Structure
The repository follows the STAR schema model with these key table types:

1. **Staging Models** (`models/staging/`): Raw data ingestion from various sources (Flipside, Goldsky, QuickNode)
2. **Fact Tables** (`models/projects/<protocol>/core/fact_*.sql`): Protocol-specific business logic transformations
3. **EZ Metrics** (`models/projects/<protocol>/core/ez_*_metrics.sql`): Aggregated metrics that feed into downstream applications
4. **Dimensions** (`models/dimensions/`): Shared reference data across protocols

### Key Conventions

#### Model Configuration
All models use Snowflake warehouses specified in `dbt_project.yml`. Each protocol has a dedicated warehouse (e.g., `UNISWAP_SM`, `ETHEREUM`, `ARBITRUM`).

#### Incremental Model Pattern
```sql
{{
    config(
        materialized="incremental",
        snowflake_warehouse="<PROTOCOL_WAREHOUSE>",
        database="<protocol>",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date"
    )
}}
```

#### Required Columns for Fact Tables
- `date` [DATETIME]: The timestamp for the metric
- `chain` [STRING]: Blockchain network (must match `assets.csv`)
- `protocol` [STRING]: Protocol name (must match `databases.csv`)
- Metric-specific columns (e.g., `fees`, `tvl`, `trading_volume`)

### Adding New Protocols/Metrics

1. **Add Asset First**: Update `databases.csv` with the new protocol
2. **Create Fact Tables**: Add fact tables in `models/projects/<protocol>/core/fact_*.sql`
3. **Create EZ Metrics**: Aggregate fact tables in `models/projects/<protocol>/core/ez_<protocol>_metrics.sql`
4. **Test Changes**: View results in GitHub Actions CI ("Show Changed Models" step)

### Data Sources
- **Flipside**: Use `<chain>_flipside` prefix (e.g., `polygon_flipside.core.ez_token_transfers`)
- **Goldsky**: Raw blockchain data ingestion
- **QuickNode**: RPC-based data collection

## Important Notes

- Never use relative paths in DBT models - always use `{{ ref('model_name') }}` or `{{ source('source_name', 'table_name') }}`
- All timestamps should be in UTC timezone
- Follow existing naming conventions: `fact_` for fact tables, `ez_` for easy-to-use aggregated metrics, `dim_` for dimensions
- Use incremental models for large datasets to optimize performance
- Always specify a Snowflake warehouse in model configs
- PR CI will automatically compile and test your changes - check the "Show Changed Models" action for a preview of your query results