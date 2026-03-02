# Add x402 Chain

Add a new blockchain to the x402 wash trading detection pipeline.

## Usage

```
/add-x402-chain <chain_name>
```

**Examples:**
```
/add-x402-chain arbitrum
/add-x402-chain avalanche
```

---

## Overview

The x402 pipeline detects wash trading (self-payments and funded buyer-seller pairs) for the x402 AI payment protocol. Each chain requires:

1. **6 new model files** (fact table + 5 intermediate tables)
2. **Updates to 3 union models** (addresses, funded_pairs, all_txns)
3. **Facilitator seed data**
4. **DEV testing** then **PROD deployment**

---

## Step 1: Create Model Files

### 1.1 Determine Data Source

| Source Type | Example Chains | Source Pattern |
|-------------|----------------|----------------|
| Flipside | arbitrum, avalanche, bsc, base, polygon | `{{ source('<CHAIN>_FLIPSIDE', 'table') }}` |
| Dune | sei | `{{ source('sei_dune', 'table') }}` |

### 1.2 Find Chain Launch Date

Search for the first AuthorizationUsed event (x402 signature):
```sql
SELECT MIN(block_timestamp)::date as launch_date
FROM <SOURCE>.fact_event_logs
WHERE topics[0]::STRING = '0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5'
```

### 1.3 Create Model Files

Copy from an existing EVM chain (e.g., arbitrum) and modify:

```
models/staging/x402/<chain>/
  fact_x402_<chain>_txns.sql           # Core transaction extraction

models/staging/x402/
  int_x402_token_prices_<chain>.sql    # Token price lookups (coingecko)
  int_x402_relevant_transfers_<chain>.sql  # Filter stablecoin transfers
  int_x402_seller_outflows_<chain>.sql     # Seller transfer aggregation
  int_x402_buyer_inflows_<chain>.sql       # Buyer transfer aggregation
  int_x402_funded_pairs_<chain>.sql        # Wash trading detection
```

**Key modifications for each file:**
- Change chain name in `WHERE chain = '<chain>'`
- Update source references to correct Flipside/Dune source
- Set correct launch date in date filters
- Update warehouse config if needed

### 1.4 Reference Templates

**Flipside EVM chains:** Use `models/staging/x402/arbitrum/` as template
**Dune chains:** Use `models/staging/x402/sei/` as template

---

## Step 2: Update Union Models

### 2.1 int_x402_addresses.sql

Add CTE and UNION for the new chain:

```sql
, <chain>_addresses AS (
    SELECT DISTINCT LOWER(buyer_address) AS address, '<chain>' AS chain FROM {{ ref('fact_x402_<chain>_txns') }}
    UNION
    SELECT DISTINCT LOWER(seller_address) AS address, '<chain>' AS chain FROM {{ ref('fact_x402_<chain>_txns') }}
)

-- Add to final UNION ALL:
UNION ALL
SELECT address, chain FROM <chain>_addresses
```

### 2.2 int_x402_funded_pairs.sql

Add UNION ALL for the new chain:

```sql
UNION ALL

SELECT buyer_address, seller_address, chain, date, funding_depth
FROM {{ ref('int_x402_funded_pairs_<chain>') }}
```

### 2.3 fact_x402_all_txns.sql

Add full CTE chain for the new chain (copy pattern from existing chains):
- `<chain>_deduped`
- `<chain>_raw`
- `<chain>_wallets`
- `<chain>_aggregated`
- `<chain>_txns`

And add to final UNION ALL.

---

## Step 3: Add Facilitators

### 3.1 Find Facilitators

Query for addresses that have sent x402 transactions:
```sql
SELECT DISTINCT from_address as facilitator_address
FROM <SOURCE>.fact_transactions t
WHERE EXISTS (
    SELECT 1 FROM <SOURCE>.fact_event_logs e
    WHERE e.tx_hash = t.tx_hash
    AND e.topics[0]::STRING = '0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5'
)
```

### 3.2 Update Seed File

Add facilitators to `seeds/dim_x402_manual_facilitators.csv`:
```csv
facilitator_name,facilitator_address,chain
<name>,<address>,<chain>
```

---

## Step 4: Test in DEV

### 4.1 Build Pipeline in Order

```bash
cd ~/dbt && source syncenv  # Answer 'n' to drop schema

# 1. Seeds & facilitators
dbt seed -s dim_x402_manual_facilitators
dbt run -s dim_x402_facilitators

# 2. Token prices (new chain)
dbt run -s int_x402_token_prices_<chain> --full-refresh

# 3. Fact table (new chain)
dbt run -s fact_x402_<chain>_txns --vars '{"backfill_date": "<launch_date>"}' --full-refresh

# 4. Addresses (full refresh to include new chain)
dbt run -s int_x402_addresses --full-refresh

# 5. Intermediate models (new chain)
dbt run -s int_x402_relevant_transfers_<chain> int_x402_seller_outflows_<chain> int_x402_buyer_inflows_<chain> int_x402_funded_pairs_<chain> --vars '{"backfill_start_date": "<launch_date>", "backfill_end_date": "<today>"}' --full-refresh

# 6. Funded pairs union
dbt run -s int_x402_funded_pairs --full-refresh

# 7. All txns (selective backfill)
dbt run -s fact_x402_all_txns --vars '{"backfill_chains": ["<chain>"]}'
```

### 4.2 Verify DEV Results

```sql
-- Check fact table
SELECT COUNT(*) as txns, SUM(amount_usd) as volume
FROM DEV.DEV_LUCAS.fact_x402_<chain>_txns;

-- Check wash trading detection
SELECT COUNT(*) as funded_pairs
FROM DEV.DEV_LUCAS.int_x402_funded_pairs_<chain>;

-- Check aggregated table
SELECT chain, COUNT(*) as txns, SUM(amount_usd) as volume
FROM DEV.DEV_LUCAS.fact_x402_all_txns
WHERE chain = '<chain>'
GROUP BY chain;
```

---

## Step 5: Deploy to PROD

**Important:** Never run `--target prod` commands directly. Provide for manual execution.

### 5.1 Merge PR First

```bash
gh pr create --title "feat(x402): add <chain> support" --body "..."
# After review, merge the PR
```

### 5.2 PROD Deployment Commands

```bash
cd ~/dbt && source syncenv

# Phase 1: Seeds & facilitators
dbt seed -s dim_x402_manual_facilitators --target prod
dbt run -s dim_x402_facilitators --target prod

# Phase 2: Token prices
dbt run -s int_x402_token_prices_<chain> --target prod --full-refresh

# Phase 3: Fact table
dbt run -s fact_x402_<chain>_txns --target prod --vars '{"backfill_date": "<launch_date>"}' --full-refresh

# Phase 4: Addresses
dbt run -s int_x402_addresses --target prod --full-refresh

# Phase 5: Intermediate models
dbt run -s int_x402_relevant_transfers_<chain> int_x402_seller_outflows_<chain> int_x402_buyer_inflows_<chain> int_x402_funded_pairs_<chain> --target prod --vars '{"backfill_start_date": "<launch_date>", "backfill_end_date": "<today>"}'

# Phase 6: Funded pairs union (VIEW)
dbt run -s int_x402_funded_pairs --target prod

# Phase 7: All txns (selective backfill)
dbt run -s fact_x402_all_txns --target prod --vars '{"backfill_chains": ["<chain>"]}'

# Phase 8: Downstream models
dbt run -s fact_x402_agg_txns fact_x402_server_leaderboard_daily ez_x402_metrics_by_version ez_x402_metrics_by_category ez_x402_metrics_by_chain ez_x402_metrics --target prod --full-refresh
```

### 5.3 Verify PROD Results

```sql
-- Check all chains in aggregated table
SELECT chain, COUNT(*) as txns, SUM(amount_usd) as volume
FROM PC_DBT_DB.PROD.fact_x402_all_txns
GROUP BY chain
ORDER BY txns DESC;

-- Check fraud detection
SELECT chain,
    COUNT(*) as total_txns,
    SUM(CASE WHEN fraud_flag = 1 THEN 1 ELSE 0 END) as fraud_txns,
    ROUND(100.0 * SUM(CASE WHEN fraud_flag = 1 THEN 1 ELSE 0 END) / COUNT(*), 2) as fraud_pct
FROM PC_DBT_DB.PROD.fact_x402_all_txns
WHERE chain = '<chain>'
GROUP BY chain;

-- Check metrics table
SELECT chain, SUM(txns) as total_txns, SUM(volume) as total_volume
FROM X402.PROD_CORE.EZ_METRICS_BY_CHAIN
WHERE chain = '<chain>'
GROUP BY chain;
```

---

## Adding Multiple Chains at Once

When adding multiple chains simultaneously, you can batch commands:

```bash
# Phase 2-3: Token prices & fact tables (parallel)
dbt run -s int_x402_token_prices_<chain1> int_x402_token_prices_<chain2> --target prod --full-refresh
dbt run -s fact_x402_<chain1>_txns fact_x402_<chain2>_txns --target prod --vars '{"backfill_date": "<earliest_launch>"}' --full-refresh

# Phase 5: All intermediate models (parallel)
dbt run -s int_x402_relevant_transfers_<chain1> int_x402_relevant_transfers_<chain2> int_x402_seller_outflows_<chain1> int_x402_buyer_inflows_<chain1> ... --target prod --vars '{"backfill_start_date": "<earliest_launch>", "backfill_end_date": "<today>"}'

# Phase 7: Selective backfill for multiple chains
dbt run -s fact_x402_all_txns --target prod --vars '{"backfill_chains": ["<chain1>", "<chain2>"]}'
```

---

## Key Variables

| Variable | Purpose | Example |
|----------|---------|---------|
| `backfill_date` | Fact table historical backfill | `"2025-10-21"` |
| `backfill_start_date` | Intermediate model start date | `"2025-10-21"` |
| `backfill_end_date` | Intermediate model end date | `"2026-02-16"` |
| `backfill_chains` | Selective chain refresh in fact_x402_all_txns | `["arbitrum", "bsc"]` |

---

## Troubleshooting

### "Object does not exist" error
- Check if upstream models (token_prices, facilitators) are built first
- Verify source tables exist in Flipside/Dune

### No data in fact table
- Verify facilitators are registered for the chain
- Check if AuthorizationUsed events exist on the chain
- Confirm launch date is correct

### No wash trading detected
- This may be normal for low-volume chains
- Verify seller_outflows and buyer_inflows have data
- Check if relevant_transfers is populated

---

## Related Files

- `models/staging/x402/` - All x402 models
- `seeds/dim_x402_manual_facilitators.csv` - Facilitator registry
- `models/projects/x402/core/` - Downstream metrics models

## Related Commands

- `/dbt-build` - Build individual models
- `/snowflake-query` - Run ad-hoc Snowflake queries (managed via claudefather repo if missing)
