# Add New Goldsky Chain to NextGen DBT

## Overview

This plan creates a comprehensive workflow to onboard a new EVM chain via Goldsky into the NextGen DBT pipeline. The process follows the layered architecture (RAW → BRONZE → SILVER → GOLD) with strict layer rules and integrates the chain into unified EVM tables.

**This is an implementation task following established patterns from the Abstract (Goldsky) reference implementation.**

---

## Prerequisites (VERIFY BEFORE STARTING)

**Required Setup:**

- Chain metadata reviewed and collected (all 25 fields)
- Source access verified: Can query `LANDING_DATABASE.PROD_LANDING.raw_{chain}_*_parquet` tables
- Sample data extracted (optional but recommended for development)

**Pre-Migration Setup (if legacy implementation exists):**

- [ ] **Review Legacy Flow** - For Goldsky chains, review legacy implementation in `dbt/models/staging/<chain>/`
  - Identify chain-specific conditionals in macros
  - Document non-standard data flows
  - Note any business logic requirements (e.g., stablecoin premint addresses)
  - Review Goldsky-specific macros: `macros/goldsky/clean_goldsky_events_v2.sql`, `macros/goldsky/clean_goldsky_transactions.sql`, `macros/goldsky/clean_goldsky_traces.sql`

- [ ] **Key Questions to Resolve:**
  - L1 vs L2: Affects `l1_fee` field handling
  - Missing Columns: Compare with reference chain implementation
  - Data Quality: Review legacy code for known issues
  - Business Logic: Check for chain-specific rules (e.g., stablecoin premint addresses)
  - Traces Availability: Query `LANDING_DATABASE.PROD_LANDING` for `raw_{chain}_traces_parquet` table

- [ ] **Sample Data Review:**
  - Query `raw_{chain}_blocks_parquet` (LIMIT 1000)
  - Query `raw_{chain}_transactions_parquet` (LIMIT 1000)
  - Query `raw_{chain}_logs_parquet` (LIMIT 1000)
  - Query `raw_{chain}_traces_parquet` (LIMIT 1000) - if available
  - **CRITICAL**: Check nonce field format (hex with 0x prefix, hex without 0x, or numeric)
  - **CRITICAL**: Check value field format (hex with 0x prefix or decimal string)
  - Identify any missing columns compared to reference chain
  - Document Goldsky-specific patterns (parquet access, topics format, etc.)

**Verification Query (run after seed is updated):**

```sql
SELECT artemis_chain_id, chain, vm_type, chain_id_number,
       native_token_symbol, gas_token_symbol, settlement_chain_id, is_current
FROM GOLD.CHAINS_METADATA.chains
WHERE chain = '{chain_name}' AND is_current = true;
-- Expected: 1 row with is_current = true
```

**If prerequisites fail**: Stop and complete required setup first. See `DIM_CHAINS_SETUP.md`.

---

## STRICT Layer Rules (NON-NEGOTIABLE)

These rules are mandatory. Violations will cause build failures and UNION ALL errors.

### RAW Layer: Source Extraction ONLY

- **ALLOWED**: Explicit column selection, type casting, deduplication, test mode filtering
- **FORBIDDEN**: Renames, LOWER(), calculations, transformations, business logic
- **Rule**: Extract AS-IS from source. Keep column names unchanged. Type cast for schema safety only.

### BRONZE Layer: Chain-Specific Processing

- **ALLOWED**: ALL transformations (LOWER, hex conversions, renames, calculations, hashing, chain metadata)
- **FORBIDDEN**: Joins to data tables (except dim_chains for metadata)
- **Rule**: ALL business logic and transformations happen here. This is the transformation powerhouse.

### SILVER Layer: Enrichment & Standardization

- **ALLOWED**: Joins for enrichment (events → transactions), UNION operations, minimal transforms
- **FORBIDDEN**: Heavy transformations (those go in Bronze)
- **Rule**: Enrich data via joins. Finalize VM-agnostic schemas. Must match Ethereum schema EXACTLY.

### GOLD Layer: Production Incremental (Merge Strategy)

- **ALLOWED**: Thin SELECT from Silver, business logic flags, test mode filtering
- **FORBIDDEN**: Heavy transformations, joins, calculations (those go in Bronze/Silver)
- **Rule**: Clean production layer. Business flags only. Ready for UNION ALL.

---

## Workflow Steps

### 1. Identify Chain and Research Metadata

**Step 1a: Get Chain Name**

Prompt the user for the chain name (lowercase identifier, e.g., "plasma", "base").

**Step 1b: Research Chain Metadata**

After receiving the chain name, search for metadata from the following sources:

1. **Legacy Codebase Research:**
   - Search `dbt/models/staging/<chain>/` for existing implementation files
   - Check for source definitions: `__<chain>__sources.yml` or `<chain>_sources.yml`
   - Look for Goldsky macro usage: `clean_goldsky_*` macros indicate Goldsky source
   - Check stablecoin support: Look for `fact_<chain>_stablecoin_*` files
   - Search for chain references in `macros/stablecoins/stablecoin_breakdown.sql`
   - Check `dbt/models/staging/wormhole/fact_wormhole_chain_ids.sql` for Wormhole ID
     - If the chain is found in this file, use the corresponding ID number
     - If NOT found in this file, `wormhole_id` should be left empty
   - Check BAM support: Look for `ez_<chain>_metrics_by_application_v2` in `dbt/models/bam_models/all_chains/all_chains_gas_dau_txns_by_application.sql`
     - If the chain's metrics model is referenced, `is_bam_supported` = `TRUE`
     - If not referenced, `is_bam_supported` = `FALSE`
   - Review `dbt/models/staging/plasma/__plasma__sources.yml` as reference for source structure
   - **CRITICAL - Check for Data Quality Issues:**
     - Look for excluded transaction hashes in legacy fact files
     - Check for backfill sources (e.g., `raw_{chain}_backfill_*_parquet`)
     - Check for missing data gap-fill sources (e.g., `missing_{chain}_logs`)
     - Review any UNION ALL patterns that combine main + backfill + missing data

2. **Web Research (Prioritize Official Chain Documentation):**
   - **FIRST**: Check official chain documentation (e.g., `https://<chain>.to/docs`, `https://docs.<chain>.xyz`)
     - Look for network information pages (e.g., "Connect to Plasma", "Network Information", "RPC Endpoints")
     - Extract: chain ID, native token symbol, decimals, block explorer URL, RPC endpoints
   - **SECOND**: Check CoinGecko ID in codebase:
     - Look for `ez_<chain>_metrics.sql` file in `dbt/models/projects/<chain>/core/`
     - Find the `{{ get_coingecko_metrics("<coingecko_id>") }}` macro call
     - The parameter passed to the macro is the `coingecko_id` value
     - Use the same value for `gas_token_coingecko_id` if it's an L1 chain
     - If the file doesn't exist, check CoinGecko website: Visit `https://www.coingecko.com/en/coins/<token-name>` and find the "API ID" field
   - **THIRD**: Verify critical metadata from authoritative sources:
     - **Chain ID**: Use ChainList (https://chainlist.org/) to confirm EIP-155 chain ID
     - **Block Explorer**: Find official block explorer URL
     - Cross-reference with at least 2 sources for chain ID (testnet vs mainnet IDs differ!)
   - **FOURTH**: Check other sources if needed:
     - Determine if L1 or L2 (affects settlement_chain_id, tech_stack, da_layer)

3. **Compile Research Results:**

Create a metadata table with three columns:
- **Field**: The metadata field name
- **Value**: The discovered value (or `???` if not found)
- **Source**: Where the information was found (codebase path or web URL)

Organize into sections:
- **Confirmed from Codebase/Web**: Fields with values and sources
- **Needs Confirmation/Research**: Fields marked with `???` or uncertain values

**IMPORTANT**: Never accept metadata values from a plan or external source without verification. Always verify chain ID, native token, and block explorer from authoritative sources (ChainList, official docs, CoinGecko).

**Step 1c: Present to User for Verification**

Present the research results to the user in a clear table format, asking for:
1. Verification of confirmed fields
2. Values for missing/uncertain fields
3. Answers to specific questions (e.g., CoinGecko ID, Wormhole ID, BAM support, etc.)
4. Username for `added_by` field

**Required Metadata Fields (25 total):**

**Chain Identity:**
- `chain` (lowercase identifier)
- `vm_type` (typically "evm" for Goldsky chains)
- `chain_id_format` (typically "eip155")
- `chain_id_number` (EIP-155 chain ID as VARCHAR)
- `legacy_chain_agnostic_id` (format: "eip155:123")

**Native Token:**
- `native_token_symbol` (uppercase, e.g., "ETH")
- `native_token_decimals` (typically 18)
- `chain_type` ("layer-1" or "layer-2")
- `chain_category` (typically "smart-contracts")
- `coingecko_id` (lowercase CoinGecko identifier)

**Optional Identifiers:**
- `wormhole_id` (integer or empty)
- `gas_token_symbol` (uppercase, typically same as native for L1, may differ for L2)
- `gas_token_decimals` (typically 18)
- `gas_token_coingecko_id` (lowercase)

**L2-Specific (if layer-2):**
- `settlement_chain_id` (VARCHAR chain ID, e.g., "1" for Ethereum, empty for L1)
- `tech_stack` (e.g., "zk-stack", "op-stack", "arbitrum-nitro")
- `da_layer` (e.g., "ethereum", "celestia")

**Display & Metadata:**
- `display_name` (human-readable name)
- `block_explorer_url` (full URL with protocol)

**Flags:**
- `is_stablecoin_supported` (TRUE/FALSE)
- `is_bam_supported` (TRUE/FALSE) - Check `dbt/models/bam_models/all_chains/all_chains_gas_dau_txns_by_application.sql`
- `is_expensive` (TRUE/FALSE) - **IMPORTANT**: Always check with the user to confirm this value (typically FALSE for L1 chains, but user confirmation required)
- `is_testnet` (TRUE/FALSE)
- `is_active` (TRUE/FALSE)
- `added_by` (username)

### 2. Update Chains Seed

Add new row to [`nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`](nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv) with verified metadata from Step 1.

### 3. Build Dimension Table

Run:

```bash
source syncenv  # Required before any dbt commands
dbt seed --select chains_seed
dbt run --select +gold_chains_metadata
```

Verify entry exists in `GOLD.CHAINS_METADATA.chains` with `is_current = true` using the verification query:

```sql
SELECT artemis_chain_id, chain, vm_type, chain_id_number,
       native_token_symbol, gas_token_symbol, settlement_chain_id, is_current
FROM GOLD.CHAINS_METADATA.chains
WHERE chain = '{chain_name}' AND is_current = true;
-- Expected: 1 row with is_current = true
```

**IMPORTANT**: This step must complete successfully before proceeding. Bronze layer models cross-join to `gold_chains_metadata` to get `artemis_chain_id` and `vm_type`.

### 4. Create RAW Layer Models

Create directory structure: `nextgen_dbt/models/chains/evm/<chain>/goldsky/raw/`

**Files to create:**

- `<chain>_sources.yml` - Define Goldsky source tables in `LANDING_DATABASE.PROD_LANDING`:
  - `raw_{chain}_blocks_parquet`
  - `raw_{chain}_transactions_parquet`
  - `raw_{chain}_logs_parquet`
  - `raw_{chain}_traces_parquet` (if available)
  - `raw_{chain}_backfill_logs_parquet` (if backfill data exists - check legacy code)
  - `missing_{chain}_logs` (if manual gap-fill data exists - check legacy code)

- `raw_{chain}_blocks.sql` - Extract using `parquet_raw:column_name::type` pattern
- `raw_{chain}_transactions.sql` - Extract using `parquet_raw:column_name::type` pattern
- `raw_{chain}_events.sql` - Extract from `logs_parquet` table
- `raw_{chain}_traces.sql` - Extract (if traces table exists)
- `raw_{chain}_backfill_events.sql` - Extract backfill data (if applicable)
- `raw_{chain}_missing_events.sql` - Extract missing/gap-fill data (if applicable)
- `schema.yml` - Document all columns

**Note on Backfill/Missing Data**: If the legacy implementation has backfill sources or manual gap-fill data (see Step 1b), create corresponding RAW models. These will be schema-aligned in Bronze and UNION'd in Silver. See `documentation/overview/SPECIAL_CASES.md` for patterns (e.g., Case 9: HyperEVM).

**RAW Layer Requirements:**

- Extract columns AS-IS from parquet using `parquet_raw:column_name::type`
- Type cast for schema enforcement only
- Use `get_lookback_days()` combined with `build_date_cte_filter()` for incremental processing with 5-day lookback
- Use `build_date_pred_filter()` for test mode filtering (14-day default)
- Include deduplication with `qualify row_number()` if reference uses it
- **NO data transformations** (no LOWER(), no value conversions, no renames)
- Keep all source column names AS-IS

**Reference:** [`nextgen_dbt/models/chains/evm/abstract/goldsky/raw/`](nextgen_dbt/models/chains/evm/abstract/goldsky/raw/) for complete examples.

**Validation:**

```bash
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
```

**Success Criteria:**

- [ ] All RAW models build without errors
- [ ] Row counts reasonable (query and spot-check)
- [ ] NO transformations applied (addresses still mixed case, hex strings preserved)
- [ ] Test mode limits to ~14 days of data

### 5. Create BRONZE Layer Models

Create directory: `nextgen_dbt/models/chains/evm/<chain>/goldsky/bronze/`

**Files to create:**

- `bronze_{chain}_blocks.sql`
- `bronze_{chain}_transactions.sql`
- `bronze_{chain}_events.sql`
- `bronze_{chain}_traces.sql` (if available)
- `bronze_{chain}_backfill_events.sql` (if backfill data exists - view materialization)
- `bronze_{chain}_missing_events.sql` (if missing data exists - view materialization)
- `schema.yml` - Document all columns

**Backfill/Missing Data Handling**: If the chain has backfill or missing data sources (identified in Step 1b), create corresponding Bronze models that are schema-aligned with the main Bronze events model. Use view materialization since this data is static. Add any excluded transaction hash filters from legacy code to the main Bronze events model.

**BRONZE Layer Transformations:**

**1. CTE Structure (mirror reference):**

- `raw_data` - Select from RAW with incremental processing
- `chain_assignment` - Cross join to `gold_chains_metadata` for `artemis_chain_id` and `vm_type`
- `transformed` - Apply all transformations
- `with_hash` - Compute row hash

**2. Address Normalization:**

- `LOWER()` all address columns (from_address, to_address, contract_address, miner, etc.)

**3. Hex-to-Numeric Conversion:**

Handle hex strings with 0x prefix and decimal strings:

```sql
coalesce(
    case
        when field is null or trim(field) = '' then null
        when upper(trim(field)) like '0X%' then try_to_number(trim(field), 16)
        else try_cast(trim(field) as number)
    end,
    0
)::number(38,0) as field_name
```

**4. Critical Conversions:**

- **Nonce (blocks)**: Convert hex string with 0x prefix to `number(38,0)` (Goldsky-specific pattern)
- **Value (transactions)**: Convert hex/decimal string with three fields:
  - `value`: FLOAT (native token units, e.g., `0.00461302`) - Convert to Wei then divide by 1e18
  - `value_precise_raw`: VARCHAR numeric string in Wei (e.g., `"4613020000000000"`)
  - `value_precise`: VARCHAR numeric string in native token units (e.g., `"0.00461302"`)
  ```sql
  -- Convert string (hex or decimal) to numeric (handles both)
  (coalesce(
      try_to_number(nullif(trim(rt.value), ''), 16),  -- Try hex first
      try_to_number(nullif(trim(rt.value), ''))  -- Fallback to decimal
  )::float / 1e18)::float as value,
  -- value_precise_raw: Numeric string in Wei
  coalesce(
      try_to_number(nullif(trim(rt.value), ''), 16)::varchar,
      try_to_number(nullif(trim(rt.value), ''))::varchar,
      '0'
  ) as value_precise_raw
  ```

- **Gas prices**: Already in Wei (no Gwei conversion needed for Goldsky) - Convert string to float
- **Topics (events)**: Split comma-separated string → VARIANT array using `split_part()` and `ARRAY_COMPACT(ARRAY_CONSTRUCT(...))`
- **Transaction status**: String '0'/'1' → boolean
- **Transaction type**: String → numeric

**5. Computed Fields:**

- `block_date`: `block_timestamp::date` (for clustering)
- `tx_fee`: `gas_used * effective_gas_price / 1e18`
- Topics array and individual topic columns

**6. L1/L2 Fields (if L2 chain):**

- Extract `l1_fee` from `receipt_l1_fee`
- Construct `l1_transaction_metadata` VARIANT object with L1 fields
- For L1 chains: Set both to NULL

**7. Chain Metadata Enrichment:**

```sql
chain_assignment as (
    select
        artemis_chain_id,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = '{chain_name}'
        and is_current = true
)
```

**8. Row Hash Computation:**

- Include ONLY mutable fields: addresses, values, gas fields, receipt fields, status, input, topics, data
- Exclude immutable fields: block_number, block_timestamp, transaction_hash, event_index, trace_index
- Exclude metadata: ingested_at, updated_at, source_row_hash itself
- Use MD5: `md5(concat_ws('|', field1, field2, ...))`

**9. NULL Padding:**

- Fields not provided by Goldsky must be NULL with correct type
- Examples: signature fields (r, s, v, y_parity), access_list, authorization_list

**Goldsky-Specific Notes:**

- Gas prices are already in Wei (no Gwei conversion needed)
- Timestamps are already in UTC (use directly, no timezone conversion)
- Topics are comma-separated strings (must split in Bronze)

**Reference:** [`nextgen_dbt/models/chains/evm/abstract/goldsky/bronze/`](nextgen_dbt/models/chains/evm/abstract/goldsky/bronze/) for complete examples.

**Validation:**

```bash
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
```

**Success Criteria:**

- [ ] All models build successfully
- [ ] Addresses are lowercase (spot-check)
- [ ] Numeric fields are proper types (not hex strings)
- [ ] `artemis_chain_id` and `vm_type` populated
- [ ] `source_row_hash` computed for all rows
- [ ] Block dates computed correctly
- [ ] Gas prices in correct units (Wei)

### 6. Create SILVER Layer Models

Create directory: `nextgen_dbt/models/chains/evm/<chain>/goldsky/silver/`

**Files to create:**

- `silver_{chain}_blocks.sql` (often disabled - pass-through from Bronze to Gold)
- `silver_{chain}_transactions.sql` (often disabled - pass-through from Bronze to Gold)
- `silver_{chain}_events.sql` (ACTIVE - joins to transactions for tx addresses)
- `silver_{chain}_traces.sql` (ACTIVE if traces exist - joins to transactions for tx addresses)
- `schema.yml` - Document all columns

**Note on Disabled Silver Models**: For chains where Silver adds no enrichment (blocks, transactions), the Silver layer can be disabled and Gold can reference Bronze directly. Use a comment header: `-- Silver layer: DISABLED for {chain} {fact_type} (deprecated optimization pattern)`.

**SILVER Layer Requirements:**

**1. General Approach:**

- Select from Bronze (minimal transformations)
- If Silver enriches data, preserve `bronze_source_row_hash` and recompute `source_row_hash`
- If Silver is pass-through, use Bronze's `source_row_hash` directly

**1a. Multi-Source UNION Pattern (for backfill/missing data):**

If the chain has backfill and/or missing data sources, Silver events should UNION them:

```sql
{% if not is_incremental() %}
bronze_backfill as (select * from {{ ref("bronze_{chain}_backfill_events") }}),
bronze_missing as (select * from {{ ref("bronze_{chain}_missing_events") }}),
{% endif %}

unified_events as (
    select * from bronze_events
    {% if not is_incremental() %}
    where transaction_hash not in (select transaction_hash from bronze_backfill)
    union all
    select * from bronze_backfill
    union all
    select * from bronze_missing
    where transaction_hash not in (select transaction_hash from bronze_events)
        and transaction_hash not in (select transaction_hash from bronze_backfill)
    {% endif %}
)
```

Priority: backfill > main > missing. Backfill/missing are only included on full refresh. See `documentation/overview/SPECIAL_CASES.md` (Case 9: HyperEVM) for complete example.

**2. Event Enrichment (Goldsky-specific - CRITICAL):**

Goldsky does NOT provide transaction addresses in logs. Must join events to transactions:

```sql
select
    e.*,
    lower(t.from_address) as tx_from_address,
    lower(t.to_address) as tx_to_address,
    md5(concat_ws('|',
        e.source_row_hash,
        coalesce(lower(t.from_address), ''),
        coalesce(lower(t.to_address), '')
    )) as source_row_hash  -- Recomputed
from bronze_{chain}_events e
inner join bronze_{chain}_transactions t  -- Join to Bronze transactions for tx_from_address/tx_to_address enrichment
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

**Note on Join Source**: Silver events join to `bronze_{chain}_transactions` (not Silver transactions) for tx_from_address/tx_to_address enrichment. The key requirement is accessing `from_address` and `to_address` which are available in Bronze after LOWER() normalization.

**3. Schema Alignment (CRITICAL):**

- Column order MUST match Ethereum Silver schema exactly
- Data types MUST match exactly
- Column names MUST match exactly (case-sensitive)
- Use [`SCHEMA_REFERENCE.md`](nextgen_dbt/documentation/overview/SCHEMA_REFERENCE.md) as reference

**4. Computed Metrics:**

- Block burn: `gas_used * base_fee_per_gas` (if applicable)
- Builder enrichment (usually NULL for L2 chains)

**5. Handle Special Cases:**

- Genesis transactions (if chain has them like Ethereum): UNION bronze_transactions + bronze_genesis
- Traces identifier: Rename `trace_address` → `identifier` (VM-agnostic)

**Reference:** [`nextgen_dbt/models/chains/evm/abstract/goldsky/silver/`](nextgen_dbt/models/chains/evm/abstract/goldsky/silver/) for examples.

**CRITICAL - Schema Validation (run BEFORE proceeding!):**

```sql
-- Compare your Silver transactions to Ethereum's
WITH your_cols AS (
    SELECT column_name, data_type, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'SILVER'
      AND table_schema = UPPER('{chain}')
      AND table_name = 'SILVER_{CHAIN}_TRANSACTIONS'
),
eth_cols AS (
    SELECT column_name, data_type, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'SILVER'
      AND table_schema = 'ETHEREUM'
      AND table_name = 'SILVER_ETHEREUM_TRANSACTIONS'
)
SELECT
    COALESCE(y.column_name, e.column_name) as column_name,
    y.ordinal_position as your_pos,
    e.ordinal_position as eth_pos,
    y.data_type as your_type,
    e.data_type as eth_type,
    CASE
        WHEN y.data_type = e.data_type AND y.ordinal_position = e.ordinal_position
        THEN '✅ MATCH' ELSE '❌ MISMATCH'
    END as status
FROM your_cols y
FULL OUTER JOIN eth_cols e ON y.column_name = e.column_name
ORDER BY COALESCE(y.ordinal_position, e.ordinal_position);
```

**Validation:**

```bash
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
```

**Success Criteria:**

- [ ] All models build successfully
- [ ] Schema validation query shows all ✅ MATCH (NO mismatches!)
- [ ] Enrichment complete (tx addresses in events if needed)
- [ ] Column order matches Ethereum exactly
- [ ] Data types match Ethereum exactly

**If schema validation fails**: Fix in Silver layer before proceeding. UNION ALL will fail otherwise!

### 7. Create GOLD Layer Models

Create directory: `nextgen_dbt/models/chains/evm/<chain>/goldsky/gold/`

**Files to create:**

- `gold_{chain}_blocks.sql`
- `gold_{chain}_transactions.sql`
- `gold_{chain}_events.sql`
- `gold_{chain}_traces.sql` (if available)
- `schema.yml` - Document all columns

**GOLD Layer Requirements:**

**1. Basic Structure:**

- Thin SELECT from Silver (or explicit column selection)
- Use `SELECT *` for maintainability (schema alignment enforced upstream)

**2. Business Logic Flags (if reference includes them):**

- **Transactions**: `is_gas_fee`, `is_native_transfer_from_tx`
- **Traces**: `is_native_transfer_from_trace`
- Copy exact flag logic from reference implementation

**3. Test Mode Filtering:**

- Use `get_lookback_days()` combined with `build_date_pred_filter()` for test mode (30-day window)
- This limits data in development/testing

**4. Materialization:**

- Materialized as incremental (merge strategy)
- Uses merge for efficient upserts

**Reference:** [`nextgen_dbt/models/chains/evm/abstract/goldsky/gold/`](nextgen_dbt/models/chains/evm/abstract/goldsky/gold/) for examples.

**Validation:**

```bash
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'
```

**Success Criteria:**

- [ ] All models build successfully
- [ ] Business logic flags computed correctly (spot-check)
- [ ] Test mode limiting data to ~30 days
- [ ] Row counts match Silver (with test mode applied)

### 8. Update Unified EVM Layer (Config-Driven)

**The unified EVM layer is config-driven via `dbt_project.yml` - no SQL file edits required.**

The `build_evm_union_all_sql` macro automatically generates UNION ALL statements for all chains configured in `vars.evm_chains`. Adding a new chain to the unified layer requires only updating `dbt_project.yml`.

**Update `dbt_project.yml`** - Add your chain to the `evm_chains` variable:

```yaml
vars:
  evm_chains:
    # ... existing chains ...
    - name: "{chain}"
      model_ref: "gold_{chain}"
      fact_types: ["blocks", "events", "traces", "transactions"]  # Omit "traces" if not available
```

**How the macro works:**

The `build_evm_union_all_sql` macro (in `macros/sql_operations/build_evm_union_all_sql.sql`):
1. Reads all chains from `var('evm_chains', [])`
2. Queries the target table to detect new vs existing chains
3. Generates UNION ALL statements with appropriate filtering:
   - New chains: Full load (all historical data)
   - Existing chains: Incremental load (date-based filtering)
4. Adds `_dbt_load_type` observability column

**No manual UNION ALL edits needed** - The macro handles everything automatically.

**CRITICAL - Schema Compatibility Test (must succeed!):**

```sql
-- Test UNION ALL works (no data, just schema check)
SELECT * FROM GOLD.ETHEREUM.fact_transactions
UNION ALL
SELECT * FROM GOLD.{CHAIN_UPPERCASE}.fact_transactions
LIMIT 0;
```

**If this fails**: Schema mismatch! Go back to Silver layer and fix alignment.

**Validation:**

```bash
# Build unified tables with new chain
dbt run --select chains.evm.all.fact_evm_transactions --vars '{"test_mode": true}'
dbt run --select chains.evm.all.fact_evm_events --vars '{"test_mode": true}'
dbt run --select chains.evm.all.fact_evm_traces --vars '{"test_mode": true}'
dbt run --select chains.evm.all.fact_evm_blocks --vars '{"test_mode": true}'
```

**Success Criteria:**

- [ ] Chain added to `evm_chains` in `dbt_project.yml`
- [ ] All unified tables build successfully
- [ ] UNION ALL test query succeeds
- [ ] Row counts include new chain data
- [ ] No schema errors

### 9. Update dbt_project.yml (Optional but Recommended)

Add chain configuration to [`nextgen_dbt/dbt_project.yml`](nextgen_dbt/dbt_project.yml) under `models.artemis_nextgen.chains`:

```yaml
chains:
  <chain>:
    raw:
      +database: RAW
      +schema: <CHAIN_UPPERCASE>
      +materialized: view
    bronze:
      +database: BRONZE
      +schema: <CHAIN_UPPERCASE>
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: <CHAIN_UPPERCASE>
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: <CHAIN_UPPERCASE>
      +materialized: incremental
```

**Note:** Abstract chain works without explicit configuration (uses defaults), but explicit configuration is recommended for clarity.

### 10. Comprehensive Testing Workflow

**Phase 1: Layer-by-Layer Test Mode Execution**

```bash
cd nextgen_dbt
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'
```

**Phase 2: Full Pipeline Build**

```bash
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'
```

**Phase 3: Full Refresh Test**

```bash
dbt run --select +chains.evm.{chain}.* --full-refresh --vars '{"test_mode": true}'
```

**Phase 4: Schema Validation**

- Run schema comparison query (provided in Step 6)
- Run UNION ALL compatibility test (provided in Step 8)
- Verify schema alignment (column order, names, types)

**Phase 5: Unified Layer Test**

```bash
dbt run --select +chains.evm.all.* --vars '{"test_mode": true}'
```

**Phase 6: End-to-End Validation**

**Full pipeline build:**

```bash
# Build entire chain (all layers)
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'

# Build unified layer
dbt run --select +chains.evm.all.* --vars '{"test_mode": true}'

# Verify CORE layer auto-processes chain
dbt run --select +core.evm.fact_evm_native_transfers --vars '{"test_mode": true}'
dbt run --select +core.evm.agg_evm_address_balances --vars '{"test_mode": true}'
```

**Row Count Validation (if legacy exists):**

```sql
SELECT 'legacy' as source, COUNT(*) as tx_count
FROM dbt.staging.fact_{chain}_transactions
WHERE block_timestamp >= CURRENT_DATE - 30

UNION ALL

SELECT 'nextgen' as source, COUNT(*) as tx_count
FROM GOLD.{CHAIN_UPPERCASE}.fact_transactions
WHERE block_date >= CURRENT_DATE - 30;

-- Expectation: Within 1% match
```

**Spot-Check Metrics:**

```sql
-- Transaction volume by day
SELECT
    block_date,
    COUNT(*) as tx_count,
    SUM(value) as total_value_transferred,
    AVG(tx_fee) as avg_tx_fee
FROM GOLD.{CHAIN_UPPERCASE}.fact_transactions
WHERE block_date >= CURRENT_DATE - 7
GROUP BY block_date
ORDER BY block_date;

-- Native transfers in CORE
SELECT COUNT(*) as native_transfer_count
FROM GOLD.EVM.fact_evm_native_transfers
WHERE artemis_chain_id = (SELECT artemis_chain_id FROM GOLD.CHAINS_METADATA.chains WHERE chain = '{chain}' AND is_current = true)
    AND block_date >= CURRENT_DATE - 7;

-- Address balances computed
SELECT COUNT(DISTINCT address) as unique_addresses
FROM GOLD.OUTPUTS_EVM.agg_evm_address_balances
WHERE artemis_chain_id = (SELECT artemis_chain_id FROM GOLD.CHAINS_METADATA.chains WHERE chain = '{chain}' AND is_current = true);
```

**Final Success Checklist:**

- [ ] All layers build successfully (RAW → BRONZE → SILVER → GOLD)
- [ ] Chain added to all unified tables (transactions, events, traces, blocks)
- [ ] Schema validation passes (UNION ALL test succeeds)
- [ ] Row counts within 1% of legacy (if applicable)
- [ ] CORE layer automatically processes chain (native transfers, balances appear)
- [ ] Test mode builds complete in < 30 minutes
- [ ] No type mismatches or schema errors
- [ ] Spot-check metrics look reasonable

---

## Common Pitfalls to Avoid

**CRITICAL - Layer Violations (Will cause build failures):**

### RAW Layer Violations

- ❌ Renaming columns (keep source names AS-IS)
- ❌ Using `LOWER()` on addresses (belongs in BRONZE)
- ❌ Computing `block_date` from timestamp (belongs in BRONZE)
- ❌ Splitting topics string to array (belongs in BRONZE)
- ❌ ANY transformations beyond type casting

### BRONZE Layer Violations

- ❌ Joining to transactions or other data tables (except dim_chains)
- ❌ Skipping address normalization (ALL addresses must be `LOWER()`)
- ❌ Skipping row hashing (source_row_hash required)
- ❌ Not injecting chain metadata (artemis_chain_id, vm_type required)
- ❌ Including immutable fields in hash (block_number, transaction_hash, timestamps)

### SILVER Layer Violations

- ❌ Heavy transformations (those belong in BRONZE)
- ❌ Address normalization (already done in BRONZE)
- ❌ Forgetting to preserve bronze_source_row_hash when recomputing hash
- ❌ Not recomputing hash when enriching (e.g., adding tx_from_address)
- ❌ Schema misalignment (must match Ethereum exactly)

### GOLD Layer Violations

- ❌ Heavy transformations (thin SELECT from Silver only)
- ❌ Complex calculations (already done in BRONZE)
- ❌ Joins (already done in SILVER)
- ❌ Skipping test mode filtering

### General Pitfalls

- ❌ **Don't skip schema validation** - UNION ALL requires exact schema match
- ❌ **Don't forget Goldsky-specific patterns** - Topics splitting, event enrichment, hex conversions
- ❌ **Don't skip test mode** - Add `get_lookback_days()` with `build_date_pred_filter()` to RAW and GOLD layers
- ❌ **Don't forget incremental filtering** - Use date_based + hash_based filters
- ❌ **Don't skip validation** - Compare row counts, test UNION, verify CORE processing

---

## Troubleshooting Common Issues

**UNION ALL fails with type mismatch:**

- Cause: Schema not aligned with Ethereum
- Fix: Run schema comparison query, fix data types in Silver layer

**Nonce field causing numeric errors:**

- Cause: Not converted from hex to number in Bronze
- Fix: Use Goldsky-specific hex conversion pattern with 0x prefix handling

**Gas prices too high/low:**

- Cause: Wrong units (Goldsky already in Wei, no conversion needed)
- Fix: Just convert string to float, no scaling

**Addresses not lowercase:**

- Cause: Forgot LOWER() in Bronze
- Fix: Add `lower()` to all address fields in Bronze

**Row counts much lower than expected:**

- Cause: Test mode too restrictive or deduplication too aggressive
- Fix: Check `get_lookback_days()` / `build_date_pred_filter()` lookback_days, verify deduplication logic

**Hash-based incremental not working:**

- Cause: Hash includes immutable fields or metadata
- Fix: Exclude block_number, timestamps, ingested_at, updated_at from hash

**Events missing tx_from_address/tx_to_address:**

- Cause: Forgot Silver layer join for Goldsky events
- Fix: Join events to transactions in Silver, recompute hash

---

## File Structure

```
nextgen_dbt/models/chains/evm/<chain>/goldsky/
├── raw/
│   ├── <chain>_sources.yml
│   ├── raw_<chain>_blocks.sql
│   ├── raw_<chain>_transactions.sql
│   ├── raw_<chain>_events.sql
│   ├── raw_<chain>_traces.sql (if available)
│   └── schema.yml
├── bronze/
│   ├── bronze_<chain>_blocks.sql
│   ├── bronze_<chain>_transactions.sql
│   ├── bronze_<chain>_events.sql
│   ├── bronze_<chain>_traces.sql (if available)
│   └── schema.yml
├── silver/
│   ├── silver_<chain>_blocks.sql
│   ├── silver_<chain>_transactions.sql
│   ├── silver_<chain>_events.sql
│   ├── silver_<chain>_traces.sql (if available)
│   └── schema.yml
├── gold/
│   ├── gold_<chain>_blocks.sql
│   ├── gold_<chain>_transactions.sql
│   ├── gold_<chain>_events.sql
│   ├── gold_<chain>_traces.sql (if available)
│   └── schema.yml
└── development_assets/
    ├── <chain>_SPECIFIC_CONDITIONALS.md (if chain has unique patterns)
    ├── LEGACY_FLOW_SUMMARY.md (if legacy implementation exists)
    └── sample_data/
        ├── raw_<chain>_blocks_parquet_sample.csv
        ├── raw_<chain>_transactions_parquet_sample.csv
        ├── raw_<chain>_logs_parquet_sample.csv
        └── raw_<chain>_traces_parquet_sample.csv (if available)
```

## Key Reference Files

- **Migration Guide:** [`nextgen_dbt/documentation/agents/GOLDSKY_CHAIN_MIGRATION_GUIDE.md`](nextgen_dbt/documentation/agents/GOLDSKY_CHAIN_MIGRATION_GUIDE.md)
- **Implementation Prompt:** [`nextgen_dbt/documentation/agents/CHAIN_IMPLEMENTATION_PROMPT.md`](nextgen_dbt/documentation/agents/CHAIN_IMPLEMENTATION_PROMPT.md)
- **Dimension Setup:** [`nextgen_dbt/documentation/agents/DIM_CHAINS_SETUP.md`](nextgen_dbt/documentation/agents/DIM_CHAINS_SETUP.md)
- **Schema Alignment:** [`nextgen_dbt/documentation/overview/SCHEMA_REFERENCE.md`](nextgen_dbt/documentation/overview/SCHEMA_REFERENCE.md)
- **Example Implementation:** [`nextgen_dbt/models/chains/evm/abstract/goldsky/`](nextgen_dbt/models/chains/evm/abstract/goldsky/)
- **Reference Chain (Ethereum):** [`nextgen_dbt/models/chains/evm/ethereum/flipside/`](nextgen_dbt/models/chains/evm/ethereum/flipside/)
- **Schema Validation Queries:** [`nextgen_dbt/documentation/validation/SCHEMA_VALIDATION.sql`](nextgen_dbt/documentation/validation/SCHEMA_VALIDATION.sql)
- **Legacy Code Review:**
  - Legacy Staging: `dbt/models/staging/<chain>/` - Review for chain-specific patterns
  - Goldsky Macros: `macros/goldsky/clean_goldsky_events_v2.sql`, `macros/goldsky/clean_goldsky_transactions.sql`, `macros/goldsky/clean_goldsky_traces.sql`

---

## Quick Reference Commands

```bash
# Test each layer individually
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'

# Build entire chain pipeline
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'

# Full refresh (if needed)
dbt run --select +chains.evm.{chain}.* --full-refresh --vars '{"test_mode": true}'

# Build unified and CORE
dbt run --select +chains.evm.all.* --vars '{"test_mode": true}'
dbt run --select +core.evm.* --vars '{"test_mode": true}'
```

---

## Incremental Strategy Summary

- **RAW Layer**: Date-based incremental with 5-day lookback, test mode filtering (14-day default)
- **BRONZE Layer**: Hash-based incremental with date-based pre-filtering (3-day lookback)
- **SILVER Layer**: Hash-based incremental with date-based pre-filtering (3-day lookback)
- **GOLD Layer**: Incremental (merge strategy)
- **Unified EVM Layer**: Chain-aware hash-based incremental (3-day lookback)

## Next Steps (Post-Migration)

After completing the migration:

1. **Documentation**: Update chain-specific documentation
2. **Testing**: Run full test suite
3. **Validation**: Compare metrics with legacy flow (if exists)
4. **Monitoring**: Set up data quality checks
5. **Optimization**: Review query performance and clustering

## Estimated Time

2-4 hours per chain (after Ethereum pattern is proven), depending on:

- Traces availability (optional, saves time if not needed)
- L1 vs L2 complexity
- Data quality issues requiring investigation
- Schema alignment debugging time
- Legacy code review (if applicable)