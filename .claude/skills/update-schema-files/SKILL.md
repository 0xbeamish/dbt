---
name: update-schema-files
description: Use when schema.yml files need to be created or updated to match actual model columns for a chain. Triggers on new chain onboarding, schema changes, column drift between models and documentation.
---

# Update Schema Files

Update or create schema.yml files to match actual model columns for a specified chain.

## Usage

```
/update-schema-files <chain_name> [tier]
```

**Arguments:**
- `chain_name` (required): The chain to update (e.g., `bsc`, `ethereum`, `arbitrum`)
- `tier` (optional): Specific medallion tier to update (`raw`, `bronze`, `gold`). If omitted, updates all tiers.

**Examples:**
```
/update-schema-files bsc           # Update all tiers for BSC
/update-schema-files ethereum bronze  # Update only bronze tier for Ethereum
/update-schema-files arbitrum gold    # Update only gold tier for Arbitrum
```

## Workflow

### Phase 1: Discovery

1. **Locate chain directory:**
   ```
   nextgen_dbt/models/chains/evm/<chain_name>/<provider>/
   ```
   Where `<provider>` is one of: `flipside`, `goldsky`, or `dune`. Auto-detect by checking which provider directory exists.

2. **Identify tiers to process:**
   - If tier argument provided: process only that tier
   - Otherwise: process `raw`, `bronze`, `gold` (skip if directory doesn't exist)

3. **For each tier, collect:**
   - All `.sql` model files in the tier directory
   - Existing `schema.yml` file (if any)

### Phase 2: Extract Columns from SQL Models

For each `.sql` file, extract the actual columns from the final SELECT statement:

1. **Read the compiled SQL** (or parse the raw SQL if simple enough)
   - Use `dbt compile -s <model_name>` if needed for complex Jinja

2. **Parse the SELECT clause** to extract column names:
   - Handle simple columns: `column_name`
   - Handle aliases: `expression as column_name` → extract `column_name`
   - Handle type casts: `column::type as name` → extract `name`
   - Handle computed columns: `func(x) as name` → extract `name`
   - Ignore CTEs - only parse the final SELECT

3. **Column extraction patterns:**
   ```sql
   -- Pattern: "x as column_name" or "x AS column_name"
   -- Extract: column_name

   -- Pattern: "column_name," or "column_name" (end of select)
   -- Extract: column_name (if no AS, use the last identifier)

   -- Pattern: "table.column_name" (no alias)
   -- Extract: column_name
   ```

4. **Build column list** for each model:
   ```yaml
   model_name:
     - column1
     - column2
     - column3
   ```

### Phase 3: Compare with Existing Schema

1. **Parse existing schema.yml** (if exists):
   - Extract model definitions
   - Extract column names and descriptions for each model

2. **For each model, compute diff:**
   ```
   ADDED:   Columns in SQL but not in schema.yml
   REMOVED: Columns in schema.yml but not in SQL
   MATCHED: Columns in both (preserve descriptions)
   ```

3. **Generate report:**
   ```
   === BSC Bronze Tier ===

   bronze_bsc_blocks.sql:
     ✓ 25 columns matched
     + 3 columns to add: [chain, l1_fee, l1_transaction_metadata]
     - 1 column to remove: [blockchain]

   bronze_bsc_transactions.sql:
     ✓ 30 columns matched
     + 0 columns to add
     - 0 columns to remove
   ```

### Phase 4: User Confirmation

Present the changes and ask for confirmation:

```
Summary of changes for BSC:
- raw/schema.yml: 4 models, 12 columns to add, 0 to remove
- bronze/schema.yml: 4 models, 8 columns to add, 2 to remove
- gold/schema.yml: 4 models, 0 columns to add, 0 to remove

Proceed with updates? [Yes / No / Show details]
```

### Phase 5: Update Schema Files

1. **For new columns (ADDED):**
   - Add to schema.yml with placeholder description
   - Use data type from SQL if determinable
   ```yaml
   - name: new_column
     description: "TODO: Add description"
     data_type: varchar(16777216)
   ```

2. **For removed columns (REMOVED):**
   - Comment out or remove from schema.yml
   - Show warning for user review
   ```yaml
   # REMOVED - column no longer in model:
   # - name: old_column
   #   description: "..."
   ```

3. **For matched columns:**
   - Preserve existing description and data_type
   - Do not modify

4. **For missing schema.yml:**
   - Create new file with all columns
   - Copy structure from reference (Ethereum if available)
   - Add placeholder descriptions

### Phase 6: Final Report

```
=== Update Complete ===

Files modified:
- nextgen_dbt/models/chains/evm/bsc/flipside/bronze/schema.yml
  - Added 8 columns across 4 models
  - Flagged 2 columns for removal (commented out)

Files created:
- (none)

Action items:
1. Review commented-out columns in bronze/schema.yml
2. Add descriptions for new columns marked "TODO"
3. Run `dbt docs generate` to verify schema validity
```

## Column Extraction Strategy

### Simple Approach (No Compilation)

For most models, we can extract columns by parsing the raw SQL:

```python
# Pseudocode for column extraction
def extract_columns(sql_content):
    # Find the final SELECT (after last CTE or main query)
    # Split by commas (careful of nested functions)
    # For each item, extract the column name:
    #   - If "AS name" present: use name
    #   - Else: use last identifier before comma/newline
    pass
```

### Complex Approach (With Compilation)

For models with heavy Jinja:
```bash
cd ~/dbt/nextgen_dbt
dbt compile -s <model_name>
# Read from target/compiled/...
```

## Reference Implementation

When creating new schema.yml files, use Ethereum as reference for:
- Standard column descriptions (block_number, transaction_hash, etc.)
- Data types
- Config structure

```yaml
# Standard columns to copy descriptions from Ethereum:
- block_number
- block_timestamp
- block_date
- transaction_hash
- from_address
- to_address
- artemis_chain_id
- chain
- vm_type
- source_system
- ingested_at
- updated_at
- source_row_hash

# All assets - chain-specific data (VARIANT, NULL for most):
- additional_chain_metadata
```

## Chain-Specific Notes

### Columns that vary by chain:
- `authorization_list`: NULL for non-EIP-7702 chains (BSC, older chains)
- `l1_fee`, `l1_transaction_metadata`: NULL for L1 chains, populated for L2s
- `fallback_price`: Only for chains with genesis transactions (Ethereum)
- `builder_*` columns: Only enriched for Ethereum, placeholder values for others
- Beacon chain columns: Only for Ethereum post-merge
- **`additional_chain_metadata`**: VARIANT column present in ALL asset types. NULL for most chains/assets. Used for L1 fees, blobs, decoded event data (e.g., Tempo TIP-20), consensus data. Access via path notation: `additional_chain_metadata:decoded_event_data:event_type::varchar`

### When adding descriptions:
1. First check if Ethereum has the same column - copy description
2. If chain-specific (e.g., NULL columns), note why it's NULL
3. If computed column, explain the computation

## Error Handling

- **Model parse failure**: Skip model, report error, continue with others
- **Schema.yml parse failure**: Back up existing file, report error
- **Missing chain directory**: Error with helpful message about valid chains
- **No models found**: Warning, nothing to do

## Tips

1. **Run after adding new chain**: Creates schema.yml files from scratch
2. **Run after schema changes**: Updates existing files with new columns
3. **Run periodically**: Catches drift between models and documentation
4. **Review TODOs**: Search for "TODO: Add description" after running
