# dbt Documentation Best Practices

## Overview

dbt provides multiple ways to document your models, each with different strengths. This document outlines best practices and compares approaches.

---

## Documentation Methods in dbt

### 1. **Schema.yml Files** (Recommended for Model/Column Documentation)
**Best for**: Model-level descriptions, column descriptions, tests, metadata

**Structure**:
```yaml
version: 2

models:
  - name: dim_daily_chain_token_prices
    description: |
      Daily token pricing by chain and contract address.
      Final pricing table keyed by (date, chain, contract_address) for downstream joins.
      Used by processed layer for token and native transfer pricing.
    columns:
      - name: date
        description: "Date of the price observation"
      - name: chain
        description: "Blockchain network (e.g., ethereum, bsc, polygon)"
      - name: contract_address
        description: "Token contract address (lowercased)"
      - name: price
        description: "Token price in USD"
      - name: decimals
        description: "Token decimals (e.g., 18 for ERC-20, 9 for Solana)"
      - name: symbol
        description: "Token symbol (e.g., USDC, WETH)"
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - date
            - chain
            - contract_address
```

**Advantages**:
- ✅ **Appears in dbt docs site** (`dbt docs generate` / `dbt docs serve`)
- ✅ **Lineage visualization** - Shows relationships between models
- ✅ **Column-level documentation** - Each column can have its own description
- ✅ **Test definitions** - Can define tests alongside documentation
- ✅ **Version control friendly** - YAML is easy to review in PRs
- ✅ **Searchable** - dbt docs site has search functionality
- ✅ **Persist to database** - With `persist_docs: true`, descriptions appear in database comments

**Disadvantages**:
- ⚠️ **Separate file** - Documentation lives outside SQL file
- ⚠️ **Maintenance overhead** - Need to keep YAML in sync with SQL
- ⚠️ **Less visible** - Developers need to check docs site or YAML file

---

### 2. **SQL Comments** (What We've Been Doing)
**Best for**: Inline code explanations, complex logic, incremental processing details

**Structure**:
```sql
-- Bronze layer: Process prices data from raw
-- Converts timestamp to date, handles row_number() deduplication (takes oldest value per date)
-- Matches legacy fact_coingecko_token logic for prices
--
-- INCREMENTAL PROCESSING:
--   - Step 1: Gets max(extraction_date) from RAW table (only processes latest extraction)
--   - Step 2: Filters RAW to extraction_date = max(extraction_date) (newest extraction only)
--   ...
```

**Advantages**:
- ✅ **Always visible** - Developers see comments when reading SQL
- ✅ **Contextual** - Comments are right next to the code they explain
- ✅ **No separate file** - Documentation lives with the code
- ✅ **Easy to write** - Just add comments as you code
- ✅ **Good for complex logic** - Can explain step-by-step processing

**Disadvantages**:
- ⚠️ **Not in dbt docs site** - Only visible when reading SQL files
- ⚠️ **No lineage** - Doesn't show relationships between models
- ⚠️ **Harder to search** - Need to grep through SQL files
- ⚠️ **Can clutter code** - Too many comments can make SQL hard to read
- ⚠️ **No column-level docs** - Harder to document individual columns

---

### 3. **README Files** (What We Have)
**Best for**: High-level overviews, architecture, workflows, migration guides

**Structure**: Markdown files (e.g., `README.md`)

**Advantages**:
- ✅ **Comprehensive** - Can include diagrams, examples, workflows
- ✅ **Version controlled** - Lives in repo, easy to review
- ✅ **Searchable** - Can search across README files
- ✅ **Good for onboarding** - New team members can read READMEs

**Disadvantages**:
- ⚠️ **Not in dbt docs site** - Separate from dbt's documentation system
- ⚠️ **Can get stale** - Need to manually update as code changes
- ⚠️ **Not linked to models** - No automatic connection to dbt models

---

### 4. **Docs Blocks** (For Complex Documentation)
**Best for**: Long-form documentation, detailed explanations, cross-references

**Structure**:
```sql
{% docs dim_daily_chain_token_prices %}
Daily token pricing by chain and contract address.

This table is the final pricing table used by the processed layer for token and native transfer pricing.
It combines historical pricing data with latest snapshot data, then expands by chain.

**Key Features:**
- Keyed by (date, chain, contract_address)
- Includes chain-specific metadata (decimals, symbol)
- Deduplicated to ensure one row per (date, chain, contract_address)
{% enddocs %}
```

**Advantages**:
- ✅ **In dbt docs site** - Appears in documentation
- ✅ **Reusable** - Can reference docs blocks from multiple places
- ✅ **Markdown support** - Can use formatting, lists, etc.
- ✅ **Version controlled** - Lives in SQL files

**Disadvantages**:
- ⚠️ **Less common** - Not as widely used as schema.yml
- ⚠️ **Can clutter SQL** - Long docs blocks in SQL files

---

## Recommended Approach: Hybrid

**Best Practice**: Use a combination of all methods, each for its strengths:

### 1. **Schema.yml Files** (Primary Documentation)
- **Model-level descriptions**: What the model does, its purpose, key features
- **Column-level descriptions**: What each column represents, data types, business rules
- **Tests**: Data quality tests alongside documentation
- **Metadata**: Tags, owners, etc.

**Location**: `models/dimensions/coingecko_token_prices/schema.yml`

### 2. **SQL Comments** (Implementation Details)
- **Incremental processing logic**: Step-by-step explanation of how incremental works
- **Complex business logic**: Detailed explanations of transformations
- **Legacy mapping**: References to legacy code for migration context
- **Performance notes**: Optimization decisions, clustering strategies

**Location**: Inline in SQL files

### 3. **README Files** (Architecture & Workflows)
- **High-level overview**: What the dimension does, how it fits into the system
- **Architecture diagrams**: Data flow, layer responsibilities
- **Workflows**: How to run, test, debug
- **Migration guides**: Legacy vs. NextGen comparisons

**Location**: `models/dimensions/coingecko_token_prices/README.md`

### 4. **Agents Folder** (Deep Dives)
- **Detailed analysis**: Incremental logic analysis, performance optimization
- **Decision records**: Why certain approaches were chosen
- **Troubleshooting guides**: Common issues and solutions

**Location**: `models/dimensions/coingecko_token_prices/agents/`

---

## Comparison: Current Approach vs. Best Practice

### Current Approach (What We've Been Doing)
✅ **Strengths**:
- Comprehensive SQL comments explaining incremental logic
- Legacy mapping comments for migration context
- Performance notes and optimization decisions
- README files for high-level overviews

⚠️ **Gaps**:
- No schema.yml files for model/column documentation
- Documentation not in dbt docs site
- No column-level descriptions in structured format
- Harder to discover models and their columns

### Recommended Approach (Best Practice)
✅ **Add schema.yml files**:
- Model-level descriptions (appear in dbt docs)
- Column-level descriptions (appear in dbt docs)
- Tests alongside documentation
- Metadata (tags, owners)

✅ **Keep SQL comments**:
- Incremental processing details
- Complex business logic explanations
- Legacy mapping references
- Performance optimization notes

✅ **Keep README files**:
- High-level overviews
- Architecture and workflows
- Migration guides

---

## Example: Hybrid Documentation Structure

### `schema.yml` (Model & Column Documentation)
```yaml
version: 2

models:
  - name: dim_daily_chain_token_prices
    description: |
      Daily token pricing by chain and contract address.
      
      This is the final pricing table used by the processed layer for token and native transfer pricing.
      It combines historical pricing data (from bronze_date_adjusted) with latest snapshot data,
      then expands by chain to provide chain-specific metadata (contract_address, decimals, symbol).
      
      **Key Features:**
      - Keyed by (date, chain, contract_address) for efficient joins
      - Includes chain-specific metadata (decimals, symbol)
      - Deduplicated to ensure one row per (date, chain, contract_address)
      - Materialized as incremental table with 3-day lookback window
      
      **Usage:**
      - Join on (date, chain, contract_address) for token transfer pricing
      - Use dim_daily_token_prices_by_id for coingecko_id-level lookups
    columns:
      - name: date
        description: "Date of the price observation (DATE type)"
      - name: chain
        description: "Blockchain network identifier (e.g., ethereum, bsc, polygon)"
      - name: contract_address
        description: "Token contract address (lowercased for consistency)"
      - name: price
        description: "Token price in USD (FLOAT)"
      - name: decimals
        description: "Token decimals (e.g., 18 for ERC-20, 9 for Solana)"
      - name: symbol
        description: "Token symbol (e.g., USDC, WETH)"
    tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns:
            - date
            - chain
            - contract_address
```

### SQL File (Implementation Details)
```sql
-- Bronze layer: Process prices data from raw
-- Converts timestamp to date, handles row_number() deduplication (takes oldest value per date)
-- Matches legacy fact_coingecko_token logic for prices
--
-- INCREMENTAL PROCESSING:
--   - Step 1: Gets max(extraction_date) from RAW table (only processes latest extraction)
--   - Step 2: Filters RAW to extraction_date = max(extraction_date) (newest extraction only)
--   - Step 3: Converts timestamp_ms to date and deduplicates using row_number() (takes oldest value per date)
--   - Step 4: Filters out existing (coingecko_id, date) pairs from Bronze table
--   - Unique Key: ["coingecko_id", "date"] - preserves all historical dates (not just latest extraction)
--   - Merge Strategy: Uses unique_key to merge new rows, updating existing rows if they match
--
-- LEGACY MAPPING:
--   - Maps to: fact_coingecko_token.sql
--   - CTE: max_extraction (lines 2-4) - gets max extraction_date
--   - CTE: prices (lines 48-57) - converts timestamp to date, applies row_number() deduplication
```

### README.md (High-Level Overview)
```markdown
# Dim CoinGecko Prices Flow

## Overview
This dimension provides unified CoinGecko pricing data across all chains...

## Layer Responsibilities
**Raw**: Lightweight wrappers, JSON parsing...
**Bronze**: Business logic, deduplication...
...
```

---

## Recommendations for Our Project

### Immediate Actions
1. **Create schema.yml files** for each dimension/model folder
   - Model-level descriptions
   - Column-level descriptions
   - Basic tests (unique keys, not null)

2. **Keep existing SQL comments**
   - Incremental processing details
   - Legacy mapping references
   - Performance optimization notes

3. **Keep existing README files**
   - High-level overviews
   - Architecture documentation

### Long-Term Improvements
1. **Enable `persist_docs`** in `dbt_project.yml` (already enabled!)
   - This will write descriptions to database comments
   - Makes documentation available in database tools (Snowflake UI, etc.)

2. **Generate dbt docs site**
   - Run `dbt docs generate` to create documentation
   - Run `dbt docs serve` to view locally
   - Host in CI/CD for team access

3. **Add more tests** in schema.yml
   - Data quality tests
   - Relationship tests
   - Custom tests for business rules

---

## Summary

**Best Practice**: Use a hybrid approach:
- **schema.yml** for model/column documentation (appears in dbt docs)
- **SQL comments** for implementation details (always visible in code)
- **README files** for architecture and workflows (comprehensive guides)
- **Agents folder** for deep dives and analysis (detailed documentation)

**Current State**: We're doing well with SQL comments and READMEs, but missing schema.yml files for structured documentation that appears in dbt docs site.

**Recommendation**: Add schema.yml files to complement existing documentation, not replace it.

