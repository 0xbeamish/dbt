---
name: onboard-nextgen-chain
description: Use when onboarding a new EVM chain end-to-end — orchestrates 20 stages from metadata research through native-transfers validation, with auto-detection of current state and exit points between stages.
---

# Onboard NextGen Chain

End-to-end orchestrator for EVM chain onboarding. Detects current state, presents a dashboard, and executes stage runbooks in sequence. Most stages are inline runbook docs (`stage-NN-*.md` in this same directory); stage 4 invokes the standalone `update-schema-files` skill via the Skill tool because that skill is generic across non-chain models as well.

## Arguments

- `chain` (required): Chain name (lowercase, e.g., `monad`)
- `--stage <N | descriptor>` (optional): Start execution at a specific stage. Two invocation modes; both accepted by the same flag:
  - **Explicit stage number** — `--stage 11` → Stage 11 (materialize-decoded-events-for-chain)
  - **Semantic descriptor** — fuzzy match against stage names, skill names, or short descriptions. Examples:
    - `--stage "stablecoin"` → Stage 2.5 (expand-stablecoin-universe)
    - `--stage "decoded events"` → Stage 11
    - `--stage "combined evm"` → Stage 8 (configure-chain-for-combined-evm)
    - `--stage validate-token` → Stage 14 (validate-token-transfers-for-chain)
    - `--stage "address balances"` → Stage 15 (configure-address-balances-for-chain)
    - `--stage "native transfers"` → Stage 18 (configure-native-transfers-for-chain)

  When the descriptor form matches, confirm with the user before continuing: `"Starting from Stage 11: Materialize decoded events. Correct? (y/n)"`. Treat all stages BEFORE the matched stage as DONE regardless of actual state.

  `--from <descriptor>` is accepted as a back-compat alias for `--stage` (older runbook docs may use the old name); behavior is identical.

## Stage Map

Each stage's guidance lives in a sibling `stage-NN-*.md` doc in this same skill directory. Two stages delegate to external standalone skills via the Skill tool: stage 2.5 (`expand-stablecoin-universe`) and stage 4 (`update-schema-files`). Both of those skills are useful outside the onboarding flow — `expand-stablecoin-universe` is re-runnable retroactively on already-onboarded chains; `update-schema-files` is generic across non-chain models (Chris ratify in tg 6682). The orchestrator reads the relevant stage doc inline for folded stages, and invokes the external skill for 2.5 and 4.

| #  | Stage doc | Action |
|----|---|---|
| 1  | [`stage-01-research-chain-metadata.md`](stage-01-research-chain-metadata.md) | Web research for chain identity, tokens, contracts |
| 2  | [`stage-02-setup-chain-prerequisites.md`](stage-02-setup-chain-prerequisites.md) | Seeds, config, dbt_project.yml, groups, warehouses |
| 2.5 | [`stage-02_5-expand-stablecoin-universe.md`](stage-02_5-expand-stablecoin-universe.md) — invokes `expand-stablecoin-universe` via Skill tool | Translate legacy stablecoin premint + bridge addresses into nextgen crosswalk rows (skipped when chain has `is_stablecoin_supported=FALSE`) |
| 3  | [`stage-03-add-chain-to-medallion.md`](stage-03-add-chain-to-medallion.md) | Write RAW, Bronze, Silver, Gold SQL files |
| 4  | external skill — invoke `update-schema-files` via Skill tool | Generate schema.yml from models (generic; not chain-specific) |
| 5  | [`stage-05-size-chain-warehouses.md`](stage-05-size-chain-warehouses.md) | Recommend warehouse sizes from source row counts |
| 6  | [`stage-06-materialize-chain.md`](stage-06-materialize-chain.md) | Run dbt for per-chain models |
| 7  | [`stage-07-validate-chain-materialization.md`](stage-07-validate-chain-materialization.md) | Compile check, UNION ALL compat, consistency |
|    | **--- PR boundary ---** | **Merge code, Dagster picks up Gold models** |
| 8  | [`stage-08-configure-chain-for-combined-evm.md`](stage-08-configure-chain-for-combined-evm.md) | Update `enabled_facts` in config |
| 9  | [`stage-09-materialize-combined-evm-for-chain.md`](stage-09-materialize-combined-evm-for-chain.md) | Run unified `fact_evm_*` models |
| 10 | [`stage-10-validate-combined-evm-for-chain.md`](stage-10-validate-combined-evm-for-chain.md) | Gold vs unified row count comparison |
| 11 | [`stage-11-materialize-decoded-events-for-chain.md`](stage-11-materialize-decoded-events-for-chain.md) | Run `fact_evm_decoded_events` |
| 12 | [`stage-12-validate-decoded-events-for-chain.md`](stage-12-validate-decoded-events-for-chain.md) | Validate decoded events output |
| 13 | [`stage-13-materialize-token-transfers-for-chain.md`](stage-13-materialize-token-transfers-for-chain.md) | Run `fact_evm_token_transfers` |
| 14 | [`stage-14-validate-token-transfers-for-chain.md`](stage-14-validate-token-transfers-for-chain.md) | Validate token transfers output |
| 15 | [`stage-15-configure-address-balances-for-chain.md`](stage-15-configure-address-balances-for-chain.md) | Update gate macro in config |
| 16 | [`stage-16-materialize-address-balances-for-chain.md`](stage-16-materialize-address-balances-for-chain.md) | Run `fact_evm_address_balances` |
| 17 | [`stage-17-validate-address-balances-for-chain.md`](stage-17-validate-address-balances-for-chain.md) | Validate address balances output |
| 18 | [`stage-18-configure-native-transfers-for-chain.md`](stage-18-configure-native-transfers-for-chain.md) | Update `native_transfers_enabled_chains()` gate |
| 19 | [`stage-19-materialize-native-transfers-for-chain.md`](stage-19-materialize-native-transfers-for-chain.md) | Run `fact_evm_native_transfers` |
| 20 | [`stage-20-validate-native-transfers-for-chain.md`](stage-20-validate-native-transfers-for-chain.md) | Base + P2P validation (pricing, sources, EOA, legacy) |

### Cross-cutting utility docs

Two recovery/audit docs in this same directory, referenced from multiple stages:

- [`utility-audit-chain-metadata-cgids.md`](utility-audit-chain-metadata-cgids.md) — audit CoinGecko cgid mappings for a chain
- [`utility-reset-metadata-recency-chains.md`](utility-reset-metadata-recency-chains.md) — reset metadata-recency watermarks (recovery)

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

**Stage 2.5 (Stablecoin universe expanded):** Crosswalk has rows for the chain — OR — chain is not stablecoin-supported (auto-SKIP).
```sql
-- If is_stablecoin_supported=FALSE in chains_seed.csv for this chain, mark SKIPPED.
-- Otherwise:
SELECT COUNT(*) AS n
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS
WHERE chain = '<chain>'
  AND (active_to IS NULL OR active_to > CURRENT_DATE)
LIMIT 10;
-- n > 0 → DONE; n = 0 → READY (presence check, not completeness — user can re-invoke for delta refresh)
-- Note: the crosswalk doesn't carry an is_current flag (no SCD2 here); temporal validity is via active_from/active_to.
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
| 2.5| Expand stablecoin universe          | <status>|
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

If `--stage` (or `--from`) was passed, fuzzy-match the input against stage numbers, skill names, and action descriptions. Confirm the match with the user, then treat all stages before the matched stage as DONE regardless of actual state.

### Step 3: Execute Stages

Starting from the first READY stage:

1. Announce: `Starting Stage N: <description>`
2. Execute the stage:
   - **For folded stages** (1, 2, 3, 5-20): read the matching `stage-NN-*.md` doc in this same skill directory and execute the commands described there with the chain name interpolated. No sub-Skill invocation.
   - **For external-skill stages** (2.5 and 4): invoke the external skill via the Skill tool — `Skill(skill="expand-stablecoin-universe", args="<chain>")` for stage 2.5, or `Skill(skill="update-schema-files", args="<chain>")` for stage 4. The external skill runs in its own context; the orchestrator surfaces its result.
3. After execution completes, re-check the DONE condition for this stage
4. **PR boundary check:** If completing stage 7, flag:
   > "Stages 1-7 complete. This is a natural PR boundary — the code changes should be committed, pushed, and merged before continuing. Stages 8+ operate on production Snowflake tables. Continue now, or exit and resume later with `/onboard-nextgen-chain <chain> --stage 8`?"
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

To resume: /onboard-nextgen-chain <chain> --stage "decoded events"
```

## Key Rules

- The orchestrator does NOT contain business logic — each stage runbook (`stage-NN-*.md`) or external skill (stages 2.5, 4) carries its own logic
- State detection queries should be fast (metadata/information_schema, grep on files)
- Always ask before proceeding to the next stage
- Flag the PR boundary between stages 7 and 8
- For folded stages (1, 2, 3, 5-20): read the matching `stage-NN-*.md` doc inline; do NOT use the Skill tool
- For external-skill stages (2.5, 4): invoke the standalone skill via the Skill tool — these skills also serve non-onboarding flows (`expand-stablecoin-universe` re-runs retroactively on already-onboarded chains; `update-schema-files` is generic across non-chain models) so they stay standalone
- If a stage execution fails, report the error and ask the user how to proceed (retry, skip, exit)
- Use `/snowflake-query` skill for all SQL queries
- Use `/dbt` skill for all dbt commands
