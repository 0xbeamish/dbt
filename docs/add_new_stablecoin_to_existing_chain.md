# Adding a New Stablecoin to an Existing Chain

This guide documents the steps to add a new stablecoin to an existing chain (e.g., Solana).

## Prerequisites

- Access to the gokustats-back-end repository
- 1Password CLI configured with **Artemis Analytics** account (`artemisxyz.1password.com`)

---

## Step 1: Add Stablecoin to the Contracts Table

Edit the stablecoin contracts SQL file for the target chain. For Solana:

**File**: `dbt/models/staging/solana/fact_solana_stablecoin_contracts.sql`

Add a new row with the stablecoin details:

```sql
('SYMBOL', 'CONTRACT_ADDRESS', DECIMALS, 'COINGECKO_ID', INITIAL_SUPPLY)
```

**Example** (jupUSD):
```sql
('jupUSD', 'JuprjznTrTSp2UFa3ZBUFgwdAmtZCq4MQCwysN55USD', 6, 'jupusd', 0)
```

---

## Step 2: Update the Config YAML

Edit `dbt/__add_new_stablecoin_to_existing_chain_config__.yaml`:

```yaml
execution: {}
loggers: {}
ops:
  open_source_snowflake_dbt_assets:
    config:
      full_refresh: False
      contract_address: "YOUR_CONTRACT_ADDRESS_HERE"
resources: {}
```

> **Important**: Do NOT use dashes before field names (use `full_refresh`, not `-full_refresh`)

---

## Step 3: Run the Dagster Job

### 3.1 Navigate to gokustats-back-end

```bash
cd /Users/akhilvajjhala/DuneAnalytics/dex_trades/gokustats-back-end
```

### 3.2 Sign in to 1Password (Artemis Analytics account)

```bash
eval $(op signin --account artemisxyz.1password.com)
```

Approve the authentication prompt when it appears.

### 3.3 Run the full command

```bash
export OP_ACCOUNT=artemisxyz.1password.com && \
source syncenv && \
unset AWS_ACCESS_KEY_ID && \
dagster job execute -f artemis_dagster/primary_definitions.py -j solana_stablecoin_job -c /Users/akhilvajjhala/DuneAnalytics/dex_trades/dbt/__add_new_stablecoin_to_existing_chain_config__.yaml
```

> **Note**: `unset AWS_ACCESS_KEY_ID` is required because `syncenv` sets this variable which can cause issues.

---

## Expected Output

The job should complete with output similar to:

```
Completed successfully
Done. PASS=11 WARN=0 ERROR=0 SKIP=0 TOTAL=11
RUN_SUCCESS - Finished execution of run for "solana_stablecoin_job"
```

---

## 1Password Account Reference

| Account Name | URL | Use Case |
|--------------|-----|----------|
| Artemis Analytics | `artemisxyz.1password.com` | ✅ Use this one |
| Artemis Team | `artemisteam.1password.com` | ❌ Not for this workflow |

---

## Troubleshooting

### "multiple accounts found" error
Set the account explicitly:
```bash
export OP_ACCOUNT=artemisxyz.1password.com
```

### "command not found: dagjob"
The `dagjob` alias doesn't work in non-interactive shells. Use the full dagster command instead:
```bash
dagster job execute -f artemis_dagster/primary_definitions.py -j solana_stablecoin_job -c CONFIG_PATH
```

### Missing environment variables (e.g., BIGQUERY_DEPRECATED_JSON)
1Password authentication failed. Re-run `op signin` and approve the prompt.

