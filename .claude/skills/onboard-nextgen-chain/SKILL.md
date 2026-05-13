---
name: onboard-nextgen-chain
description: Use when onboarding a new EVM chain end-to-end — orchestrates 20 stages from metadata research through native-transfers validation, with auto-detection of current state and exit points between stages.
---

# Onboard NextGen Chain

End-to-end orchestrator for EVM chain onboarding. Detects current state, presents a dashboard, and invokes stage skills in sequence.

## Arguments

- `chain` (required): Chain name (lowercase, e.g., `monad`)
- `--from <description>` (optional): Start from a specific stage. Accepts fuzzy matching against stage names, skill names, or descriptions. Examples:
  - `--from "decoded events"` → Stage 11 (materialize-decoded-events-for-chain)
  - `--from "combined evm"` → Stage 8 (configure-chain-for-combined-evm)
  - `--from validate-token` → Stage 14 (validate-token-transfers-for-chain)
  - `--from "address balances"` → Stage 15 (configure-address-balances-for-chain)
  - `--from "native transfers"` → Stage 18 (configure-native-transfers-for-chain)
  - `--from 11` → Stage 11 (numeric still works)

  When matching, confirm with the user: "Starting from Stage 11: Materialize decoded events. Correct?"

## Stage Map

| #  | Skill                                    | Action                                            |
|----|------------------------------------------|---------------------------------------------------|
| 1  | `/research-chain-metadata`               | Web research for chain identity, tokens, contracts |
| 2  | `/setup-chain-prerequisites`             | Seeds, config, dbt_project.yml, groups, warehouses |
| 3  | `/add-chain-to-medallion`                | Write RAW, Bronze, Silver, Gold SQL files          |
| 4  | `/update-schema-files`                   | Generate schema.yml from models                    |
| 5  | `/size-chain-warehouses`                 | Recommend warehouse sizes from source row counts   |
| 6  | `/materialize-chain`                     | Run dbt for per-chain models                       |
| 7  | `/validate-chain-materialization`        | Compile check, UNION ALL compat, consistency       |
|    | **--- PR boundary ---**                  | **Merge code, Dagster picks up Gold models**       |
| 8  | `/configure-chain-for-combined-evm`      | Update `enabled_facts` in config                   |
| 9  | `/materialize-combined-evm-for-chain`    | Run unified `fact_evm_*` models                    |
| 10 | `/validate-combined-evm-for-chain`       | Gold vs unified row count comparison               |
| 11 | `/materialize-decoded-events-for-chain`  | Run `fact_evm_decoded_events`                      |
| 12 | `/validate-decoded-events-for-chain`     | Validate decoded events output                     |
| 13 | `/materialize-token-transfers-for-chain` | Run `fact_evm_token_transfers`                     |
| 14 | `/validate-token-transfers-for-chain`    | Validate token transfers output                    |
| 15 | `/configure-address-balances-for-chain`  | Update gate macro in config                        |
| 16 | `/materialize-address-balances-for-chain`| Run `fact_evm_address_balances`                    |
| 17 | `/validate-address-balances-for-chain`   | Validate address balances output                   |
| 18 | `/configure-native-transfers-for-chain`  | Update `native_transfers_enabled_chains()` gate     |
| 19 | `/materialize-native-transfers-for-chain`| Run `fact_evm_native_transfers`                    |
| 20 | `/validate-native-transfers-for-chain`   | Base + P2P validation (pricing, sources, EOA, legacy) |

## Workflow

### Step 1: Detect Current State

For the given chain, check each stage's DONE condition:

**Stage 1 (Research):** Chain exists in `chains_seed.csv` with non-empty `coingecko_id`
```bash
grep "<chain>" nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv
```

**Stage 2 (Prerequisites):** Chain exists in `evm_chains_config.sql` AND `dbt_project.yml` AND `_groups.yml`
```bash
grep "'<chain>'" nextgen_dbt/macros/config/evm_chains_config.sql
grep "<chain>:" nextgen_dbt/dbt_project.yml
grep "name: <chain>" nextgen_dbt/models/_groups.yml
```

**Stage 3 (Medallion models):** Gold model files exist
```bash
ls nextgen_dbt/models/chains/evm/<chain>/*/gold/*.sql 2>/dev/null
```

**Stage 4 (Schema files):** schema.yml exists in each layer
```bash
ls nextgen_dbt/models/chains/evm/<chain>/*/*/schema.yml 2>/dev/null
```

**Stage 5 (Warehouse sizing):** Check if Bronze models reference chain-specific warehouses
```bash
grep "snowflake_warehouse" nextgen_dbt/models/chains/evm/<chain>/*/bronze/*.sql 2>/dev/null
```

**Stage 6 (Materialized):** Gold tables exist in Snowflake with data
```sql
SELECT table_name, row_count
FROM GOLD.INFORMATION_SCHEMA.TABLES
WHERE table_schema = '<CHAIN_UPPER>'
LIMIT 10;
```

**Stage 7 (Validated):** Validation report exists
```bash
ls nextgen_dbt/documentation/migration_validation_reports/chains/<chain>_migration_report.md 2>/dev/null
```

**Stage 8 (Configured for combined EVM):** `enabled_facts` is non-empty in config
```bash
grep -A1 "'<chain>'" nextgen_dbt/macros/config/evm_chains_config.sql | grep "enabled_facts"
```

**Stages 9-10 (Combined EVM materialized + validated):** Unified tables have rows
```sql
SELECT 'events' as fact_type, COUNT(*) as cnt FROM GOLD.EVM.FACT_EVENTS WHERE chain = '<chain>'
UNION ALL SELECT 'blocks', COUNT(*) FROM GOLD.EVM.FACT_BLOCKS WHERE chain = '<chain>'
UNION ALL SELECT 'transactions', COUNT(*) FROM GOLD.EVM.FACT_TRANSACTIONS WHERE chain = '<chain>'
LIMIT 10;
```

**Stage 11-12 (Decoded events):** Decoded events table has rows
```sql
SELECT COUNT(*) as cnt FROM GOLD.EVM.DECODED_EVENTS WHERE chain = '<chain>' LIMIT 1;
```

**Stage 13-14 (Token transfers):** Token transfers table has rows
```sql
SELECT COUNT(*) as cnt FROM GOLD.EVM.TOKEN_TRANSFERS WHERE chain = '<chain>' LIMIT 1;
```

**Stage 15 (Configured for address balances):** Chain in gate macro
```bash
grep "'<chain>'" nextgen_dbt/macros/config/evm_chains_config.sql
```
Then check if the chain appears inside the `address_balances_enabled_chains()` macro.

**Stage 16-17 (Address balances):** Address balances table has rows
```sql
SELECT COUNT(*) as cnt FROM GOLD.EVM.ADDRESS_BALANCES WHERE chain = '<chain>' LIMIT 1;
```

**Stage 18 (Configured for native transfers):** Chain in native_transfers gate macro
```bash
grep -A 2 "native_transfers_enabled_chains" nextgen_dbt/macros/config/evm_chains_config.sql | grep "'<chain>'"
```

**Stage 19-20 (Native transfers materialized + validated):** Base + labeled view have rows
```sql
SELECT COUNT(*) as cnt FROM CORE.EVM.NATIVE_TRANSFERS WHERE chain = '<chain>' LIMIT 1;
SELECT COUNT(*) as cnt FROM GOLD.EVM.VW_NATIVE_TRANSFERS_LABELED WHERE chain = '<chain>' AND block_date >= CURRENT_DATE - 7 LIMIT 1;
```

### Step 2: Present Dashboard

```
## Onboard NextGen Chain: <chain>

| #  | Stage                              | Status  |
|----|------------------------------------|---------|
| 1  | Research chain metadata             | <status>|
| 2  | Setup prerequisites                 | <status>|
| 3  | Create medallion models             | <status>|
| 4  | Generate schema files               | <status>|
| 5  | Size warehouses                     | <status>|
| 6  | Materialize in Snowflake            | <status>|
| 7  | Validate chain materialization      | <status>|
|    | --- PR boundary ---                 |         |
| 8  | Configure combined EVM              | <status>|
| 9  | Materialize combined EVM            | <status>|
| 10 | Validate combined EVM               | <status>|
| 11 | Materialize decoded events          | <status>|
| 12 | Validate decoded events             | <status>|
| 13 | Materialize token transfers         | <status>|
| 14 | Validate token transfers            | <status>|
| 15 | Configure address balances          | <status>|
| 16 | Materialize address balances        | <status>|
| 17 | Validate address balances           | <status>|
| 18 | Configure native transfers          | <status>|
| 19 | Materialize native transfers        | <status>|
| 20 | Validate native transfers (base+P2P)| <status>|
```

Status values:
- **DONE** — stage completed (condition met)
- **READY** — predecessor done, this stage can run
- **BLOCKED** — predecessor not done
- **SKIPPED** — user chose to skip

If `--from` was passed, fuzzy-match the input against stage numbers, skill names, and action descriptions. Confirm the match with the user, then treat all stages before the matched stage as DONE regardless of actual state.

### Step 3: Execute Stages

Starting from the first READY stage:

1. Announce: `Starting Stage N: <description>`
2. Invoke the stage skill with the chain name as argument
3. After skill completes, re-check the DONE condition for this stage
4. **PR boundary check:** If completing stage 7, flag:
   > "Stages 1-7 complete. This is a natural PR boundary — the code changes should be committed, pushed, and merged before continuing. Stages 8+ operate on production Snowflake tables. Continue now, or exit and resume later with `/onboard-nextgen-chain <chain> --from 8`?"
5. Ask: `Continue to Stage N+1: <description>? (y/n/skip)`
   - **y**: proceed to next stage
   - **n**: exit orchestrator, report progress
   - **skip**: mark stage as SKIPPED, advance to next

### Step 4: Final Report

When the user exits or all stages complete:

```
## Onboard NextGen Chain: <chain> — Progress Report

Completed: Stages 1-10
Next: Stage 11 (Materialize decoded events)

To resume: /onboard-nextgen-chain <chain> --from "decoded events"
```

## Key Rules

- The orchestrator does NOT contain business logic — each stage skill handles its own logic
- State detection queries should be fast (metadata/information_schema, grep on files)
- Always ask before proceeding to the next stage
- Flag the PR boundary between stages 7 and 8
- If a stage skill fails, report the error and ask the user how to proceed (retry, skip, exit)
- Use `/snowflake-query` skill for all SQL queries
- Use `/dbt` skill for all dbt commands
