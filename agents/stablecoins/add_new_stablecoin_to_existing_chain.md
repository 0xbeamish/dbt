# Adding New Stablecoin(s) To Existing Chain (End-to-End Guide)
This document defines the **complete workflow** for adding one or more stablecoins to the Artemis stack, from **dbt ingestion** through **backend service integration** and **Iceberg generation**.

---

## 🤖 For AI Agents Executing This Workflow

**This guide is designed to be executed by an AI agent (e.g., Cursor AI, Claude) with human oversight.**

### Execution Model:
1. **Agent prompts user** for intake data at the beginning
2. **Agent executes** file modifications, config generation, and job commands in **new terminal windows**
3. **Agent monitors** job execution and alerts user when jobs complete
4. **User validates** at checkpoints by running SQL queries in Snowflake
5. **Agent pauses** at validation checkpoints and waits for user confirmation before proceeding
6. **Agent troubleshoots** with user if validation fails

### Terminal Monitoring Protocol:
- **All Dagster jobs** must be executed in a new terminal window
- **Agent continuously monitors** the terminal output for completion signals
- **Agent alerts user** when jobs finish (success or failure)
- **Agent captures** any error messages for troubleshooting

### User Interaction Points:
- **Start:** Provide stablecoin intake data
- **Job Completion:** Receive alerts when each job finishes
- **Checkpoints:** Validate data in Snowflake at specified points
- **Troubleshooting:** Assist if jobs fail or validation doesn't pass

---

## Important Notes

**Before executing *any* steps in this document:**
- The **Environment Setup** section below must be fully completed
- The **Pre-Execution User Intake** section must be fully completed
- The **Prerequisites** must be verified
- All downstream steps assume these inputs are correct and final

---

## Environment Setup (Required Before Starting)

**Agent Instruction:** Detect or prompt the user for their environment configuration.

### Path Configuration

The agent should detect or ask the user for their **project root directory** - where the main repositories are located.

**Detection Strategy:**

```bash
# Try to detect automatically
echo "Detecting your environment..."

# Get user home directory
USER_HOME=$(echo ~)

# Try to find project root by looking for key repositories
# Common patterns: ~/DuneAnalytics/, ~/projects/, ~/code/, ~/work/
if [ -d "$USER_HOME/DuneAnalytics/dex_trades" ]; then
    PROJECT_ROOT="$USER_HOME/DuneAnalytics/dex_trades"
elif [ -d "$USER_HOME/projects/dex_trades" ]; then
    PROJECT_ROOT="$USER_HOME/projects/dex_trades"
elif [ -d "$USER_HOME/code/dex_trades" ]; then
    PROJECT_ROOT="$USER_HOME/code/dex_trades"
elif [ -d "$USER_HOME/work/dex_trades" ]; then
    PROJECT_ROOT="$USER_HOME/work/dex_trades"
else
    echo "Could not auto-detect project location."
    echo "Please provide the full path to your dex_trades directory:"
    read PROJECT_ROOT
fi

echo "Using project root: $PROJECT_ROOT"
```

**Manual Prompt (if auto-detection fails):**

```
I need to know where your project files are located.

Please provide the full path to your main project directory.
This is the parent folder containing:
- dbt/
- gokustats-back-end/
- artemis-data-svc/

Example: /Users/yourname/DuneAnalytics/dex_trades
Or: /Users/yourname/projects/dex_trades

Your path: 
```

### Validation

After obtaining paths, verify they exist:

```bash
# Verify critical directories exist
if [ ! -d "$PROJECT_ROOT/dbt" ]; then
    echo "❌ Error: dbt directory not found at $PROJECT_ROOT/dbt"
    exit 1
fi

if [ ! -d "$PROJECT_ROOT/gokustats-back-end" ]; then
    echo "❌ Error: gokustats-back-end directory not found at $PROJECT_ROOT/gokustats-back-end"
    exit 1
fi

echo "✅ All required directories found"
```

### Set Environment Variables

**Agent Instruction:** Once paths are confirmed, set these as environment variables for the session:

```bash
export PROJECT_ROOT="<detected_or_provided_path>"
export DBT_DIR="$PROJECT_ROOT/dbt"
export BACKEND_DIR="$PROJECT_ROOT/gokustats-back-end"
export DATA_SVC_DIR="$PROJECT_ROOT/artemis-data-svc"
```

**Agent Confirmation Message:**

```
✅ Environment configured successfully!

Using the following paths:
📁 Project Root: $PROJECT_ROOT
📁 dbt: $DBT_DIR
📁 Backend: $BACKEND_DIR
📁 Data Service: $DATA_SVC_DIR

These paths will be used throughout the workflow.
Ready to proceed with Prerequisites verification.
```

---

## Prerequisites (Before Starting)

Ensure the following exist in Snowflake **before** starting this workflow:

- [ ] Snowflake databases created for all stablecoins: `{symbol}` (e.g., `jupusd`)
- [ ] Snowflake warehouses created for all stablecoins: `{SYMBOL}` (e.g., `JUPUSD`)

---

## Environment Verification Checklist

Before proceeding with Part 1, verify:

**Agent Instruction:** Run these checks and confirm with the user:

```bash
echo "🔍 Verifying environment setup..."

# Check environment variables are set
if [ -z "$PROJECT_ROOT" ]; then
    echo "❌ PROJECT_ROOT not set"
    exit 1
fi

if [ -z "$DBT_DIR" ]; then
    echo "❌ DBT_DIR not set"
    exit 1
fi

if [ -z "$BACKEND_DIR" ]; then
    echo "❌ BACKEND_DIR not set"
    exit 1
fi

# Check directories exist
for dir in "$DBT_DIR" "$BACKEND_DIR"; do
    if [ -d "$dir" ]; then
        echo "✅ Found: $dir"
    else
        echo "❌ Missing: $dir"
        exit 1
    fi
done

# Check for required files
if [ -f "$DBT_DIR/dbt_project.yml" ]; then
    echo "✅ dbt project configuration found"
else
    echo "❌ dbt_project.yml not found at $DBT_DIR"
    exit 1
fi

# Check if DATA_SVC_DIR exists (optional)
if [ -d "$DATA_SVC_DIR" ]; then
    echo "✅ Found: $DATA_SVC_DIR"
else
    echo "⚠️  Warning: $DATA_SVC_DIR not found (only needed for non-USD stablecoins)"
fi

echo "✅ All environment checks passed!"
```

**Checklist:**
- [ ] `$PROJECT_ROOT` is set correctly
- [ ] `$DBT_DIR` directory exists
- [ ] `$BACKEND_DIR` directory exists  
- [ ] `$DATA_SVC_DIR` directory exists (if applicable)
- [ ] dbt project files are accessible
- [ ] Git repositories are initialized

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
- **Multi-chain stablecoins:** The same symbol can appear on multiple chains with different contract addresses (see example below)

---

#### Understanding Unique Symbols vs Unique Chains

**Important:** This workflow distinguishes between:
- **Per-chain operations** — Done once for each unique chain in the intake table
- **Per-symbol operations** — Done once for each unique stablecoin symbol (regardless of how many chains it's on)

**Multi-Chain Example:**

| # | Symbol | Lowercase | Chain    | Contract Address | Decimals | Initial Supply | CoinGecko ID | Pegged Currency |
|---|--------|-----------|----------|------------------|----------|----------------|--------------|-----------------|
| 1 | newUSD | newusd    | ethereum | 0xabc123...      | 18       | 0              | placeholder-newusd | usd   |
| 2 | newUSD | newusd    | arbitrum | 0xdef456...      | 18       | 0              | placeholder-newusd | usd   |
| 3 | eurUSD | eurusd    | ethereum | 0x789ghi...      | 18       | 0              | placeholder-eurusd | eur   |

**From this intake table:**

| Category | Items | Count |
|----------|-------|-------|
| **Unique symbols** | newusd, eurusd | 2 |
| **Unique chains** | ethereum, arbitrum | 2 |
| **Chain jobs to run** | ethereum_stablecoin_job, arbitrum_stablecoin_job | 2 |
| **Project folders to create** | `newusd/core/`, `eurusd/core/` | 2 |
| **Catalog adapters to create** | `newusd.py`, `eurusd.py` | 2 |
| **Snowflake databases needed** | newusd, eurusd | 2 |
| **Snowflake warehouses needed** | NEWUSD, EURUSD | 2 |

**Config file contents:**
- `ethereum_stablecoin_config.yaml` — Contains **both** newUSD and eurUSD addresses (2 addresses)
- `arbitrum_stablecoin_config.yaml` — Contains **only** newUSD address (1 address)
- `silver_gold_config.yaml` — Contains **all 3** addresses
- `agg_breakdown_config.yaml` — Contains **all 3** addresses

---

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
                   ⏸️ VALIDATION CHECKPOINT 1
                             ▼
                ┌────────────────────────┐
                │ Silver/Gold Job        │
                │ (Sequential - Wait)    │
                └───────────┬────────────┘
                            ▼
                   ⏸️ VALIDATION CHECKPOINT 2
                            ▼
                ┌────────────────────────┐
                │ Agg Breakdown Job      │
                │ (Sequential - Wait)    │
                └───────────┬────────────┘
                            │
        ┌───────────────────┴───────────────────┐
        ▼                                       ▼
┌───────────────────────────┐    ┌──────────────────────────┐
│ agg_daily_*_symbol        │    │ dim_stablecoin_table_    │
│ completes                 │    │ breakdown_precomputed    │
│                           │    │ (continues in background)│
└───────────┬───────────────┘    └────────────┬─────────────┘
            ▼                                 │
   ⏸️ VALIDATION CHECKPOINT 3                 │
            ▼                                 │
┌───────────────────────────┐                 │
│ File Work Phase:          │                 │
│ - Create Project Structure│                 │
│ - Backend Services        │                 │
│ - Delete Config Files     │                 │
└───────────┬───────────────┘                 │
            ▼                                 │
   ⏸️ VALIDATION CHECKPOINT 4                 │
   (Verify ez_metrics tables)                 │
            ▼                                 │
┌───────────────────────────┐                 │
│ Create GitHub PRs         │                 │
│ (3 repos)                 │                 │
└───────────┬───────────────┘                 │
            └─────────────┬───────────────────┘
                          ▼
                ┌──────────────────┐
                │ Run Iceberg Job  │
                │ (Part 3)         │
                └────────┬─────────┘
                         ▼
               ⏸️ VALIDATION CHECKPOINT 5
                         ▼
                ┌──────────────────┐
                │ WORKFLOW         │
                │ COMPLETE         │
                └──────────────────┘
```

---

## Part 1: Add Stablecoin(s) to the dbt Pipeline

### Step 1: Add Stablecoin(s) to the Contracts Table

**This is a PER-INTAKE-ROW operation** — Add one row to the contracts file for each row in the intake table.

For **each row** in your intake table, edit the corresponding chain's stablecoin contracts SQL file.

**File pattern:**
```
$DBT_DIR/models/staging/{chain}/fact_{chain}_stablecoin_contracts.sql
```

**Examples:**
- `$DBT_DIR/models/staging/solana/fact_solana_stablecoin_contracts.sql`
- `$DBT_DIR/models/staging/ethereum/fact_ethereum_stablecoin_contracts.sql`
- `$DBT_DIR/models/staging/base/fact_base_stablecoin_contracts.sql`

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

**Multi-chain note:** If a stablecoin (e.g., newUSD) is on multiple chains, add a row to EACH chain's contracts file with the chain-specific contract address.

---

### Step 2: Generate Configuration Files

**All YAML configuration files must be created fresh for each run of this workflow.**

The agent should create the following config files based on the intake table data:

#### Chain-Specific Configs

**Location:** `$DBT_DIR/{chain}_stablecoin_config.yaml`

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

1. `$DBT_DIR/solana_stablecoin_config.yaml`:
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

2. `$DBT_DIR/base_stablecoin_config.yaml`:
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

3. `$DBT_DIR/ethereum_stablecoin_config.yaml`:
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

**Location:** `$DBT_DIR/silver_gold_config.yaml`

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

**Location:** `$DBT_DIR/agg_breakdown_config.yaml`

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

#### 3.1 Navigate to Backend Directory

```bash
cd $BACKEND_DIR
```

#### 3.2 Sign in to 1Password (Artemis Analytics)

```bash
eval $(op signin --account artemisxyz.1password.com)
```

Approve the authentication prompt when it appears.

#### 3.2.5 Modify Macros and Models for `list_stablecoin_address` Support

**⚠️ Important:** This step modifies macros and chain-specific models to support `list_stablecoin_address` instead of `contract_address`/`new_stablecoin_address`. This enables backfilling multiple stablecoins on the same chain. These modifications are temporary and will be automatically reverted in Part 3 after all chain jobs complete.

**Agent Instruction:** Before running chain-specific jobs, modify the following files for each chain in the intake table:

**Files to modify (per chain in intake table):**

1. **`ez_{chain}_stablecoin_metrics_by_address_with_labels.sql` models**
2. **`fact_{chain}_p2p_stablecoin_transfers.sql` models**
3. **`stablecoin_metrics_automatic_labels` macro** (modify once, used by all chains)
4. **`p2p_stablecoin_transfers` macro** (modify once, used by all chains)

**Step 1: Modify `ez_{chain}_stablecoin_metrics_by_address_with_labels.sql` models**

**For each chain in the intake table**, modify the corresponding file:
```
$DBT_DIR/models/projects/{chain}/core/ez_{chain}_stablecoin_metrics_by_address_with_labels.sql
```

**Original:**
```sql
{% set contract_address = var('contract_address', "") %} 

{{stablecoin_metrics_automatic_labels("chain", contract_address) }}
```

**Modified:**
```sql
{% set list_stablecoin_address = var('list_stablecoin_address', []) %} 

{{stablecoin_metrics_automatic_labels("chain", list_stablecoin_address) }}
```

**Example for Ethereum:**
```sql
{% set list_stablecoin_address = var('list_stablecoin_address', []) %} 

{{stablecoin_metrics_automatic_labels("ethereum", list_stablecoin_address) }}
```

**Step 2: Modify `fact_{chain}_p2p_stablecoin_transfers.sql` models**

**For each chain in the intake table**, modify the corresponding file:
```
$DBT_DIR/models/staging/{chain}/fact_{chain}_p2p_stablecoin_transfers.sql
```

**Original:**
```sql
{% set contract_address = var('contract_address', "") %} 

{{ p2p_stablecoin_transfers("chain", contract_address) }}
```

**Modified:**
```sql
{% set list_stablecoin_address = var('list_stablecoin_address', []) %} 

{{ p2p_stablecoin_transfers("chain", list_stablecoin_address) }}
```

**Example for Ethereum:**
```sql
{% set list_stablecoin_address = var('list_stablecoin_address', []) %} 

{{ p2p_stablecoin_transfers("ethereum", list_stablecoin_address) }}
```

**Step 3: Modify `stablecoin_metrics_automatic_labels` macro**

**File:** `$DBT_DIR/macros/stablecoins/stablecoin_metrics_automatic_labels.sql`

**Changes required:**

1. **Change macro signature:**
   - From: `{% macro stablecoin_metrics_automatic_labels(chain, new_stablecoin_address) %}`
   - To: `{% macro stablecoin_metrics_automatic_labels(chain, list_stablecoin_address) %}`

2. **Replace all occurrences of `new_stablecoin_address == ''` with `list_stablecoin_address | length == 0`**

3. **Replace all occurrences of `new_stablecoin_address != ''` with `list_stablecoin_address | length > 0`**

4. **Replace all filtering conditions from:**
   ```sql
   {% if new_stablecoin_address != '' %}
       where lower(contract_address) = lower('{{ new_stablecoin_address }}')
   {% endif %}
   ```
   
   **To:**
   ```sql
   {% if list_stablecoin_address | length > 0 %}
       where lower(contract_address) IN (
           {% for address in list_stablecoin_address %}
               lower('{{ address }}'){% if not loop.last %}, {% endif %}
           {% endfor %}
       )
   {% endif %}
   ```

5. **Apply these changes in the following CTEs within the macro:**
   - `stablecoin_supply` (around line 42, 52-58)
   - `all_metrics` (around line 70, 80-86)
   - `artemis_metrics` (around line 98, 108-114)
   - `p2p_metrics` (around line 126, 136-142)

**Step 4: Modify `p2p_stablecoin_transfers` macro**

**File:** `$DBT_DIR/macros/p2p/p2p_stablecoin_transfers.sql`

**Changes required:**

1. **Change macro signature:**
   - From: `{% macro p2p_stablecoin_transfers(chain, new_stablecoin_address) %}`
   - To: `{% macro p2p_stablecoin_transfers(chain, list_stablecoin_address) %}`

2. **Replace all occurrences of `new_stablecoin_address == ''` with `list_stablecoin_address | length == 0`**

3. **Replace all occurrences of `new_stablecoin_address != ''` with `list_stablecoin_address | length > 0`**

4. **Replace filtering conditions in `stablecoin_transfers_with_prices` CTE:**

   **For chains like Solana, Near, TON, Ripple, HyperEVM (around lines 42-50):**
   ```sql
   {% if is_incremental() and new_stablecoin_address == '' %} 
       and block_timestamp >= (
           select dateadd('day', -{{ backfill_days }}, max(block_timestamp))
           from {{ this }}
       )
   {% endif %}
   {% if new_stablecoin_address != '' %}
       and lower(token_address) = lower('{{ new_stablecoin_address }}')
   {% endif %}
   ```
   
   **To:**
   ```sql
   {% if is_incremental() and list_stablecoin_address | length == 0 %} 
       and block_timestamp >= (
           select dateadd('day', -{{ backfill_days }}, max(block_timestamp))
           from {{ this }}
       )
   {% endif %}
   {% if list_stablecoin_address | length > 0 %}
       and lower(token_address) IN (
           {% for address in list_stablecoin_address %}
               lower('{{ address }}'){% if not loop.last %}, {% endif %}
           {% endfor %}
       )
   {% endif %}
   ```

   **For other chains (around lines 76-84):**
   - Apply the same replacement pattern

5. **Replace filtering conditions in final SELECT (around lines 123-131):**
   - Apply the same replacement pattern

**Important Notes:**
- Only modify files for chains that appear in the intake table
- The macro modifications apply to all chains (they're shared), so modify them once
- When `list_stablecoin_address` is empty, behavior falls back to the 3-day incremental window
- When `list_stablecoin_address` has values, it filters to only those addresses
- **These modifications are temporary and will be automatically reverted in Part 3 after all chain jobs complete**

**Agent Confirmation:**
```
✅ Macros and models modified for list_stablecoin_address support!

Modified files:
- Macros: stablecoin_metrics_automatic_labels, p2p_stablecoin_transfers
- Models for chains: {chain1}, {chain2}, {chain3} (from intake table)

Ready to proceed to Step 3.3 (Execute Chain-Specific Jobs).
```

---

#### 3.3 Execute Chain-Specific Jobs (Parallel)

**This is a PER-UNIQUE-CHAIN operation** — Run one job for each unique chain in the intake table (not per intake row).

**Agent Instruction:** For each chain job, open a NEW terminal window and execute the job in that window. Monitor the output continuously for completion signals.

For each **unique chain** in the intake table, execute the corresponding job in a **new terminal window**. **These can run in parallel.**

**Multi-chain note:** If newUSD appears on both Ethereum and Arbitrum, you run TWO chain jobs (ethereum_stablecoin_job and arbitrum_stablecoin_job), not one job per intake row. The config file for each chain contains all addresses for that chain.

**Terminal Monitoring Instructions:**
- Open a new terminal for EACH unique chain job
- Execute the job command in that terminal
- Monitor for completion signal: `RUN_SUCCESS - Finished execution of run for "{chain}_stablecoin_job"`
- Watch for error signals: `RUN_FAILURE` or `ERROR` in the output
- Keep terminals open until user validation completes

**Single chain example (execute in NEW terminal):**
```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j {chain}_stablecoin_job \
  -c $DBT_DIR/{chain}_stablecoin_config.yaml
```

**Multi-chain parallel execution example (3 separate terminals):**

**Terminal 1 (Solana):**
```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j solana_stablecoin_job \
  -c $DBT_DIR/solana_stablecoin_config.yaml
```

**Terminal 2 (Base):**
```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j base_stablecoin_job \
  -c $DBT_DIR/base_stablecoin_config.yaml
```

**Terminal 3 (Ethereum):**
```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j ethereum_stablecoin_job \
  -c $DBT_DIR/ethereum_stablecoin_config.yaml
```

**Agent Monitoring Protocol:**
1. Open a new terminal for each job
2. Execute the job command
3. Continuously scan terminal output for:
   - Success: `RUN_SUCCESS - Finished execution of run`
   - Failure: `RUN_FAILURE`, `ERROR`, or exception messages
4. When ALL jobs complete, alert user with summary:
   ```
   🎉 All chain-specific jobs have completed!
   Results:
   ✅ Solana job: COMPLETED SUCCESSFULLY
   ✅ Base job: COMPLETED SUCCESSFULLY  
   ✅ Ethereum job: COMPLETED SUCCESSFULLY
   
   Ready to proceed to Validation Checkpoint 1.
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

**Expected Output (per terminal):**
```
Completed successfully
Done. PASS=11 WARN=0 ERROR=0 SKIP=0 TOTAL=11
RUN_SUCCESS - Finished execution of run for "{chain}_stablecoin_job"
```

---

### ⏸️ VALIDATION CHECKPOINT 1

**Agent Instruction:** Once ALL chain jobs complete, immediately alert the user and pause execution.

**Alert Message Template:**
```
🎉 All chain-specific jobs have completed successfully!

Job Summary:
✅ {chain1} job: COMPLETED SUCCESSFULLY (Terminal 1)
✅ {chain2} job: COMPLETED SUCCESSFULLY (Terminal 2)
✅ {chain3} job: COMPLETED SUCCESSFULLY (Terminal 3)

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
- ✅ "validated", "looks good", "all checks pass", or similar → Proceed to Step 3.3.5 (Revert Chain-Specific Temporary Modifications), then continue to Step 3.4
- ❌ "issue found", "problem", "missing data", or similar → Enter troubleshooting mode (see Troubleshooting section)

**If validation fails, ask:**
```
I see there's an issue with the validation. Can you tell me:
1. Which specific query failed?
2. What did you see instead of the expected result?
3. Were there any errors in the Dagster job logs (check the terminal windows)?

This will help me diagnose the problem.
```

---

#### 3.4 Run Silver/Gold Job

**⚠️ Dependency:** Must wait for **ALL chain-specific jobs** to complete first.

**Agent Instruction:** Open a NEW terminal window for this job and monitor continuously.

**Terminal Monitoring Instructions:**
- Open a new terminal for the silver/gold job
- Execute the job command
- Monitor for completion signal: `RUN_SUCCESS - Finished execution of run for "stablecoin_silver_gold_job"`
- Watch for error signals
- Alert user immediately when job completes

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_silver_gold_job \
  -c $DBT_DIR/silver_gold_config.yaml
```

**Agent Alert When Complete:**
```
🎉 Silver/Gold job has completed successfully!

Job Summary:
✅ stablecoin_silver_gold_job: COMPLETED SUCCESSFULLY

Ready to proceed to Validation Checkpoint 2.
```

---

### ⏸️ VALIDATION CHECKPOINT 2

**Agent Instruction:** Immediately alert the user when the silver/gold job completes, then pause execution.

**Alert Message:**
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
- ✅ "validated" → Proceed to Step 3.4.5
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---

#### 3.4.5 Modify `stablecoin_breakdown` Macro for Aggregate Backfill

**⚠️ Important:** This step modifies the `stablecoin_breakdown` macro to enable proper backfilling of aggregate tables (tables without `symbol` in their breakdown). This modification ensures that aggregate tables recalculate from the earliest date new stablecoins appear, including all stablecoins in the aggregates.

**Agent Instruction:** Before running the aggregation breakdown job, modify the macro to handle aggregate table backfilling correctly.

**File to modify:**
```
$DBT_DIR/macros/stablecoins/stablecoin_breakdown.sql
```

**Complete replacement for the macro:**

Replace the entire contents of `$DBT_DIR/macros/stablecoins/stablecoin_breakdown.sql` with the following:

```sql
{% macro stablecoin_breakdown(breakdowns=[], granularity='day') %}

{% set list_stablecoin_address = var('list_stablecoin_address', []) %}
{% set has_symbol_breakdown = 'symbol' in breakdowns %}
{% set chain_list = ['arbitrum', 'avalanche', 'base', 'bsc', 'celo', 'ethereum', 'mantle', 'optimism', 'polygon', 'solana', 'sui', 'ton', 'tron', 'sonic', 'kaia', 'aptos', 'ripple', 'stellar', 'sei', 'hyperevm', 'katana', 'linea', 'plasma', 'near', 'monad'] %}

with max_date as (
    select max(date) as max_date
    from {{ ref("agg_daily_stablecoin_breakdown_with_labels_silver") }}
)

{% if not has_symbol_breakdown and is_incremental() and list_stablecoin_address | length > 0 %}
    -- For aggregate tables: find earliest date for new stablecoins
    , earliest_stablecoin_date as (
        select min(date) as earliest_date
        from {{ ref("agg_daily_stablecoin_breakdown_with_labels_silver") }}
        where lower(contract_address) IN (
            {% for address in list_stablecoin_address %}
                lower('{{ address }}'){% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    )
{% endif %}

{% if has_symbol_breakdown and is_incremental() and list_stablecoin_address | length > 0 %}
    -- For tables with symbol breakdown: read from filtered silver table (only new stablecoins)
    , source_data as (
        select *
        from {{ ref("agg_daily_stablecoin_breakdown_with_labels_silver") }}
        where lower(contract_address) IN (
            {% for address in list_stablecoin_address %}
                lower('{{ address }}'){% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    )
{% else %}
    -- For aggregate tables without symbol: read directly from chain tables to get ALL stablecoins
    -- This ensures aggregates include all stablecoins, not just the filtered subset
    , source_data as (
        {% for chain in chain_list %}
            select *
            from {{ ref("ez_" ~ chain ~ "_stablecoin_metrics_by_address_with_labels") }}
            {% if is_incremental() %}
                {% if not has_symbol_breakdown and list_stablecoin_address | length > 0 %}
                    -- Use earliest date from new stablecoins if found, otherwise fall back to 3-day window
                    where date >= coalesce(
                        (select earliest_date from earliest_stablecoin_date),
                        (select DATEADD('day', -3, max_date) from max_date)
                    )
                {% else %}
                    where date >= (select DATEADD('day', -3, max_date) from max_date)
                {% endif %}
            {% endif %}
            {% if not loop.last %} union all {% endif %}
        {% endfor %}
    )
{% endif %}

select
    date_trunc('{{granularity}}', date) as date_granularity
    {% for breakdown in breakdowns %}
        {% if breakdown == 'application' %}
            , coalesce(application, 'Unlabeled') as {{ breakdown }}
        {% elif breakdown == 'category' %}
            , coalesce(artemis_category_id, 'Unlabeled') as {{ breakdown }}
        {% else %}
            , {{ breakdown }}
        {% endif %}
    {% endfor %}
    , count(distinct case when stablecoin_daily_txns > 0 then address end) as stablecoin_dau
    , sum(stablecoin_transfer_volume) as stablecoin_transfer_volume
    , sum(stablecoin_daily_txns) as stablecoin_daily_txns
    , case 
        when sum(stablecoin_daily_txns) > 0 then sum(stablecoin_transfer_volume) / sum(stablecoin_daily_txns) 
        else 0
    end as stablecoin_avg_txn_value
    , count(distinct case when artemis_stablecoin_daily_txns > 0 then address end) as artemis_stablecoin_dau
    , sum(artemis_stablecoin_transfer_volume) as artemis_stablecoin_transfer_volume
    , sum(artemis_stablecoin_daily_txns) as artemis_stablecoin_daily_txns
    , case
        when sum(artemis_stablecoin_daily_txns) > 0 then sum(artemis_stablecoin_transfer_volume) / sum(artemis_stablecoin_daily_txns) 
        else 0
    end as artemis_stablecoin_avg_txn_value
    , count(distinct case when p2p_stablecoin_daily_txns > 0 then address end) as p2p_stablecoin_dau
    , sum(p2p_stablecoin_transfer_volume) as p2p_stablecoin_transfer_volume
    , sum(p2p_stablecoin_daily_txns) as p2p_stablecoin_daily_txns
    , case
        when sum(p2p_stablecoin_daily_txns) > 0 then sum(p2p_stablecoin_transfer_volume) / sum(p2p_stablecoin_daily_txns) 
        else 0
    end as p2p_stablecoin_avg_txn_value
    {% if granularity == 'day' and breakdowns | length == 1 and (breakdowns[0] == 'symbol' or breakdowns[0] == 'chain') %}
        , count(distinct case when stablecoin_supply > 0 then address end) as stablecoin_tokenholder_count
        , count(distinct case when is_wallet::number = 1 and stablecoin_supply > 0 then address end) as p2p_stablecoin_tokenholder_count
    {% endif %}
    {% if granularity == 'day' %}
        , sum(stablecoin_supply) as stablecoin_supply
        , sum(case when is_wallet::number = 1 then stablecoin_supply else 0 end) as p2p_stablecoin_supply
    {% else %}
        , sum(case when date = 
            case
                when date_trunc('{{granularity}}', date) = date_trunc('{{granularity}}', (select max_date from max_date))
                    then (select max_date from max_date)
                else last_day(date, '{{granularity}}')
            end 
        then stablecoin_supply else 0 end) as stablecoin_supply
        , sum(case when is_wallet::number = 1 and date = 
            case
                when date_trunc('{{granularity}}', date) = date_trunc('{{granularity}}', (select max_date from max_date))
                    then (select max_date from max_date)
                else last_day(date, '{{granularity}}')
            end
        then stablecoin_supply else 0 end) as p2p_stablecoin_supply
    {% endif %}
from source_data
{% if 'application' in breakdowns %}
    {% if not is_incremental() %}
        where application is not null
    {% else %}
        and application is not null
    {% endif %}
{% endif %}
group by date_granularity {% for breakdown in breakdowns %}, {{ breakdown }} {% endfor %}
order by date_granularity
{% endmacro %}
```

**Key Changes Explained:**

1. **Variable Setup:** Added `list_stablecoin_address`, `has_symbol_breakdown`, and `chain_list` variables at the top
2. **Earliest Date CTE:** For aggregate tables (without `symbol`), finds the minimum date across all new stablecoins from the silver table
3. **Conditional Source Selection:**
   - **Tables WITH `symbol` breakdown:** Reads from filtered silver table (only new stablecoins) - preserves existing behavior
   - **Tables WITHOUT `symbol` breakdown:** Reads directly from chain tables (ALL stablecoins) to ensure aggregates include everything
4. **Extended Date Range:** For aggregate tables, uses the earliest date found (or falls back to 3-day window if none found)
5. **Applies to All Granularities:** Works for daily, weekly, and monthly breakdowns

**Important Notes:**
- This modification only applies when `list_stablecoin_address` is provided
- If no stablecoins are found in the silver table, it gracefully falls back to the 3-day window (no job failure)
- For tables with `symbol` breakdown: Only backfills the new stablecoins (one row per symbol)
- For aggregate tables: Recalculates ALL stablecoins from the earliest date, ensuring new stablecoins are included in totals
- The incremental materialization handles the backfill efficiently

**Important Notes:**
- **This modification is temporary and will be automatically reverted in Part 3 after all chain jobs complete**

**Agent Confirmation:**
```
✅ Macro modification completed!

The stablecoin_breakdown macro has been updated to:
- Filter by new stablecoins for symbol breakdown tables
- Recalculate all stablecoins for aggregate tables from earliest date
- Apply to daily, weekly, and monthly granularities

Ready to proceed to Step 3.5 (Run Aggregation Breakdown Job).
```

---

#### 3.5 Run Aggregation Breakdown Job

**⚠️ Dependency:** Must wait for `stablecoin_silver_gold_job` to complete.

**Agent Instruction:** Open a NEW terminal window for this job and monitor continuously. This job requires special monitoring for the `agg_daily_stablecoin_breakdown_symbol` model completion.

**Terminal Monitoring Instructions:**
- Open a new terminal for the aggregation breakdown job
- Execute the job command
- Monitor for TWO signals:
  1. **Early signal:** `"agg_daily_stablecoin_breakdown_symbol" - PASS` (triggers Validation Checkpoint 3)
  2. **Final signal:** `RUN_SUCCESS - Finished execution of run for "stablecoin_agg_breakdown_job"`
- **Important:** Do NOT wait for `"dim_stablecoin_table_breakdown_precomputed"` to complete - proceed when you see `"agg_daily_stablecoin_breakdown_symbol" - PASS`
- When early signal detected, alert user and proceed to Validation Checkpoint 3 while job continues
- Keep monitoring until final completion

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_agg_breakdown_job \
  -c $DBT_DIR/agg_breakdown_config.yaml
```

**Agent Alert When Model Completes (Early):**
```
🔔 IMPORTANT: The 'agg_daily_stablecoin_breakdown_symbol' model has completed!

This is the signal to proceed with Validation Checkpoint 3.

Note: The full aggregation breakdown job is still running in the background.
I will continue monitoring it and alert you when it fully completes.

Proceeding to Validation Checkpoint 3 now...
```

---

### ⏸️ VALIDATION CHECKPOINT 3

**Agent Instruction:** Alert the user when `agg_daily_stablecoin_breakdown_symbol` completes, then pause execution. Do NOT wait for the full agg job to complete.

**Alert Message:**
```
✅ agg_daily_stablecoin_breakdown_symbol model completed!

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

**Note:** The `dim_stablecoin_table_breakdown_precomputed` table is still materializing in the background. This is expected and you can proceed with the file work phase while it runs.

**Agent Instruction:** Wait for user response:
- ✅ "validated" → Proceed to Step 3.5.5 (Revert stablecoin_breakdown Macro), then continue to Step 3.6
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---

#### 3.5.5 Revert `stablecoin_breakdown` Macro

**⚠️ Important:** After the aggregation breakdown job's `agg_daily_stablecoin_breakdown_symbol` model completes, revert the `stablecoin_breakdown` macro modification. The full aggregation breakdown job will continue running in the background, but the macro modification is no longer needed.

**Agent Instruction:** Revert the `stablecoin_breakdown` macro modification.

**File to revert:**
```
$DBT_DIR/macros/stablecoins/stablecoin_breakdown.sql
```

**Command:**
```bash
cd $DBT_DIR
git checkout HEAD -- macros/stablecoins/stablecoin_breakdown.sql
```

**Verify reversion:**
```bash
cd $DBT_DIR
git status macros/stablecoins/stablecoin_breakdown.sql
```

**Expected output:** The file should show as clean (no modifications).

**Agent Confirmation:**
```
✅ stablecoin_breakdown macro has been reverted!

The macro modification is no longer needed. The aggregation breakdown job will continue running in the background with the original macro.

Proceeding to Step 3.6 (File Work Phase).
```

---

#### 3.6 File Work Phase

**Agent Instruction:** This step begins immediately after Validation Checkpoint 3. The `dim_stablecoin_table_breakdown_precomputed` table may still be materializing in the background - that's fine. Proceed with all file work now.

**Important:** Continue monitoring the agg breakdown job terminal in the background while performing these steps.

##### 3.6.1 Create Project Structure (dbt)

**This is a PER-UNIQUE-SYMBOL operation** — Create one project folder, one metrics file, run one dbt build, and generate one schema for each unique stablecoin symbol (not per intake row).

**Multi-chain note:** If newUSD appears on both Ethereum and Arbitrum in the intake table, create only ONE project folder (`newusd/core/`), ONE metrics file (`ez_newusd_metrics.sql`), run `dbt build` ONCE, and run `make generate_schema` ONCE with `newusd`. The metrics file aggregates data from ALL chains automatically.

**Actions for each UNIQUE stablecoin symbol:**

###### 1. Create folder structure:

```bash
mkdir -p $DBT_DIR/models/projects/{symbol}/core
```

Example for jupUSD:
```bash
mkdir -p $DBT_DIR/models/projects/jupusd/core
```

###### 2. Create metrics file:

**Path:** `$DBT_DIR/models/projects/{symbol}/core/ez_{symbol}_metrics.sql`

###### 3. Copy template content:

- **Source:** `$DBT_DIR/models/projects/usdc/core/ez_usdc_metrics.sql`
- **Destination:** `$DBT_DIR/models/projects/{symbol}/core/ez_{symbol}_metrics.sql`

###### 4. Update the new file:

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

###### 5. Build the metrics table (dbt):

**Agent Instruction:** Navigate to the dbt repository and run dbt build for each stablecoin.

**For each stablecoin, execute:**
```bash
cd $DBT_DIR
dbt build -s ez_{symbol}_metrics --target prod
```

**Example for jupUSD:**
```bash
cd $DBT_DIR
dbt build -s ez_jupusd_metrics --target prod
```

**Agent Monitoring:** Watch for successful completion message.

###### 6. Generate schema for each stablecoin:

**Agent Instruction:** For each stablecoin, run the schema generator and provide the Artemis ID when prompted.

**For each stablecoin:**
```bash
cd $DBT_DIR
make generate_schema
```

**When prompted with `"Enter Asset: "`**, enter the **Artemis ID** of the stablecoin:
- For jupUSD, enter: `jupusd`
- For newUSD, enter: `newusd`
- For eurUSD, enter: `eurusd`

**Important Notes:**
- The Artemis ID is the **lowercase symbol** from the intake table
- You must run `make generate_schema` separately for each stablecoin
- Wait for each schema generation to complete before running the next one

---

##### 3.6.2 Add Stablecoin(s) to Backend Services

**This is a PER-UNIQUE-SYMBOL operation** — Create one catalog adapter, one enum entry, and one metrics job entry for each unique stablecoin symbol (not per intake row).

**Multi-chain note:** If newUSD appears on both Ethereum and Arbitrum in the intake table, create only ONE catalog adapter (`newusd.py`), add only ONE entry to `StablecoinSymbols` (`NEWUSD = "newusd"`), and add only ONE entry to `daily_stablecoin_metrics_job`. The backend handles multi-chain data automatically.

**Agent Instruction:** Perform these file changes for all **unique stablecoin symbols** while the agg job continues running in the background.

###### Create the Catalog Adapter

**Directory:**
```
$BACKEND_DIR/artemis/catalog/adapters/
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

###### Add Symbol to `StablecoinSymbols`

**File:**
```
$BACKEND_DIR/artemis/core/stablecoins/utils.py
```

```python
class StablecoinSymbols(ExtendedEnum):
    __query_param__ = "symbols"

    # existing symbols ...
    JUPUSD = "jupusd"
    NEWUSD = "newusd"
    EURUSD = "eurusd"
```

###### Add Metrics to `daily_stablecoin_metrics_job`

**File:**
```
$BACKEND_DIR/artemis_dagster/jobs/primary_jobs/stablecoin_jobs.py
```

**Location:** Find the `daily_stablecoin_metrics_job` definition (around line 670) and add the new stablecoin metrics entry to the `selection` list.

**Format:** Add `"core/ez_{symbol}_metrics"` to the selection list. The entries are roughly in alphabetical order, so insert the new entry in the appropriate position.

**Example (jupUSD):**
```python
daily_stablecoin_metrics_job = define_asset_job(
    "daily_stablecoin_metrics_job",
    tags={"owner": "Chris Rogers"},
    selection=[
        "core/ez_a7a5_metrics",
        # ... existing entries ...
        "core/ez_jupusd_metrics",  # Add new entry here
    ],
)
```

**Example (newUSD):**
```python
        # ... existing entries ...
        "core/ez_mim_metrics",
        "core/ez_newusd_metrics",  # Insert alphabetically
        "core/ez_pyusd_metrics",
        # ... existing entries ...
```

**Important Notes:**
- Add one entry per **unique stablecoin symbol** (not per intake row)
- Insert the entry in alphabetical order within the list
- Use the format: `"core/ez_{lowercase_symbol}_metrics"`
- If a stablecoin appears on multiple chains, still add only ONE entry (the metrics file aggregates across all chains)

###### Update Pegged Currency (Non-USD Only)

**Skip this step entirely if all stablecoins are USD-denominated.**

**Update `gokustats-back-end`:**

**File:**
```
$BACKEND_DIR/artemis/core/stablecoins/utils.py
```

```python
@classmethod
def get_pegged_currency(cls, symbol):
    match symbol:
        case StablecoinSymbols.EURUSD.value:
            return "eur"
        # Add other non-USD stablecoins...
```

**Update `artemis-data-svc`:**

**File:**
```
$DATA_SVC_DIR/src/app/helpers/stablecoin_helpers.py
```

```python
@classmethod
def get_pegged_currency(cls, symbol: str) -> str:
    if symbol == "eurusd":
        return "eur"
    # Add other non-USD stablecoins...
```

###### Currency Code Reference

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

##### 3.6.3 Delete Configuration Files

Delete the generated YAML config files:

```bash
cd $DBT_DIR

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

---

### ⏸️ VALIDATION CHECKPOINT 4

**Agent Instruction:** After completing all file work, pause and alert the user to verify the ez_metrics tables.

**Alert Message:**
```
✅ File work phase completed!

Summary:
✅ Project folders created for all stablecoins
✅ Metrics files created and configured  
✅ dbt build completed for all ez_{symbol}_metrics
✅ Schemas generated for all stablecoins
✅ Backend service files created/updated
✅ Config files deleted

⏸️ VALIDATION CHECKPOINT - Verify ez_metrics Tables

Before creating GitHub PRs, please verify the ez_metrics tables in Snowflake:
```

```sql
-- For each stablecoin, verify metrics data exists
SELECT * FROM {symbol}.core.ez_{symbol}_metrics
ORDER BY date DESC LIMIT 10;
-- Expected: Data should be present for the new stablecoin

-- Example for jupUSD:
SELECT * FROM jupusd.core.ez_jupusd_metrics
ORDER BY date DESC LIMIT 10;
```

**Agent Instruction:** Wait for user response:
- ✅ "validated" → Proceed to Step 3.7 (Create GitHub PRs)
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---

#### 3.7 Create GitHub Pull Requests

**Agent Instruction:** Create PRs for all 3 repositories with the changes made in this workflow.

##### Branch Naming Convention

| Repository | Branch Format | Example |
|------------|---------------|---------|
| dbt | `akhil/{stablecoin}` | `akhil/jupusd` |
| gokustats-back-end | `akhil/{stablecoin}-backend` | `akhil/jupusd-backend` |
| artemis-data-svc | `akhil/{stablecoin}-svc` | `akhil/jupusd-svc` |

##### PR 1: dbt Repository

```bash
cd $DBT_DIR

# Create and checkout branch
git checkout -b akhil/{stablecoin}

# Stage all changes
git add models/staging/*/fact_*_stablecoin_contracts.sql
git add models/projects/{symbol}/

# Note: Do NOT stage macro and model modifications - these are temporary and will be reverted
# Only stage permanent changes:
git add models/staging/*/fact_*_stablecoin_contracts.sql
git add models/projects/{symbol}/

# Commit with descriptive message
git commit -m "Add {Symbol} stablecoin to {chain}

- Added contract to fact_{chain}_stablecoin_contracts.sql
- Created ez_{symbol}_metrics.sql
- Generated schema for {symbol}"

# Push to remote
git push -u origin akhil/{stablecoin}
```

**Create PR via GitHub CLI (if available):**
```bash
gh pr create --title "Add {Symbol} stablecoin" --body "Adds {Symbol} stablecoin support to {chain}."
```

**Or create PR manually** by navigating to the repository in GitHub.

##### PR 2: gokustats-back-end Repository

```bash
cd $BACKEND_DIR

# Create and checkout branch
git checkout -b akhil/{stablecoin}-backend

# Stage all changes
git add artemis/catalog/adapters/{symbol}.py
git add artemis/core/stablecoins/utils.py
git add artemis_dagster/jobs/primary_jobs/stablecoin_jobs.py

# Commit with descriptive message
git commit -m "Add {Symbol} stablecoin backend support

- Created catalog adapter
- Added to StablecoinSymbols enum
- Added to daily_stablecoin_metrics_job
- Updated pegged currency (if applicable)"

# Push to remote
git push -u origin akhil/{stablecoin}-backend
```

**Create PR via GitHub CLI (if available):**
```bash
gh pr create --title "Add {Symbol} stablecoin backend support" --body "Adds backend support for {Symbol} stablecoin."
```

##### PR 3: artemis-data-svc Repository (if changes were made)

**Only create this PR if pegged currency updates were made for non-USD stablecoins.**

```bash
cd $DATA_SVC_DIR

# Create and checkout branch
git checkout -b akhil/{stablecoin}-svc

# Stage all changes
git add src/app/helpers/stablecoin_helpers.py

# Commit with descriptive message
git commit -m "Add {Symbol} pegged currency support

- Updated get_pegged_currency for {Symbol}"

# Push to remote
git push -u origin akhil/{stablecoin}-svc
```

**Create PR via GitHub CLI (if available):**
```bash
gh pr create --title "Add {Symbol} pegged currency support" --body "Adds pegged currency support for {Symbol} stablecoin."
```

**Agent Alert When PRs Created:**
```
🎉 GitHub Pull Requests created successfully!

PR Summary:
✅ dbt: akhil/{stablecoin} - PR created
✅ gokustats-back-end: akhil/{stablecoin}-backend - PR created
✅ artemis-data-svc: akhil/{stablecoin}-svc - PR created (if applicable)

Now waiting for dim_stablecoin_table_breakdown_precomputed to complete...
```

---

#### 3.8 Wait for Agg Job Completion

**Agent Instruction:** Continue monitoring the agg breakdown job terminal until `dim_stablecoin_table_breakdown_precomputed` completes.

**Monitor for:** `RUN_SUCCESS - Finished execution of run for "stablecoin_agg_breakdown_job"`

**Agent Alert When Complete:**
```
🎉 Aggregation Breakdown job has fully completed!

Job Summary:
✅ stablecoin_agg_breakdown_job: COMPLETED SUCCESSFULLY
✅ dim_stablecoin_table_breakdown_precomputed: MATERIALIZED

Ready to proceed to Part 2 (Iceberg Generation).
```

---

## Part 2: Iceberg Generation

### Step 4: Run Iceberg Job

**⚠️ Dependency:** Must wait for `stablecoin_agg_breakdown_job` to **fully complete** (including `dim_stablecoin_table_breakdown_precomputed`).

**Agent Instruction:** Open a NEW terminal window for this job and monitor continuously.

**Terminal Monitoring Instructions:**
- Open a new terminal for the Iceberg job
- Execute the job command
- Monitor for completion signal: `RUN_SUCCESS - Finished execution of run for "daily_duckdb_file_generation_job"`
- Watch for file generation errors
- Alert user immediately when job completes

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j daily_duckdb_file_generation_job
```

**Purpose:** Generate Iceberg/DuckDB files for the new stablecoin data.

**Agent Alert When Complete:**
```
🎉 Iceberg job has completed successfully!

Job Summary:
✅ daily_duckdb_file_generation_job: COMPLETED SUCCESSFULLY

DuckDB files have been generated for all stablecoins.

Ready to proceed to Validation Checkpoint 5.
```

---

### ⏸️ VALIDATION CHECKPOINT 5

**Agent Instruction:** Alert the user when the Iceberg job completes, then pause execution.

**Alert Message:**
```
✅ Iceberg job completed successfully!

⏸️ VALIDATION CHECKPOINT - Manual Verification Required

Please verify that the DuckDB files were generated correctly.

You can check:
1. File system for new Iceberg/DuckDB files related to your stablecoins
2. Or confirm in the Dagster logs (check the terminal window) that all files were created without errors

If you see any file generation errors or missing files, let me know.
```

**Agent Instruction:** Wait for user response:
- ✅ "validated" → Proceed to Part 3 (Workflow Complete)
- ❌ "issue found" → Troubleshoot (see Troubleshooting section)

---


## Part 3: Workflow Complete

**Agent Final Message:**
```
🎉🎉🎉 WORKFLOW COMPLETE! 🎉🎉🎉

All stablecoins have been successfully added to the Artemis stack!

Summary of completed steps:
✅ Part 1: dbt Pipeline - All jobs completed and validated
✅ File Work Phase - Project structure, backend services, configs deleted
✅ GitHub PRs - All pull requests created
✅ Part 2: Iceberg Generation - DuckDB files generated
✅ Temporary Modifications - All temporary macro and model changes automatically reverted

You can now close all terminal windows.

Stablecoins added:
{list all stablecoins from intake table}

GitHub PRs created:
- dbt: akhil/{stablecoin}
- gokustats-back-end: akhil/{stablecoin}-backend
- artemis-data-svc: akhil/{stablecoin}-svc (if applicable)

If you need to verify anything, you can run the validation queries again in Snowflake.
```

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
2. What error message did you see (from Dagster terminal output or Snowflake)?
3. What query results did you get vs. what was expected?
4. Can you copy the last 20-30 lines from the failed job's terminal window?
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
   - Check Dagster terminal output for the specific error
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

**Agent Instruction:** After the user confirms the fix, execute the rerun in a NEW terminal window with monitoring.

```bash
# After fixing the issue, rerun ONLY the failed chain job in a NEW terminal:
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j {chain}_stablecoin_job \
  -c $DBT_DIR/{chain}_stablecoin_config.yaml
```

**Agent Alert Template:**
```
🔄 Rerunning {chain}_stablecoin_job in a new terminal window...
I'm monitoring the job execution and will alert you when it completes.
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 1.

---

### If `stablecoin_silver_gold_job` Fails

**Diagnosis Steps:**

1. **Verify ALL chain jobs completed successfully**
   - Ask user: "Did all chain-specific jobs complete without errors? Check the terminal windows for RUN_SUCCESS messages."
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

**Agent Instruction:** Execute the rerun in a NEW terminal window with monitoring.

```bash
# Rerun the silver/gold job in a NEW terminal
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_silver_gold_job \
  -c $DBT_DIR/silver_gold_config.yaml
```

**Agent Alert:**
```
🔄 Rerunning stablecoin_silver_gold_job in a new terminal window...
I'm monitoring the job execution and will alert you when it completes.
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 2.

---

### If `stablecoin_agg_breakdown_job` Fails

**Diagnosis Steps:**

1. **Verify silver/gold job completed successfully**
   - Ask user: "Did the stablecoin_silver_gold_job complete without errors? Check the terminal window for RUN_SUCCESS."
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

**Agent Instruction:** Execute the rerun in a NEW terminal window with monitoring.

```bash
# Rerun the agg breakdown job in a NEW terminal
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j stablecoin_agg_breakdown_job \
  -c $DBT_DIR/agg_breakdown_config.yaml
```

**Agent Alert:**
```
🔄 Rerunning stablecoin_agg_breakdown_job in a new terminal window...
I'm monitoring the job execution and will alert you when it completes.

Remember: I'll notify you when 'agg_daily_stablecoin_breakdown_symbol' completes so you can proceed with Step 3.6.
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 3.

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
   - "Check the terminal window for specific file system errors"

3. **Check terminal output for specific errors**
   - Network issues connecting to data source
   - Memory issues processing large datasets
   - File path issues

**Resolution:**

After fixing any issues:

**Agent Instruction:** Execute the rerun in a NEW terminal window with monitoring.

```bash
# Rerun the Iceberg job in a NEW terminal
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute \
  -f artemis_dagster/primary_definitions.py \
  -j daily_duckdb_file_generation_job
```

**Agent Alert:**
```
🔄 Rerunning daily_duckdb_file_generation_job in a new terminal window...
I'm monitoring the job execution and will alert you when it completes.
```

**Agent Instruction:** After the rerun completes, return to Validation Checkpoint 5.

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
1. Share the full error message from the terminal window with the user
2. Ask if they recognize the error or have seen it before
3. Suggest checking the complete terminal output for more context
4. Offer to research the specific error if needed

---

## Final Checklist

**Reminder:** Count unique symbols and unique chains from your intake table:
- **Per-intake-row:** Contract additions (one per row)
- **Per-unique-chain:** Chain jobs, chain config files
- **Per-unique-symbol:** Project folders, metrics files, catalog adapters, enum entries, metrics job entries, Snowflake databases/warehouses

### Prerequisites (Verified Before Start)

- [ ] Snowflake databases exist: one per **unique symbol** (`{symbol}`)
- [ ] Snowflake warehouses exist: one per **unique symbol** (`{SYMBOL}`)

### Part 1: dbt Pipeline Jobs (Per-Chain Operations)

- [ ] All contracts added to respective `fact_{chain}_stablecoin_contracts.sql` files (one row per intake row)
- [ ] Config files generated (one per unique chain + silver/gold + agg)
- [ ] Macros and models modified for `list_stablecoin_address` support (Step 3.2.5)
- [ ] All chain-specific jobs completed successfully - one per **unique chain** (Validation Checkpoint 1)
- [ ] Chain-specific temporary modifications reverted (Step 3.3.5)
- [ ] Silver/gold job completed - `stablecoin_silver_gold_job` (Validation Checkpoint 2)
- [ ] `stablecoin_breakdown` macro modified for aggregate backfill (Step 3.4.5)
- [ ] Agg breakdown job started - `stablecoin_agg_breakdown_job`
- [ ] `agg_daily_stablecoin_breakdown_symbol` model completed (Validation Checkpoint 3)
- [ ] `stablecoin_breakdown` macro reverted (Step 3.5.5)

### File Work Phase - Per-Symbol Operations (While dim_stablecoin_table runs in background)

- [ ] Project folders created - one per **unique symbol** (`$DBT_DIR/models/projects/{symbol}/core/`)
- [ ] `ez_{symbol}_metrics.sql` files created - one per **unique symbol**
- [ ] dbt build completed - once per **unique symbol**
- [ ] Schemas generated - once per **unique symbol** (Artemis IDs provided)
- [ ] Catalog adapters created - one per **unique symbol** (`$BACKEND_DIR/artemis/catalog/adapters/{symbol}.py`)
- [ ] Symbols added to `StablecoinSymbols` enum - one entry per **unique symbol**
- [ ] Metrics added to `daily_stablecoin_metrics_job` - one entry per **unique symbol** (`artemis_dagster/jobs/primary_jobs/stablecoin_jobs.py`)
- [ ] Pegged currency updated in both repos (if non-USD)
- [ ] All YAML config files deleted
- [ ] ez_metrics tables verified (Validation Checkpoint 4)

### GitHub PRs

- [ ] dbt PR created: `akhil/{stablecoin}`
- [ ] gokustats-back-end PR created: `akhil/{stablecoin}-backend`
- [ ] artemis-data-svc PR created: `akhil/{stablecoin}-svc` (if non-USD)

### Part 2: Iceberg Generation (After dim_stablecoin_table completes)

- [ ] `dim_stablecoin_table_breakdown_precomputed` completed
- [ ] DuckDB file generation job completed - `daily_duckdb_file_generation_job` (Validation Checkpoint 5)

### Part 3: Workflow Complete

- [ ] All terminal windows closed
- [ ] User notified of completion