# Validate Chain Migration

Comprehensive validation of a chain migration from legacy to NextGen DBT architecture. Run this AFTER completing `/migrate-chain` and `/update-schema-files` to ensure migration quality.

**Target audience:** Advanced data/software engineer familiar with medallion architecture pitfalls.

---

## Environment Setup

```bash
# Ensure environment is set up before running any SQL
cd ~/dbt
source syncenv  # Press 'y' to drop dev schema
cd nextgen_dbt
```

**SQL execution options:** SnowSQL CLI or Python with Snowflake connector (see `/migrate-chain` Step 0.2).

---

## Phase 1: Legacy Completeness Audit

### Step 1.1: Inventory Legacy Models

```bash
ls -la models/staging/<chain>/
```

**Categorize ALL files:**

| Category | Pattern | Expected in Nextgen? |
|----------|---------|---------------------|
| **Core** | `fact_<chain>_blocks.sql`, `fact_<chain>_transactions.sql`, `fact_<chain>_events.sql`, `fact_<chain>_traces.sql` | YES - must be migrated |
| **Tack-in** | `*_genesis_*.sql`, `*_backfill_*.sql`, `*_historical_*.sql` | YES - must be UNIONed with core |
| **Specialty** | `*_stablecoin_*.sql`, `*_bridge_*.sql`, `*_p2p_*.sql` | NO - separate workflow |
| **Dimension** | `dim_<chain>_*.sql` | MAYBE - check if needed |
| **Tests** | `_test_*.yml` | UPDATE after migration |

### Step 1.2: Verify Core Model Migration

**Checklist for each core model:**

- [ ] `raw_<chain>_blocks.sql` exists
- [ ] `raw_<chain>_transactions.sql` exists
- [ ] `raw_<chain>_events.sql` exists
- [ ] `raw_<chain>_traces.sql` exists
- [ ] `bronze_<chain>_blocks.sql` exists
- [ ] `bronze_<chain>_transactions.sql` exists
- [ ] `bronze_<chain>_events.sql` exists
- [ ] `bronze_<chain>_traces.sql` exists
- [ ] `gold_<chain>_blocks.sql` exists
- [ ] `gold_<chain>_transactions.sql` exists
- [ ] `gold_<chain>_events.sql` exists
- [ ] `gold_<chain>_traces.sql` exists

### Step 1.3: Tack-In File Analysis (CRITICAL!)

**Search for tack-in patterns in legacy:**

```bash
grep -l "genesis\|backfill\|historical\|pre_launch\|airdrop\|initial" models/staging/<chain>/*.sql
```

**If tack-in files exist, verify:**

1. [ ] RAW layer model created for tack-in data
2. [ ] Bronze layer model created with matching schema
3. [ ] Silver layer UNIONs tack-in with core data
4. [ ] Tack-in only included on `--full-refresh` (skip on incremental)

**Reference:** Ethereum's genesis transactions pattern:
- `raw_ethereum_genesis_transactions.sql`
- `bronze_ethereum_genesis_transactions.sql`
- `silver_ethereum_transactions.sql` (UNIONs genesis with regular txns)

### Step 1.4: Specialty Model Inventory

Document ALL models NOT migrated (for tracking):

```markdown
## Unmigrated Specialty Models for <chain>

### Stablecoin:
- [ ] fact_<chain>_stablecoin_transfers.sql
- [ ] fact_<chain>_stablecoin_contracts.sql

### Bridge:
- [ ] fact_<chain>_bridge_transfers.sql

### P2P:
- [ ] fact_<chain>_p2p_*.sql

### Other:
- [ ] <list remaining files>
```

---

## Phase 2: Source Schema Validation

### Step 2.1: Verify Source Access

```sql
-- Check database exists
SHOW DATABASES LIKE '<CHAIN>_FLIPSIDE';  -- or _DUNE

-- Check tables exist
SHOW TABLES IN <CHAIN>_FLIPSIDE.CORE;

-- Verify warehouse exists
SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>%';
```

### Step 2.2: Compare Source Schema to RAW Layer

**For each source table, verify columns match:**

```sql
-- Get actual source columns
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_blocks;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_transactions;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_event_logs;
DESCRIBE TABLE <CHAIN>_FLIPSIDE.CORE.fact_traces;
```

**Compare against RAW layer SQL:**
- Every column in source should be in RAW layer
- NO transformations in RAW (only type casting)
- NO NULL padding in RAW layer - if source lacks columns, they should be omitted

### Step 2.3: Cross-Chain RAW Schema Comparison

**Compare RAW schemas across chains with same provider:**

```bash
# For Flipside chains, compare to Ethereum
diff <(grep "as " nextgen_dbt/models/chains/evm/ethereum/flipside/raw/raw_ethereum_blocks.sql | sort) \
     <(grep "as " nextgen_dbt/models/chains/evm/<chain>/flipside/raw/raw_<chain>_blocks.sql | sort)
```

**Expected differences:**
- Chain-specific columns may be NULL-padded (e.g., Beacon chain columns for non-Ethereum)
- Document any differences in schema.yml

**CRITICAL:** RAW should NOT have NULL padding. If source lacks a column, either:
1. Omit it from RAW (preferred)
2. NULL-pad in Bronze with clear documentation

---

## Phase 3: Bronze Layer Validation

### Step 3.1: Transformation Checklist

**Verify ALL required transformations are applied:**

| Transformation | Location | Validation |
|----------------|----------|------------|
| **Address normalization** | All address columns | `LOWER(address)` applied |
| **Block date computation** | All tables | `block_timestamp::date as block_date` |
| **Gas price conversion** | Transactions (Flipside) | `gas_price * 1e9` (Gwei→Wei) |
| **Row hashing** | All tables | `md5(concat_ws('|', ...))` on mutable fields |
| **Chain metadata** | All tables | Cross join to `gold_chains_metadata` |
| **Column renaming** | Various | `tx_hash` → `transaction_hash`, etc. |
| **Override columns** | Events only | `has_override`, `override_event_type`, `override_decoded_log` (NULL placeholders) |

**Search for missing transformations:**

```bash
# Check address normalization
grep -L "LOWER(" nextgen_dbt/models/chains/evm/<chain>/flipside/bronze/*.sql

# Check block_date
grep -L "block_date" nextgen_dbt/models/chains/evm/<chain>/flipside/bronze/*.sql

# Check gas price conversion (Flipside only)
grep "gas_price" nextgen_dbt/models/chains/evm/<chain>/flipside/bronze/bronze_<chain>_transactions.sql
```

### Step 3.2: Cross-Chain Bronze Schema Comparison

**Bronze schemas MUST be identical across all chains:**

```bash
# Compare column lists
diff <(grep "as " nextgen_dbt/models/chains/evm/ethereum/flipside/bronze/bronze_ethereum_transactions.sql | sort) \
     <(grep "as " nextgen_dbt/models/chains/evm/<chain>/flipside/bronze/bronze_<chain>_transactions.sql | sort)
```

**If differences exist, verify they are documented and intentional.**

### Step 3.3: Validate Unique Keys

**Check unique_key format consistency:**

| Table | Expected unique_key |
|-------|---------------------|
| blocks | `"block_number"` (string) |
| transactions | `"transaction_hash"` (string) |
| events | `["transaction_hash", "event_index"]` (array) |
| traces | `["transaction_hash", "trace_index"]` (array) |

```bash
grep "unique_key" nextgen_dbt/models/chains/evm/<chain>/flipside/bronze/*.sql
```

---

## Phase 4: Silver Layer Validation

### Step 4.1: Silver Layer Status

**For most chains, Silver is deprecated (direct Bronze→Gold).**

Check if Silver is active or deprecated:

```bash
grep "enabled" nextgen_dbt/models/chains/evm/<chain>/flipside/silver/*.sql
```

**If Silver is ACTIVE (e.g., Ethereum):**
- Verify tack-in data is UNIONed here
- Verify schema matches Bronze output

**If Silver is DEPRECATED:**
- Verify files exist with `enabled=false`
- Verify Gold reads directly from Bronze

### Step 4.2: Cross-Chain Silver/Gold Schema Compatibility

**Run UNION ALL test to verify schema compatibility:**

```sql
-- This must succeed without errors
SELECT * FROM GOLD.ETHEREUM.fact_transactions
UNION ALL
SELECT * FROM GOLD.<CHAIN>.fact_transactions
LIMIT 0;

SELECT * FROM GOLD.ETHEREUM.fact_events
UNION ALL
SELECT * FROM GOLD.<CHAIN>.fact_events
LIMIT 0;

-- Repeat for blocks, traces
```

**If UNION fails:** Schema mismatch exists - fix before proceeding.

---

## Phase 5: Gold Layer Validation

### Step 5.1: Gold Configuration Check

```bash
grep -E "materialized|unique_key|incremental_strategy|snowflake_warehouse" \
  nextgen_dbt/models/chains/evm/<chain>/flipside/gold/*.sql
```

**Verify:**
- [ ] `materialized="incremental"`
- [ ] `incremental_strategy="merge"`
- [ ] `cluster_by=["block_date"]`
- [ ] Warehouse uses chain-specific names (e.g., `NEXTGEN_<CHAIN>_SMALL`)
- [ ] `pre_hook` uses `dynamic_warehouse_prehook()` macro

### Step 5.2: Warehouse Naming Convention

**Expected pattern:**

```
snowflake_warehouse='NEXTGEN_<CHAIN>_SMALL',
pre_hook=[dynamic_warehouse_prehook('NEXTGEN_<CHAIN>_SMALL', 'NEXTGEN_<CHAIN>_XL')],
```

**Verify warehouses exist:**

```sql
SHOW WAREHOUSES LIKE 'NEXTGEN_<CHAIN>%';
```

### Step 5.3: Business Logic Flags

**Verify Gold layer adds appropriate flags (transactions):**

- [ ] `is_gas_fee` flag present
- [ ] `is_native_transfer_from_tx` flag present
- [ ] Flags match other chains' logic

---

## Phase 6: Schema.yml Validation

### Step 6.1: File Existence Check

```bash
ls nextgen_dbt/models/chains/evm/<chain>/flipside/*/schema.yml
```

**Required files:**
- [ ] `raw/schema.yml`
- [ ] `bronze/schema.yml`
- [ ] `silver/schema.yml` (even if deprecated)
- [ ] `gold/schema.yml`

### Step 6.2: Standard Column Documentation

**Verify standard columns have consistent descriptions:**

| Column | Expected Description Pattern |
|--------|------------------------------|
| `block_number` | "Sequential counter representing the position..." |
| `block_timestamp` | "UTC timestamp when the block was produced..." |
| `block_date` | "Date extracted from block_timestamp..." |
| `transaction_hash` | "Unique 66-character identifier..." |
| `artemis_chain_id` | "Immutable Artemis chain ID..." |
| `source_row_hash` | "MD5 hash of mutable/correctable content fields..." |
| `has_override` (events) | "Boolean indicating if decoded/enriched data is available..." |
| `override_event_type` (events) | "Type identifier for the override..." |
| `override_decoded_log` (events) | "JSON containing the decoded/enriched data..." |

### Step 6.3: Chain-Specific Documentation

**Search for and verify chain-specific logic is documented:**

```bash
grep -i "avalanche\|chain-specific\|null.*not supported\|does not have" \
  nextgen_dbt/models/chains/evm/<chain>/flipside/*/schema.yml
```

**Examples of required documentation:**
- NULL-padded columns (e.g., "EIP-4844 blob columns - NULL for Avalanche")
- Missing features (e.g., "Avalanche does not have Beacon Chain")
- Chain-specific behavior

### Step 6.4: Test Definition Check

**Verify tests are defined:**

```bash
grep -c "tests:" nextgen_dbt/models/chains/evm/<chain>/flipside/*/schema.yml
```

**At minimum, Gold layer should have:**
- Uniqueness tests on primary keys
- Not-null tests on required columns

---

## Phase 7: Project Configuration Validation

### Step 7.1: dbt_project.yml Check

**Verify chain is added to `evm_chains` variable:**

```bash
grep -A5 "<chain>" nextgen_dbt/dbt_project.yml
```

**Expected format:**

```yaml
- name: "<chain>"
  model_ref: "gold_<chain>"
  fact_types: ["blocks", "events", "transactions", "traces"]
```

### Step 7.2: Sources Configuration Check

**Verify sources.yml exists:**

```bash
cat nextgen_dbt/models/chains/evm/<chain>/flipside/raw/<chain>_sources.yml
```

**Verify:**
- [ ] Database name is correct (e.g., `<chain>_flipside`)
- [ ] Schema is correct (e.g., `core`)
- [ ] All required tables listed

---

## Phase 8: Chain Seed Validation

### Step 8.1: Verify Chain Entry Exists

```bash
grep "<chain>" nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv
```

### Step 8.2: Web Research Validation

**For each field, verify against authoritative sources:**

| Field | Validation Source |
|-------|-------------------|
| `chain_id_number` | ChainList.org, block explorer |
| `native_token_symbol` | CoinGecko, block explorer |
| `native_token_decimals` | Token contract, CoinGecko |
| `coingecko_id` | CoinGecko API |
| `block_explorer_url` | Direct verification |
| `settlement_chain_id` (L2s) | Official documentation |
| `tech_stack` (L2s) | Official documentation |

**Web search queries:**

```
<chain> chain id eip155
<chain> native token decimals
<chain> coingecko id
<chain> official block explorer
```

### Step 8.3: Legacy Comparison

**Compare with legacy code if available:**

```bash
grep -r "chain_id\|decimals\|symbol" models/staging/<chain>/
```

---

## Phase 9: Protocol Contracts Validation

### Step 9.1: List All Added Contracts

```bash
grep "<chain>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
```

### Step 9.2: Validate Each Contract

**For each contract address:**

1. **Verify address format:**
   - [ ] Lowercase
   - [ ] 42 characters (0x + 40 hex)

2. **Web research validation:**
   ```
   <address> <chain>scan
   <address> <chain> contract
   ```

3. **Verify against block explorer:**
   - [ ] Contract exists
   - [ ] Token symbol matches
   - [ ] Decimals match (for tokens)
   - [ ] Protocol/issuer identification correct

### Step 9.3: Protocol Code Validation

**For EACH unique protocol_code in added contracts:**

```bash
# Get unique protocol_codes for this chain
grep "<chain>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv | cut -d',' -f1 | sort -u
```

**Verify each protocol exists in protocols_seed:**

```bash
for protocol in <list>; do
  grep "^$protocol," nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv || echo "MISSING: $protocol"
done
```

**If protocol is MISSING:**
1. Add to `protocols_seed.csv` with:
   - `protocol_code` (lowercase, snake_case)
   - `protocol_name` (display name)
   - `protocol_type` (defi_app, bridge, token, etc.)
   - `category_code` (defi, bridge, infrastructure, etc.)
   - CoinGecko ID if available
   - Description, website, social links

### Step 9.4: Contract Classification Validation

**Verify correct classification:**

| contract_type | contract_subtype | asset_class | Example |
|---------------|------------------|-------------|---------|
| `token` | `erc20` | `stablecoin` | USDC |
| `token` | `erc20` | `wrapped_native` | WAVAX |
| `token` | `erc20` | `governance` | UNI |
| `bridge` | `bridge_hot_wallet` | NULL | Avalanche Bridge |
| `treasury` | `treasury` | NULL | Tether Treasury |

---

## Phase 10: Functional Validation

### Step 10.1: Build Test

```bash
# Run test mode build for all layers
dbt run --select chains.evm.<chain>.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.<chain>.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.<chain>.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.<chain>.gold.* --vars '{"test_mode": true}'
```

### Step 10.2: Row Count Comparison

```sql
-- Compare with legacy (if exists)
SELECT 'legacy' as source, COUNT(*) as row_count
FROM PC_DBT_DB.PROD.fact_<chain>_transactions
WHERE block_timestamp >= CURRENT_DATE - 7

UNION ALL

SELECT 'nextgen' as source, COUNT(*) as row_count
FROM GOLD.<CHAIN>.fact_transactions
WHERE block_date >= CURRENT_DATE - 7;
```

**Acceptable variance:** <5% (accounting for timing differences)

### Step 10.3: Data Quality Spot Check

```sql
-- Check for NULL addresses (should be rare)
SELECT COUNT(*) as null_from_count
FROM GOLD.<CHAIN>.fact_transactions
WHERE from_address IS NULL;

-- Check block_date derivation
SELECT COUNT(*) as date_mismatch
FROM GOLD.<CHAIN>.fact_transactions
WHERE block_date != block_timestamp::date;

-- Check address normalization
SELECT COUNT(*) as uppercase_count
FROM GOLD.<CHAIN>.fact_transactions
WHERE from_address != LOWER(from_address);
```

---

## Phase 11: Final Validation Checklist

### Migration Completeness

- [ ] All 4 core models migrated (blocks, transactions, events, traces)
- [ ] Tack-in files identified and integrated (or confirmed none needed)
- [ ] Specialty models inventoried for future work

### Schema Alignment

- [ ] RAW schema matches source (no transformations)
- [ ] Bronze schema matches other chains
- [ ] Silver schema matches other chains (or deprecated correctly)
- [ ] Gold schema enables UNION ALL with other chains

### Configuration

- [ ] Chain added to `dbt_project.yml`
- [ ] Warehouses exist and are correctly referenced
- [ ] `pre_hook` uses dynamic warehouse pattern

### Documentation

- [ ] All schema.yml files present
- [ ] Standard columns documented
- [ ] Chain-specific logic documented
- [ ] NULL-padded columns explained

### Dimension Tables

- [ ] Chain added to `chains_seed.csv`
- [ ] Chain metadata verified via web research
- [ ] Contract addresses added to `protocol_contracts_seed.csv`
- [ ] All protocol_codes exist in `protocols_seed.csv`

### Functional

- [ ] All layers build successfully with `--vars '{"test_mode": true}'`
- [ ] Row counts reasonable vs legacy
- [ ] Data quality checks pass

### GitHub Integration

- [ ] Validation report committed and pushed
- [ ] PR commented (if on feature branch) OR validation PR created (if on main)

---

## Validation Report Output

**Save validation reports to:** `nextgen_dbt/documentation/migration_validation_reports/`

**Filename format:** `<chain>_migration_validation_report.md`

**Example:** `nextgen_dbt/documentation/migration_validation_reports/avalanche_migration_validation_report.md`

After completing validation, create the report file using the template below. This provides a permanent record of the validation status and any issues found.

---

## Validation Report Template

```markdown
# Chain Migration Validation Report: <CHAIN>

## Summary
- **Migration Date:** YYYY-MM-DD
- **Validator:** @username
- **Status:** PASS / FAIL / NEEDS REVIEW

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | ✅/❌ | |
| 2. Source Schema | ✅/❌ | |
| 3. Bronze Layer | ✅/❌ | |
| 4. Silver Layer | ✅/❌ | |
| 5. Gold Layer | ✅/❌ | |
| 6. Schema.yml | ✅/❌ | |
| 7. Project Config | ✅/❌ | |
| 8. Chain Seed | ✅/❌ | |
| 9. Protocol Contracts | ✅/❌ | |
| 10. Functional | ✅/❌ | |
| 11. GitHub Integration | ✅/❌ | |

## Issues Found
1. [SEVERITY] Description
2. ...

## Recommendations
1. ...

## Unmigrated Models (for tracking)
- fact_<chain>_stablecoin_transfers.sql
- ...
```

---

## Quick Reference: Common Issues

| Issue | Symptom | Fix |
|-------|---------|-----|
| Missing column in source | `invalid identifier` error | NULL-pad in Bronze, not RAW |
| Warehouse not found | `Object does not exist` error | Create warehouse or use existing |
| Schema mismatch | UNION ALL fails | Align column order and types |
| Wrong unique_key format | Inconsistent with other chains | String for single key, array for composite |
| Missing gas conversion | Gas prices 1e9x too small | Add `* 1e9` in Bronze |
| Missing address normalization | Uppercase addresses | Add `LOWER()` in Bronze |
| Missing protocol in seed | FK violation potential | Add to `protocols_seed.csv` |

---

## Phase 12: GitHub Integration

After completing validation and creating the report, update GitHub with findings.

### Step 12.1: Determine Git Context

```bash
# Check current branch
CURRENT_BRANCH=$(git branch --show-current)
echo "Current branch: $CURRENT_BRANCH"

# Check for uncommitted changes (validation report)
git status --short
```

### Step 12.2: Commit Validation Report

If the validation report was created:

```bash
# Stage and commit the validation report
git add nextgen_dbt/documentation/migration_validation_reports/<chain>_migration_validation_report.md

git commit -m "$(cat <<'EOF'
docs: add <chain> migration validation report

Comprehensive validation of <chain> migration from legacy to NextGen DBT:
- All 4 core models migrated (blocks, transactions, events, traces)
- Schema compatibility verified with other chains
- Chain seed verified via web research
- [Add any notable findings]

Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>
EOF
)"

git push
```

### Step 12.3: GitHub Update (Branch-Aware)

**Determine the appropriate action based on current branch:**

#### If on a feature branch (not main/master):

```bash
# Check if PR exists for this branch
PR_JSON=$(gh pr list --head "$CURRENT_BRANCH" --json number,title,url --limit 1)
PR_NUMBER=$(echo "$PR_JSON" | jq -r '.[0].number // empty')

if [ -n "$PR_NUMBER" ]; then
    echo "Found PR #$PR_NUMBER - will comment with validation findings"
    # Comment on the existing PR (see Step 12.4)
else
    echo "No PR found for branch $CURRENT_BRANCH"
    echo "Create a PR first, or push and create one now"
fi
```

#### If on main branch:

```bash
# Create a new branch for the validation report
VALIDATION_BRANCH="docs/validate-<chain>-migration-$(date +%Y%m%d)"
git checkout -b "$VALIDATION_BRANCH"
git push -u origin "$VALIDATION_BRANCH"

# Create a PR for the validation
gh pr create \
    --title "docs: add <chain> migration validation report" \
    --body "$(cat <<'EOF'
## Summary
- Automated validation of <chain> NextGen migration
- Created validation report documenting all 11 phases

## Validation Status
**[PASS/FAIL/NEEDS REVIEW]**

## Key Findings
[Summarize findings here]

---
🤖 Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

### Step 12.4: PR Comment Template

When commenting on an existing PR, use this structure:

```bash
gh pr comment $PR_NUMBER --body "$(cat <<'EOF'
## Migration Validation Report

**Status: ✅ PASS / ❌ FAIL / ⚠️ NEEDS REVIEW**

I've completed a comprehensive validation of the <CHAIN> migration across all 11 phases:

| Phase | Result |
|-------|--------|
| 1. Legacy Completeness | ✅/❌ |
| 2. Source Schema | ✅/❌ |
| 3. Bronze Layer | ✅/❌ |
| 4. Silver Layer | ✅/❌ |
| 5. Gold Layer | ✅/❌ |
| 6. Schema.yml | ✅/❌ |
| 7. Project Config | ✅/❌ |
| 8. Chain Seed | ✅/❌ |
| 9. Protocol Contracts | ✅/❌ |
| 10. Functional | ✅/❌/⚠️ |

### Key Findings

**Models Migrated:**
- `gold_<chain>_blocks`
- `gold_<chain>_transactions`
- `gold_<chain>_events`
- `gold_<chain>_traces`

**Specialty Models NOT Migrated (expected):**
- [List specialty models]

### Architecture Notes
- [Silver layer status]
- [Cross-chain compatibility status]
- [Chain seed verification source]

### Recommended Post-Merge Testing
```bash
cd ~/Projects/dbt/nextgen_dbt && source syncenv
dbt run --select chains.evm.<chain>.<provider>.* --vars '{"test_mode": true}'
dbt test --select chains.evm.<chain>.<provider>.*
```

Full validation report committed: `nextgen_dbt/documentation/migration_validation_reports/<chain>_migration_validation_report.md`
EOF
)"
```

### Step 12.5: Decision Logic Summary

| Current Branch | PR Exists? | Action |
|---------------|------------|--------|
| Feature branch | Yes | Comment on existing PR with findings |
| Feature branch | No | Prompt to create PR first, or create one |
| main/master | N/A | Create new branch + PR for validation report |

**Important:** Always commit and push the validation report before commenting or creating a PR, so the report is included in the PR/branch.
