# Adding New Stablecoin(s) (End-to-End Guide)

This document defines the **complete workflow** for adding one or more stablecoins to the Artemis stack, from **dbt ingestion** through **backend service integration** and **Iceberg generation**.

---

## 🤖 For AI Agents Executing This Workflow

**This guide is designed to be executed by an AI agent (e.g., Cursor AI, Claude) with human oversight.**

### Execution Model:
1. **Agent prompts user** for intake data at the beginning
2. **Agent executes** file modifications, config generation, and job commands
3. **User validates** at checkpoints by running SQL queries in Snowflake
4. **Agent pauses** at validation checkpoints and waits for user confirmation before proceeding
5. **Agent troubleshoots** with user if validation fails

### User Interaction Points:
- **Start:** Provide stablecoin intake data
- **Checkpoints:** Validate data in Snowflake at specified points
- **Troubleshooting:** Assist if jobs fail or validation doesn't pass

---

## Important Notes

**Before executing *any* steps in this document:**
- The **Pre-Execution User Intake** section below must be fully completed
- The **Prerequisites** must be verified
- All downstream steps assume these inputs are correct and final

---

## Prerequisites (Before Starting)

Ensure the following exist in Snowflake **before** starting this workflow:

- [ ] Snowflake databases created for all stablecoins: `{symbol}` (e.g., `jupusd`)
- [ ] Snowflake warehouses created for all stablecoins: `{SYMBOL}` (e.g., `JUPUSD`)

---

## Pre-Execution User Intake (Required)

**Agent Instruction:** Prompt the user to provide the following information for all stablecoins they want to add. You can ask for this data in any format the user prefers (table, list, JSON, Q&A).

**Required Information Per Stablecoin:**
1. Symbol (e.g., jupUSD)
2. Lowercase symbol (e.g., jupusd)
3. Chain (e.g., solana, ethereum, base)
4. Contract Address (full address)
5. Decimals (e.g., 6, 18)
6. Initial Supply (usually 0)
7. CoinGecko ID (or use format: `placeholder-{lowercase_symbol}`)
8. Pegged Currency (ISO code: usd, eur, jpy, etc.)

**After collecting data, present it in this table format for user confirmation:**

| # | Symbol | Lowercase | Chain    | Contract Address | Decimals | Initial Supply | CoinGecko ID | Pegged Currency |
|---|--------|-----------|----------|------------------|----------|----------------|--------------|-----------------|
| 1 | jupUSD | jupusd    | solana   | JuprjznTr...     | 6        | 0              | jupusd       | usd             |
| 2 | newUSD | newusd    | base     | 0x123...         | 18       | 0              | placeholder-newusd | usd   |
| 3 | eurUSD | eurusd    | ethereum | 0xabc...         | 18       | 0              | placeholder-eurusd | eur   |

**Notes:**
- For stablecoins without a CoinGecko ID, use format: `placeholder-{lowercase_symbol}`
- Pegged currency should be the ISO currency code (usd, eur, jpy, etc.)
- Add as many rows as needed for all stablecoins being added

**Agent Instruction:** After presenting the table, ask the user:
- "Does this look correct? Type 'yes' to proceed or tell me what needs to be changed."
- Once confirmed, verify prerequisites with the user before proceeding to Part 1

---

## Job Dependency Flow

```
┌─────────────────────────────────────────────────────┐
│         Chain-Specific Jobs (Parallel)              │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────┐  │
│  │ Solana Job   │  │ Ethereum Job │  │ Base Job │  │
│  └──────┬───────┘  └──────┬───────┘  └─────┬────┘  │
└─────────┼──────────────────┼─────────────────┼──────┘
          └──────────────────┼─────────────────┘
                             ▼
                ┌────────────────────────┐
                │ Silver/Gold Job        │
                │ (Sequential - Wait)    │
                └───────────┬────────────┘
                            ▼
                ┌────────────────────────┐
                │ Agg Breakdown Job      │
                │ (Sequential - Wait)    │
                └───────────┬────────────┘
                            │
                ┌───────────┴────────────┐
                ▼                        ▼
    ┌───────────────────┐    ┌──────────────────┐
    │ Create Project    │    │ Continue Agg Job │
    │ Structure (3.7)   │    │ Execution        │
    │ - Monitor for     │    └──────────────────┘
    │   agg_daily_*     │
    │   completion      │
    └─────────┬─────────┘
              ▼
    ┌──────────────────┐
    │ Update Metrics   │
    │ Job (3.8)        │
    └─────────┬────────┘
              ▼
    ┌──────────────────┐
    │ Run Iceberg Job  │
    │ (Part 3)         │
    └──────────────────┘
```

---

## Part 1: Add Stablecoin(s) to the dbt Pipeline

### Step 1: Add Stablecoin(s) to the Contracts Table

For **each chain** in your intake table, edit the corresponding stablecoin contracts SQL file.

**File pattern:**

```
dbt/models/staging/{chain}/fact_{chain}_stablecoin_contracts.sql
```

**Examples:**
- `dbt/models/staging/solana/fact_solana_stablecoin_contracts.sql`
- `dbt/models/staging/ethereum/fact_ethereum_stablecoin_contracts.sql`
- `dbt/models/staging/base/fact_base_stablecoin_contracts.sql`

**Row format:**

```sql
('SYMBOL', 'CONTRACT_ADDRESS', DECIMALS, 'COINGECKO_ID', INITIAL_SUPPLY)
```

**Example (jupUSD on Solana):**

```sql
('jupUSD', 'JuprjznTrTSp2UFa3ZBUFgwdAmtZCq4MQCwysN55USD', 6, 'jupusd', 0)
```

**Example (no CoinGecko ID):**

```sql
('newUSD', '0x123456789abcdef', 18, 'placeholder-newusd', 0)
```

---

### Step 2: Generate Configuration Files

**All YAML configuration files must be created fresh for each run of this workflow.**

**All YAML configuration files must be created fresh for each run of this workflow.**

The agent should create the following config files based on the intake table data:

#### Chain-Specific Configs

**Location:** `/Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/{chain}_stablecoin_config.yaml`

For **each unique chain** in the intake table, create a config file named `{chain}_stablecoin_config.yaml`.

**If 1 stablecoin on the chain**, use this format:

```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      contract_address: "CONTRACT_ADDRESS_HERE"
resources: {}
```

**If 2+ stablecoins on the same chain**, use this format:

```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      list_stablecoin_address:
        - 'CONTRACT_ADDRESS_1'
        - 'CONTRACT_ADDRESS_2'
        - 'CONTRACT_ADDRESS_N'
resources: {}
```

**Example:** For the intake table shown above with jupUSD on Solana, newUSD on Base, and eurUSD on Ethereum, create:

1. `/Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/solana_stablecoin_config.yaml`:
```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      contract_address: "JuprjznTrTSp2UFa3ZBUFgwdAmtZCq4MQCwysN55USD"
resources: {}
```

2. `/Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/base_stablecoin_config.yaml`:
```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      contract_address: "0x123456789abcdef"
resources: {}
```

3. `/Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/ethereum_stablecoin_config.yaml`:
```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      contract_address: "0xabcdef123456789"
resources: {}
```

---

#### Silver/Gold Config

**Location:** `/Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/silver_gold_config.yaml`

This config should contain **ALL contract addresses** from **ALL chains** in the intake table:

```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      list_stablecoin_address:
        - 'ALL_CONTRACT_ADDRESS_1'
        - 'ALL_CONTRACT_ADDRESS_2'
        - 'ALL_CONTRACT_ADDRESS_N'
resources: {}
```

**Example:** Using the intake table above:
```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      list_stablecoin_address:
        - 'JuprjznTrTSp2UFa3ZBUFgwdAmtZCq4MQCwysN55USD'  # jupUSD/Solana
        - '0x123456789abcdef'                           # newUSD/Base
        - '0xabcdef123456789'                           # eurUSD/Ethereum
resources: {}
```

---

#### Aggregation Breakdown Config

**Location:** `/Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/agg_breakdown_config.yaml`

This config should also contain **ALL contract addresses** from **ALL chains** (same as silver/gold):

```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      list_stablecoin_address:
        - 'ALL_CONTRACT_ADDRESS_1'
        - 'ALL_CONTRACT_ADDRESS_2'
        - 'ALL_CONTRACT_ADDRESS_N'
resources: {}
```

**Example:** Using the intake table above:
```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      list_stablecoin_address:
        - 'JuprjznTrTSp2UFa3ZBUFgwdAmtZCq4MQCwysN55USD'  # jupUSD/Solana
        - '0x123456789abcdef'                           # newUSD/Base
        - '0xabcdef123456789'                           # eurUSD/Ethereum
resources: {}
```

---

#### Important Notes

- Do **not** prefix fields with dashes
- Use `full_refresh`, **not** `-full_refresh`
- Chain config format automatically switches between `contract_address` (single) and `list_stablecoin_address` (multiple) based on stablecoin count per chain
- `silver_gold_config.yaml` and `agg_breakdown_config.yaml` always use `list_stablecoin_address`

**Verification:** After creating all configs, verify that:
- One config file exists for each unique chain in the intake table
- `silver_gold_config.yaml` and `agg_breakdown_config.yaml` exist
- All contract addresses from the intake table appear in the appropriate config files

---

### Step 3: Run the Dagster Jobs

#### 3.1 Navigate to `gokustats-back-end`

```bash
cd /Users/akhilvajjhala/DuneAnalytics/dex_trades/gokustats-back-end
```

#### 3.2 Sign in to 1Password (Artemis Analytics)

```bash
eval $(op signin --account artemisxyz.1password.com)
```

Approve the authentication prompt when it appears.

#### 3.3 Execute Chain-Specific Jobs (Parallel)

For each chain with new stablecoins, execute the corresponding job. **These can run in parallel.**

**Single chain example:**

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j {chain}_stablecoin_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/{chain}_stablecoin_config.yaml
```

**Multi-chain parallel execution example (3 chains):**

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID

# Run all chain jobs in parallel
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j solana_stablecoin_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/solana_stablecoin_config.yaml &

dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j base_stablecoin_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/base_stablecoin_config.yaml &

dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j ethereum_stablecoin_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/ethereum_stablecoin_config.yaml &

# Wait for all to complete before proceeding
wait
```

**Note:** `unset AWS_ACCESS_KEY_ID` is required because `syncenv` sets this variable and can cause failures.

**Available chain jobs:**
- `solana_stablecoin_job`
- `ethereum_stablecoin_job`
- `base_stablecoin_job`
- `polygon_stablecoin_job`
- `arbitrum_stablecoin_job`
- `optimism_stablecoin_job`
- `avalanche_stablecoin_job`
- `bsc_stablecoin_job`
- `tron_stablecoin_job`
- `ton_stablecoin_job`
- `sui_stablecoin_job`
- `aptos_stablecoin_job`
- `celo_stablecoin_job`
- `mantle_stablecoin_job`
- `kaia_stablecoin_job`
- `ripple_stablecoin_job`
- `stellar_stablecoin_job`
- `sei_stablecoin_job`
- `sonic_stablecoin_job`
- `hyperevm_stablecoin_job`
- `linea_stablecoin_job`

**Expected Output:**

```
Completed successfully
Done. PASS=11 WARN=0 ERROR=0 SKIP=0 TOTAL=11
RUN_SUCCESS - Finished execution of run for "{chain}_stablecoin_job"
```

---

### ⏸️ VALIDATION CHECKPOINT 1

**Agent Instruction:** Pause execution here and prompt the user to validate the data.

**Message to User:**
```
✅ All chain-specific jobs have completed successfully!

⏸️ VALIDATION CHECKPOINT - Manual Verification Required

Before proceeding to the next step, please verify the data in Snowflake.
I cannot access Snowflake directly, so I need you to run these queries and confirm the results.

Please run the following SQL queries in your Snowflake console:
```

**For each chain in the intake table, provide the appropriate validation queries:**

**Example for Solana:**
```sql
-- 1. Verify contract was added
SELECT * FROM fact_solana_stablecoin_contracts WHERE symbol = 'jupUSD';
-- Expected: 1 row returned

-- 2. Verify metrics data exists
SELECT * FROM ez_solana_stablecoin_metrics_by_address_with_labels 
WHERE symbol = 'jupusd' 
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present (10 rows if enough historical data exists)
```

**Example for Base:**
```sql
-- 1. Verify contracts were added
SELECT * FROM fact_base_stablecoin_contracts 
WHERE symbol IN ('newUSD', 'anotherUSD');
-- Expected: 2 rows returned (one for each stablecoin)

-- 2. Verify metrics data exists
SELECT * FROM ez_base_stablecoin_metrics_by_address_with_labels 
WHERE symbol IN ('newusd', 'anotherusd') 
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present for both stablecoins
```

**Agent Instruction:** Wait for user response. Acceptable responses:
- ✅ "validated", "looks good", "all checks pass", or similar → Proceed to Step 3.4
- ❌ "issue found", "problem", "missing data", or similar → Enter troubleshooting mode (see Troubleshooting section)

**If validation fails, ask:**
```
I see there's an issue with the validation. Can you tell me:
1. Which specific query failed?
2. What did you see instead of the expected result?
3. Were there any errors in the Dagster job logs?

This will help me diagnose the problem.
```

---

#### 3.4 Run Silver/Gold Job

**⚠️ Dependency:** Must wait for **ALL chain-specific jobs** to complete first.

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_silver_gold_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/silver_gold_config.yaml
```

---

### ⏸️ VALIDATION CHECKPOINT 2

**Agent Instruction:** Pause execution here and prompt the user to validate the data.

**Message to User:**
```
✅ Silver/Gold job completed successfully!

⏸️ VALIDATION CHECKPOINT - Manual Verification Required

Please run this SQL query in Snowflake to verify the silver layer data:
```

```sql
SELECT * FROM agg_daily_stablecoin_breakdown_with_labels_silver
WHERE symbol IN ('jupusd', 'newusd', 'anotherusd')  -- Use actual symbols from intake
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present for all new stablecoins
```

**Agent Instruction:** Wait for user response:
- ✅ "validated" → Proceed to Step 3.5
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---

#### 3.5 Run Aggregation Breakdown Job

**⚠️ Dependency:** Must wait for `stablecoin_silver_gold_job` to complete.

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_agg_breakdown_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/agg_breakdown_config.yaml
```

---

#### 3.6 Monitor Agg Job & Create Project Structure

**Timing:** While `stablecoin_agg_breakdown_job` is running, actively monitor for the completion of the **`agg_daily_stablecoin_breakdown_category_symbol`** dbt model.

**Monitoring Instructions:**
- This is a specific model within the `stablecoin_agg_breakdown_job`
- Check Dagster UI or logs for: `"agg_daily_stablecoin_breakdown_category_symbol" - PASS`
- Once this specific model completes (even if the full job is still running), proceed with folder creation

**Actions for each stablecoin symbol:**

##### 1. Create folder structure:

```bash
mkdir -p /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/models/projects/{symbol}/core
```

Example for jupUSD:

```bash
mkdir -p /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/models/projects/jupusd/core
```

##### 2. Create metrics file:

**Path:** `dbt/models/projects/{symbol}/core/ez_{symbol}_metrics.sql`

##### 3. Copy template content:

- **Source:** `dbt/models/projects/usdc/core/ez_usdc_metrics.sql`
- **Destination:** `dbt/models/projects/{symbol}/core/ez_{symbol}_metrics.sql`

##### 4. Update the new file:

Replace warehouse and database references:

```sql
-- Original (USDC):
{{
    config(
        materialized="incremental",
        snowflake_warehouse="USDC",
        database="usdc",
        ...
    )
}}

{{ get_stablecoin_metrics("USDC", breakdown='symbol', backfill_date=backfill_date) }}

-- New (jupUSD):
{{
    config(
        materialized="incremental",
        snowflake_warehouse="JUPUSD",
        database="jupusd",
        ...
    )
}}

{{ get_stablecoin_metrics("jupUSD", breakdown='symbol', backfill_date=backfill_date) }}
```

**Replacements:**
- `snowflake_warehouse="USDC"` → `snowflake_warehouse="{SYMBOL_UPPERCASE}"`
- `database="usdc"` → `database="{symbol_lowercase}"`
- `get_stablecoin_metrics("USDC"` → `get_stablecoin_metrics("{Symbol}"`

---

### ⏸️ VALIDATION CHECKPOINT 3

**Agent Instruction:** Pause execution here and prompt the user to validate the data.

**Message to User:**
```
✅ Aggregation Breakdown job completed successfully!
✅ Project structure created for all stablecoins!

⏸️ VALIDATION CHECKPOINT - Manual Verification Required

Please run these SQL queries in Snowflake to verify the aggregation data:
```

```sql
-- 1. Verify silver aggregation data
SELECT * FROM agg_daily_stablecoin_breakdown_with_labels_silver
WHERE symbol IN ('jupusd', 'newusd', 'anotherusd')  -- Use actual symbols from intake
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present for all new stablecoins

-- 2. Verify gold aggregation data
SELECT * FROM agg_daily_stablecoin_breakdown_with_labels
WHERE symbol IN ('jupusd', 'newusd', 'anotherusd')  -- Use actual symbols from intake
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present for all new stablecoins

-- 3. Verify category breakdown data
SELECT * FROM agg_daily_stablecoin_breakdown_category_symbol
WHERE symbol IN ('jupusd', 'newusd', 'anotherusd')  -- Use actual symbols from intake
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present for all new stablecoins
```

**Agent Instruction:** Wait for user response:
- ✅ "validated" → Proceed to Step 3.7
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---

#### 3.7 Update Metrics Job Registration

**File:** `gokustats-back-end/artemis_dagster/jobs/primary_jobs/stablecoin_jobs.py`

Add new `ez_{symbol}_metrics` entries to the `daily_stablecoin_metrics_job` selection list.

**Location in file:** Find `daily_stablecoin_metrics_job = define_asset_job(...)` and add entries to the `selection` list.

**Format:**

```python
"core/ez_{symbol}_metrics",
```

**Example additions:**

```python
daily_stablecoin_metrics_job = define_asset_job(
    "daily_stablecoin_metrics_job",
    tags={"owner": "Chris Rogers"},
    selection=[
        # ... existing entries ...
        "core/ez_usdc_metrics",
        # Add new stablecoins:
        "core/ez_jupusd_metrics",
        "core/ez_newusd_metrics",
        "core/ez_eurusd_metrics",
    ],
)
```

**Instructions:**
- Examine the existing `daily_stablecoin_metrics_job` structure
- Add each new stablecoin following the exact same pattern
- Maintain alphabetical order if present, or append to the end of the list

---

## Part 2: Add Stablecoin(s) to Backend Services

This section assumes the stablecoin is **successfully flowing through dbt**.

---

### Step 4: Create the Catalog Adapter

**Directory:**

```
gokustats-back-end/artemis/catalog/adapters/
```

Create `{symbol}.py` if it does not exist.

```python
from ..base_asset import BaseAsset


class {SYMBOL_UPPERCASE}(
    BaseAsset,
):
    def __init__(self):
        super().__init__(
            "{lowercase_symbol}",
            None,
            "{lowercase_symbol}",
            1,
            None,
            None,
            None,
        )
```

**Example (jupUSD):**

```python
from ..base_asset import BaseAsset


class JUPUSD(
    BaseAsset,
):
    def __init__(self):
        super().__init__("jupusd", None, "jupusd", 1, None, None, None)
```

---

### Step 5: Add Symbol to `StablecoinSymbols`

**File:**

```
gokustats-back-end/artemis/core/stablecoins/utils.py
```

```python
class StablecoinSymbols(ExtendedEnum):
    __query_param__ = "symbols"
    # existing symbols ...
    JUPUSD = "jupusd"
    NEWUSD = "newusd"
    EURUSD = "eurusd"
```

---

### Step 6: Update Pegged Currency (Non-USD Only)

**Skip this step entirely if all stablecoins are USD-denominated.**

#### 6.1 Update `gokustats-back-end`

**File:**

```
gokustats-back-end/artemis/core/stablecoins/utils.py
```

```python
@classmethod
def get_pegged_currency(cls, symbol):
    match symbol:
        case StablecoinSymbols.EURUSD.value:
            return "eur"
        # Add other non-USD stablecoins...
```

#### 6.2 Update `artemis-data-svc`

**File:**

```
artemis-data-svc/src/app/helpers/stablecoin_helpers.py
```

```python
@classmethod
def get_pegged_currency(cls, symbol: str) -> str:
    if symbol == "eurusd":
        return "eur"
    # Add other non-USD stablecoins...
```

---

### Currency Code Reference

| Currency           | Code  |
| ------------------ | ----- |
| US Dollar          | `usd` |
| Euro               | `eur` |
| Brazilian Real     | `brl` |
| Japanese Yen       | `jpy` |
| British Pound      | `gbp` |
| Australian Dollar  | `aud` |
| Canadian Dollar    | `cad` |
| Swiss Franc        | `chf` |
| Mexican Peso       | `mxn` |
| Turkish Lira       | `try` |
| South African Rand | `zar` |
| Nigerian Naira     | `ngn` |
| Indonesian Rupiah  | `idr` |
| Philippine Peso    | `php` |
| Ghanaian Cedi      | `ghs` |
| Kenyan Shilling    | `kes` |
| Singapore Dollar   | `sgd` |

---

## Part 3: Iceberg Generation

### Step 7: Run Iceberg Job

**⚠️ Dependency:** Must wait for **ALL of Part 1** to complete (including Step 3.7).

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j daily_duckdb_file_generation_job
```

**Purpose:** Generate Iceberg/DuckDB files for the new stablecoin data.

---

### ⏸️ VALIDATION CHECKPOINT 4

**Agent Instruction:** Pause execution here and prompt the user to validate the data.

**Message to User:**
```
✅ Iceberg job completed successfully!

⏸️ VALIDATION CHECKPOINT - Manual Verification Required

Please verify that the DuckDB files were generated correctly.

You can check:
1. File system for new Iceberg/DuckDB files related to your stablecoins
2. Or confirm in the Dagster logs that all files were created without errors

If you see any file generation errors or missing files, let me know.
```

**Agent Instruction:** Wait for user response:
- ✅ "validated" → Proceed to Part 4 (Cleanup)
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---

## Part 4: Cleanup

### Step 8: Delete Configuration Files

After **successful completion** of all jobs, delete the generated YAML config files:

```bash
cd /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt

# Delete chain-specific configs
rm -f *_stablecoin_config.yaml

# Delete silver/gold and agg configs
rm -f silver_gold_config.yaml
rm -f agg_breakdown_config.yaml
```

**Verify deletion:**

```bash
ls -la *.yaml
```

Should show no `*_stablecoin_config.yaml`, `silver_gold_config.yaml`, or `agg_breakdown_config.yaml` files.

**Note:** Keep only the markdown file (`add_new_stablecoin.md`) and the config generator script (`generate_stablecoin_configs.py`) in version control.

---

## Troubleshooting Failed Jobs

**General principle:** If a job fails, you do NOT need to rerun the entire workflow. Just diagnose and rerun the failed job.

**Agent Instruction:** When troubleshooting, gather information from the user about what failed, then provide targeted solutions.

---

### Troubleshooting Workflow

**Step 1: Identify What Failed**

Ask the user:
```
I see there's an issue. To help troubleshoot, please tell me:
1. Which job or validation step failed?
2. What error message did you see (from Dagster or Snowflake)?
3. What query results did you get vs. what was expected?
```

**Step 2: Apply Appropriate Fix**

Based on the failure, follow the relevant troubleshooting guide below.

---

### If Chain-Specific Job Fails (e.g., `solana_stablecoin_job`)

**Diagnosis Steps:**

1. **Check the contract was added correctly**
   ```sql
   SELECT * FROM fact_{chain}_stablecoin_contracts WHERE symbol = 'YourSymbol';
   ```
   
   **If no rows returned:**
   - The contract wasn't added to `fact_{chain}_stablecoin_contracts.sql`
   - **Fix:** Go back to Step 1, re-add the contract, then rerun the chain job

   **If row exists but job still failed:**
   - Check Dagster logs for the specific error
   - Common issues: Invalid contract address, wrong decimals, network issues

2. **Verify config file format**
   - Check if the YAML is properly formatted
   - Verify contract address matches exactly what's in the SQL file
   - **Fix:** Regenerate the config file and rerun

3. **Check for data type errors**
   ```sql
   -- Check if decimals match what's in the contract
   SELECT contract_address, decimals FROM fact_{chain}_stablecoin_contracts 
   WHERE symbol = 'YourSymbol';
   ```

**Resolution:**
```bash
# After fixing the issue, rerun ONLY the failed chain job:
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j {chain}_stablecoin_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/{chain}_stablecoin_config.yaml
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 1.

---

### If `stablecoin_silver_gold_job` Fails

**Diagnosis Steps:**

1. **Verify ALL chain jobs completed successfully**
   - Ask user: "Did all chain-specific jobs complete without errors?"
   - If not, go back and fix/rerun the failed chain jobs first

2. **Check upstream data exists**
   
   For **each chain** in the intake table, have the user verify:
   ```sql
   SELECT * FROM ez_{chain}_stablecoin_metrics_by_address_with_labels 
   WHERE symbol IN ('symbol1', 'symbol2')  -- Your new stablecoins
   ORDER BY date DESC LIMIT 100;
   ```
   
   **If no data or incomplete data:**
   - The chain job didn't populate the metrics table
   - **Fix:** Rerun the specific chain job(s) that are missing data
   
   **Example chains to check:**
   - Solana: `ez_solana_stablecoin_metrics_by_address_with_labels`
   - Ethereum: `ez_ethereum_stablecoin_metrics_by_address_with_labels`
   - Base: `ez_base_stablecoin_metrics_by_address_with_labels`
   - (Include all relevant chains from intake table)

3. **Verify config file has all addresses**
   ```yaml
   # Check silver_gold_config.yaml contains ALL contract addresses
   list_stablecoin_address:
     - 'address1'
     - 'address2'
     - 'address3'  # Should have all addresses from ALL chains
   ```

**Resolution:**

If data looks correct in all upstream tables:
```bash
# Rerun the silver/gold job
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_silver_gold_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/silver_gold_config.yaml
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 2.

---

### If `stablecoin_agg_breakdown_job` Fails

**Diagnosis Steps:**

1. **Verify silver/gold job completed successfully**
   - Ask user: "Did the stablecoin_silver_gold_job complete without errors?"
   - If not, go back and fix/rerun the silver/gold job first

2. **Check upstream aggregation tables**
   
   Have the user run:
   ```sql
   -- Check silver aggregation table
   SELECT * FROM agg_daily_stablecoin_breakdown_with_labels_silver
   WHERE symbol IN ('symbol1', 'symbol2')  -- Your new stablecoins
   ORDER BY date DESC LIMIT 100;
   ```
   
   ```sql
   -- Check gold aggregation table
   SELECT * FROM agg_daily_stablecoin_breakdown_with_labels
   WHERE symbol IN ('symbol1', 'symbol2')  -- Your new stablecoins
   ORDER BY date DESC LIMIT 100;
   ```
   
   **If no data in these tables:**
   - Silver/gold job didn't complete properly
   - **Fix:** Rerun `stablecoin_silver_gold_job`
   
   **Note:** These are aggregate tables across ALL chains, so no chain-specific filtering needed

3. **Verify config file**
   ```yaml
   # Check agg_breakdown_config.yaml contains ALL contract addresses
   list_stablecoin_address:
     - 'address1'
     - 'address2'
     - 'address3'  # Should match silver_gold_config.yaml
   ```

**Resolution:**

If data looks correct in upstream tables:
```bash
# Rerun the agg breakdown job
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_agg_breakdown_job \
  -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/agg_breakdown_config.yaml
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 3.

---

### If `daily_stablecoin_metrics_job` Fails

**Diagnosis Steps:**

1. **Verify project structure was created correctly in Step 3.6**
   
   Ask user to check:
   ```bash
   ls -la /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/models/projects/
   ```
   
   Should see folders for each new stablecoin:
   - `jupusd/core/ez_jupusd_metrics.sql`
   - `newusd/core/ez_newusd_metrics.sql`
   - etc.
   
   **If folders or files are missing:**
   - **Fix:** Go back to Step 3.6 and create the missing structure

2. **Verify metrics files are properly configured**
   
   Ask user to open each `ez_{symbol}_metrics.sql` file and verify:
   - `snowflake_warehouse="{SYMBOL_UPPERCASE}"` (e.g., `JUPUSD`)
   - `database="{symbol_lowercase}"` (e.g., `jupusd`)
   - `get_stablecoin_metrics("{Symbol}"` (e.g., `jupUSD`)
   
   **If incorrect:**
   - **Fix:** Correct the SQL files and save

3. **Verify Snowflake databases and warehouses exist**
   
   Ask user to run in Snowflake:
   ```sql
   -- Check databases
   SHOW DATABASES LIKE '%jupusd%';  -- Replace with your symbols
   SHOW DATABASES LIKE '%newusd%';
   
   -- Check warehouses
   SHOW WAREHOUSES LIKE '%JUPUSD%';  -- Replace with your symbols
   SHOW WAREHOUSES LIKE '%NEWUSD%';
   ```
   
   **If missing:**
   - **Fix:** Create the required databases and warehouses in Snowflake

4. **Verify metrics files were added to stablecoin_jobs.py**
   
   Check that Step 3.7 was completed correctly:
   ```python
   selection=[
       "core/ez_jupusd_metrics",
       "core/ez_newusd_metrics",
       # ... should include all new stablecoins
   ]
   ```

**Resolution:**

After fixing any issues:
```bash
# Rerun the metrics job
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j daily_stablecoin_metrics_job
```

---

### If `daily_duckdb_file_generation_job` Fails

**Diagnosis Steps:**

1. **Verify all upstream tables have data**
   
   Ask user to check that data exists for the new stablecoins:
   ```sql
   SELECT COUNT(*) FROM agg_daily_stablecoin_breakdown_with_labels
   WHERE symbol IN ('symbol1', 'symbol2');
   -- Should return > 0
   ```

2. **Check for file system issues**
   
   Ask user:
   - "Do you have write permissions to the output directory?"
   - "Is there enough disk space?"
   - Check Dagster logs for specific file system errors

3. **Check Dagster logs for specific errors**
   - Network issues connecting to data source
   - Memory issues processing large datasets
   - File path issues

**Resolution:**

After fixing any issues:
```bash
# Rerun the Iceberg job
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j daily_duckdb_file_generation_job
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 4.

---

### Common Error Patterns

**"No module named 'yaml'" or similar Python errors:**
- Environment issue - ensure `syncenv` was run
- May need to reinstall dependencies

**"Permission denied" errors:**
- Check file/directory permissions
- Ensure you're running commands from the correct directory

**"Connection timeout" errors:**
- Network issues connecting to Snowflake or other services
- May need to retry or check VPN connection

**"Resource not found" errors:**
- Database/warehouse doesn't exist in Snowflake
- Table name typo in SQL queries

**Agent Instruction:** When encountering errors not covered in this guide:
1. Share the full error message with the user
2. Ask if they recognize the error or have seen it before
3. Suggest checking Dagster logs for more context
4. Offer to research the specific error if needed

---

## Final Checklist

### Part 1: dbt Pipeline

- [ ] All contracts added to respective `fact_{chain}_stablecoin_contracts.sql` files
- [ ] Config files generated (automated script or manual)
- [ ] All chain-specific jobs completed successfully
- [ ] Silver/gold job completed (`stablecoin_silver_gold_job`)
- [ ] Aggregation breakdown job completed (`stablecoin_agg_breakdown_job`)
- [ ] `agg_daily_stablecoin_breakdown_category_symbol` model completed
- [ ] Project folders created for all stablecoins (`dbt/models/projects/{symbol}/core/`)
- [ ] `ez_{symbol}_metrics.sql` files created and configured
- [ ] Metrics files registered in `daily_stablecoin_metrics_job`

### Part 2: Backend Services

- [ ] Catalog adapters created (`gokustats-back-end/artemis/catalog/adapters/{symbol}.py`)
- [ ] Symbols added to `StablecoinSymbols` enum
- [ ] Pegged currency updated in both repos (if non-USD)

### Part 3: Iceberg Generation

- [ ] DuckDB file generation job completed (`daily_duckdb_file_generation_job`)

### Part 4: Cleanup

- [ ] All YAML config files deleted

### Prerequisites (Verified Before Start)

- [ ] Snowflake databases exist: `{symbol}`
- [ ] Snowflake warehouses exist: `{SYMBOL}`