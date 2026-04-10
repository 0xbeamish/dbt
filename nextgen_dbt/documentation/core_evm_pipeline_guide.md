# Core EVM Pipeline Guide

**Scope:** `fact_evm_decoded_events` → `fact_evm_token_transfers` → `fact_evm_address_balances` + enrichment views

**Last updated:** 2026-04-08

---

## 1. System Architecture

```
Gold per-chain models (gold_ethereum_events, gold_ink_events, ...)
    ↓ UNION ALL via evm_chains_config()
fact_evm_events (unified raw events, 66B+ rows)
    ↓ INNER JOIN gold_events_metadata (ABI registry)
fact_evm_decoded_events (decode UDF, delete+insert)
    ↓ INNER JOIN gold_events_metadata WHERE event_category = 'token_transfer'
fact_evm_token_transfers (extraction + transfer_category, delete+insert)
    ↓ Unpivot (credit/debit) → daily aggregate → running balance
fact_evm_address_balances (cumulative balance_raw, delete+insert or merge)
    ↓ LEFT JOIN dims
vw_evm_address_balances_enriched (decimals, pricing, token identity, reserves)
    ↓ LEFT JOIN address labels
vw_evm_address_balances_labeled (entity classification, is_wallet)
```

### Design Principle: Immutable Facts + View-Resolved Enrichment

Base tables store **only raw on-chain state** — no decimals, no pricing, no labels, no classifications. All dim-driven enrichment is computed in views, which are always fresh. This means:

- **Decimals fix?** View reflects it instantly. No table rebuild.
- **New stablecoin classified?** View's `token_asset_class` changes. No table rebuild.
- **Price correction?** View's `balance_usd` updates. No table rebuild.
- **Address relabeled?** Labeled view updates. No table rebuild.

The only time the base table needs rebuilding is when **upstream on-chain data changes** (new transfers, corrected transfers, new chains).

---

## 2. Model Reference

| Model | What it stores | Strategy | Unique Key | Cluster Key |
|-------|---------------|----------|------------|-------------|
| `fact_evm_decoded_events` | decoded_log (UDF output) | delete+insert | (chain, date) | (chain, date) |
| `fact_evm_token_transfers` | from_address, to_address, amount_raw, transfer_category | delete+insert | (chain, date) | (chain, date) |
| `fact_evm_address_balances` | balance_raw, daily flows, transfer_count | delete+insert *(merge variant testing)* | (chain, date) | (chain, date) |
| `vw_evm_address_balances_enriched` | balance_native/usd, token identity, reserves, circulating supply | view | N/A | N/A |
| `vw_evm_address_balances_labeled` | address labels, is_wallet | view | N/A | N/A |

### What each base table does NOT store

| Column | Not on base table | Resolved in |
|--------|-------------------|-------------|
| `amount_native` / `balance_native` | Requires decimals from CoinGecko | Enriched view |
| `amount_usd` / `balance_usd` | Requires daily prices | Enriched view |
| `token_asset_class` (stablecoin, etc.) | Dim classification | Enriched view |
| `event_type`, `event_category` | Dim classification (token_transfers) | Enriched view |
| `balance_circulating_*` | Reserve detection via protocol_contracts | Enriched view |
| Address labels, is_wallet | Volatile dim | Labeled view |

---

## 3. Parameter Reference

### All models

| Parameter | Default | Description |
|-----------|---------|-------------|
| `only_run_chains` | `[]` | Restrict to specific chains. Overrides gate macros. |
| `lookback_days` | `3` | Days of history to reprocess. Increase after missed runs. |
| `fully_backfill_chains` | `[]` | Full-history recompute for named chains. |
| `override_warehouse` | none | Override Snowflake warehouse for the run. |

### decoded_events + token_transfers

| Parameter | Default | Description |
|-----------|---------|-------------|
| `fully_backfill_events` | `[]` | Force backfill for `[{"topic_zero": "0x...", "itc": 2}]` pairs. |
| `fully_backfill_contracts` | `[]` | Full-history recompute for contract addresses (token_transfers only). |
| `allow_full_refresh_evm_decoded_events` | `false` | Must be `true` to allow `--full-refresh`. |
| `allow_full_refresh_evm_token_transfers` | `false` | Must be `true` to allow `--full-refresh`. |

### address_balances

| Parameter | Default | Description |
|-----------|---------|-------------|
| `fully_backfill_contracts` | `[]` | Full-history balance recompute for token contract addresses. |
| `fully_backfill_addresses` | `[]` | Full-history balance recompute for wallet addresses. |
| `allow_full_refresh_evm_address_balances` | `false` | Must be `true` to allow `--full-refresh`. |

### How backfill parameters interact

When backfill vars are set, the model:
1. **Widens the source scan** (CTE filter): includes all historical data for the backfill targets
2. **Widens the target scope** (pred filter): DELETE/MERGE reaches historical rows for those targets
3. **Excludes from carry-forward**: backfill targets recompute from genesis (balance starts at 0)

All backfill targets are consolidated into a single bridge temp table (`_ab_backfill_targets`). Both CTE and pred filter reference this table — single source of truth.

---

## 4. Rollout Control

### Gate macros

| Macro | Controls | Location |
|-------|----------|----------|
| `evm_chains_config()` | Master chain registry (blocks, events, txns, traces) | `macros/config/evm_chains_config.sql` |
| `address_balances_enabled_chains()` | Which chains address_balances processes by default | `macros/config/evm_chains_config.sql` |

### How the gate works

```python
{% set only_run_chains = var('only_run_chains', []) %}
{% if only_run_chains | length == 0 %}
    {% set only_run_chains = address_balances_enabled_chains() %}
{% endif %}
```

- **No var set**: processes only gate-enabled chains (e.g., `['tempo']`)
- **Var set**: overrides the gate entirely
- **Lifecycle**: start restrictive → add chains as validated → remove gate when all chains pass

### Rollout sequence

| Phase | Chains | Purpose |
|-------|--------|---------|
| 1 | tempo | Correctness validation, strategy comparison (merge vs delete+insert) |
| 2 | + plasma, codex, ink | Multi-chain incremental, new chain detection |
| 3 | + celo, kaia, sonic, hyperevm | Scale testing, warehouse sizing |
| 4 | + ethereum, arbitrum, polygon, base, bsc | Carry-forward performance at scale |
| 5 | All 26 chains | Remove gate macro |

---

## 5. Detection Systems

### decoded_events & token_transfers: Dimension-change detection

Both models track changes to `gold_events_metadata` via per-chain watermarks in `CORE.REGISTRY.metadata_recency`:

```
Watermark = MAX(effective_start_ts) from gold_events_metadata WHERE is_current = TRUE
```

**Detection flow:**
1. Read `MIN(synced_through_ts)` across processing chains
2. Query dim for entries with `effective_start_ts > synced_through`
3. Apply output-hash suppression (skip if only classification columns changed)
4. Materialize detected events into bridge temp table
5. Both CTE and pred filter reference the bridge table
6. Post-hook advances watermark after successful run

**Safety mechanisms:**
- Ratio-based rebuild detection (>50% dim changed → skip detection, lookback-only)
- Safety cap (>10K events → skip detection)
- Output-hash suppression prevents false-positive backfills

### address_balances: No dimension tracking (V1)

Address_balances has **no dimension to track** — all dim-driven columns are resolved in views. Detection is limited to:

- **New chain detection** (execute block): compares chains in token_transfers vs address_balances
- **Manual backfill vars**: `fully_backfill_chains`, `fully_backfill_contracts`, `fully_backfill_addresses`

Future: upstream data freshness tracking via metadata_recency watermarks (track latest block_date processed per chain).

---

## 6. Bridge Table Patterns

| Model | Bridge table | Schema | Created in |
|-------|-------------|--------|-----------|
| decoded_events | `_de_detected_events` | `(topic_zero VARCHAR, indexed_topic_count NUMBER)` | Execute block |
| token_transfers | `_tt_detected_events` | `(topic_zero VARCHAR, indexed_topic_count NUMBER)` | Execute block |
| address_balances | `_ab_backfill_targets` | `(backfill_type VARCHAR, backfill_value VARCHAR)` | Execute block |

### Why bridge tables exist

dbt's `config()` is a no-op at run time. `incremental_predicates` are locked at parse time. Bridge tables are created at execute time and referenced via SQL subquery at query time — bridging the gap.

### address_balances bridge consolidation

All three backfill dimensions (chains, contracts, addresses) are consolidated into one table with a type discriminator:

```sql
SELECT * FROM _ab_backfill_targets;
-- backfill_type | backfill_value
-- 'chain'       | 'ethereum'
-- 'contract'    | '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'
-- 'address'     | '0xAlice...'
```

CTE and pred filter use typed subqueries:
```sql
-- CTE (source: token_transfers, address split across from/to)
OR from_address IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'address')
OR to_address IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'address')

-- Pred (target: address_balances, single address column)
OR dbt_internal_dest.address IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'address')
```

---

## 7. View Layer Architecture

### Token transfers views

```
fact_evm_token_transfers
  → vw_evm_token_transfers_enriched
      Joins: chains_metadata, coingecko_contract_metadata, daily_token_prices,
             gold_events_metadata, gold_protocol_contracts (token + from + to)
      Adds: amount_native, amount_usd, event_type/category, token identity,
            reserve detection, transfer_classification, supply impact flags
  → vw_evm_token_transfers_labeled
      Joins: dim_all_addresses_labeled_gold (from + to), eoa_addresses
      Adds: from/to labels, is_from_wallet, is_to_wallet
  → vw_evm_token_transfers_asof
      Joins: dim_address_labels with temporal predicate
      Adds: point-in-time labels (scaffolded)
```

### Address balances views

```
fact_evm_address_balances
  → vw_evm_address_balances_enriched
      Joins: chains_metadata, coingecko_contract_metadata, daily_token_prices,
             gold_protocol_contracts (token identity + address reserve detection)
      Adds: balance_native, balance_usd, daily flow amounts (native/usd),
            token_symbol, token_asset_class, reserve detection,
            balance_circulating_native, balance_circulating_usd
  → vw_evm_address_balances_labeled
      Joins: dim_all_addresses_labeled_gold, eoa_addresses
      Adds: label_name, application_id, category_id, is_wallet
  → vw_evm_current_balances
      QUALIFY ROW_NUMBER() OVER (PARTITION BY chain, address, contract ORDER BY date DESC) = 1
      One row per position — latest known balance with full enrichment
```

### Stablecoin supply query

```sql
SELECT *
FROM GOLD.EVM.vw_address_balances_enriched
WHERE token_asset_class = 'stablecoin'
```

No separate pipeline. The dim-driven `token_asset_class` filter replaces 26 per-chain `fact_{chain}_stablecoin_contracts` seed tables.

### Forward-fill is a query pattern, not a storage pattern

The base table is sparse (~10-15B rows, ~500GB-1TB). Legacy forward-filled stablecoin tables were 719B rows at 34TB. The same results are achievable via query-time patterns:

**Circulating supply (daily trending, one token) — flow-based cumsum:**
```sql
-- Equivalent to legacy: SUM(forward-filled per-address balances)
-- But without materializing 719B rows. Uses aggregate flows instead.
WITH daily_change AS (
    SELECT block_date, SUM(daily_net_flow_raw) AS net_change
    FROM GOLD.EVM.ADDRESS_BALANCES ab
    WHERE chain = 'ethereum' AND contract_address = '0xUSDC...'
      AND NOT EXISTS (  -- Exclude reserves for circulating supply
          SELECT 1 FROM GOLD.PROTOCOLS_METADATA.protocol_contracts pc
          WHERE pc.contract_address = ab.address
            AND pc.parent_contract_address = ab.contract_address
            AND pc.contract_type IN ('treasury', 'bridge')
            AND pc.artemis_chain_id = ab.artemis_chain_id AND pc.is_current = true
      )
    GROUP BY 1
),
cumulative_supply AS (
    SELECT block_date,
           SUM(net_change) OVER (ORDER BY block_date ROWS UNBOUNDED PRECEDING) AS supply_raw
    FROM daily_change
)
-- Forward-fill the 1-row-per-date aggregate for complete daily series
SELECT d.date,
       LAST_VALUE(cs.supply_raw IGNORE NULLS) OVER (ORDER BY d.date ROWS UNBOUNDED PRECEDING) AS supply_raw
FROM date_spine d
LEFT JOIN cumulative_supply cs ON d.date = cs.block_date
```

**TVL (protocol-specific, daily trending):**
```sql
WITH protocol_flows AS (
    SELECT ab.block_date, ab.contract_address,
           SUM(ab.daily_net_flow_raw) AS net_flow
    FROM GOLD.EVM.ADDRESS_BALANCES ab
    INNER JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts pc
        ON ab.address = pc.contract_address
        AND ab.artemis_chain_id = pc.artemis_chain_id
        AND pc.protocol_code = 'uniswap' AND pc.is_current = true
    WHERE ab.chain = 'ethereum'
    GROUP BY 1, 2
)
SELECT block_date, contract_address,
       SUM(net_flow) OVER (PARTITION BY contract_address ORDER BY block_date) AS tvl_raw
FROM protocol_flows
```

**Point-in-time single-address balance:**
```sql
SELECT MAX_BY(balance_raw, block_date) AS balance_at_date
FROM GOLD.EVM.ADDRESS_BALANCES
WHERE chain = 'ethereum' AND contract_address = '0xUSDC' AND address = '0xAlice'
  AND block_date <= '2025-06-15'
```

**Mark-to-market pricing:** The enriched view's `balance_usd` uses the price from the ACTIVITY date. For TVL/supply dashboards wanting current prices, join `daily_token_prices_by_chain` at the TARGET date:
```sql
SELECT SUM(supply_raw / POW(10, cm.decimals) * p.price) AS supply_usd
FROM (cumulative supply query)
LEFT JOIN GOLD.COINGECKO_TOKEN_CONTRACTS.contract_metadata cm ON ...
LEFT JOIN GOLD.COINGECKO_TOKEN_PRICES.daily_token_prices_by_chain p
    ON p.date = CURRENT_DATE() - 1 AND p.chain = 'ethereum' AND p.contract_address = '0xUSDC...'
```

**Mathematical equivalence:** `SUM(forward-filled per-address balances on Day N)` = `SUM(all net flows from genesis to Day N)`. The flow-based cumsum produces identical results to legacy's 719B-row approach.

**Circulating supply (reserve exclusion):** Reserve addresses are NOT flagged on the enriched view — that's a downstream analytical concern. Supply queries exclude reserves at query time:
```sql
AND NOT EXISTS (
    SELECT 1 FROM GOLD.PROTOCOLS_METADATA.protocol_contracts pc
    WHERE pc.contract_address = ab.address
      AND pc.parent_contract_address = ab.contract_address
      AND pc.contract_type IN ('treasury', 'bridge')
      AND pc.artemis_chain_id = ab.artemis_chain_id AND pc.is_current = true
)
```

**Rolling averages (7d/30d/90d):**
```sql
-- On top of any balance query, add rolling windows
SELECT
    block_date,
    address,
    balance_usd,
    AVG(balance_usd) OVER (PARTITION BY address ORDER BY block_date ROWS BETWEEN 6 PRECEDING AND CURRENT ROW) AS balance_usd_7d_avg,
    AVG(balance_usd) OVER (PARTITION BY address ORDER BY block_date ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) AS balance_usd_30d_avg,
    AVG(balance_usd) OVER (PARTITION BY address ORDER BY block_date ROWS BETWEEN 89 PRECEDING AND CURRENT ROW) AS balance_usd_90d_avg
FROM GOLD.EVM.vw_address_balances_enriched
WHERE chain = 'ethereum' AND address = '0x...'
```
Note: rolling averages on sparse data skip gap dates. For gap-inclusive averages, forward-fill first with the date spine + LAST_VALUE pattern, then compute the rolling window.

**Holder count per token:**
```sql
-- Current holders (non-zero balance)
SELECT contract_address, token_symbol, COUNT(DISTINCT address) AS holder_count
FROM GOLD.EVM.vw_current_balances
WHERE chain = 'ethereum' AND balance_native > 0
GROUP BY 1, 2
ORDER BY holder_count DESC
LIMIT 50;

-- Holder count over time (per date with activity)
SELECT block_date, COUNT(DISTINCT address) AS active_holders
FROM GOLD.EVM.vw_address_balances_enriched
WHERE chain = 'ethereum' AND contract_address = '0xUSDC...'
  AND block_date >= '2025-01-01'
GROUP BY 1
ORDER BY 1;
```

**Stablecoin breakdown by application/category:**
```sql
-- Supply by application (e.g., Aave, Uniswap, Coinbase)
SELECT
    al.artemis_application_id,
    al.name AS application_name,
    ab.contract_address,
    ab.token_symbol,
    SUM(ab.balance_native) AS total_balance_native,
    SUM(ab.balance_usd) AS total_balance_usd,
    COUNT(DISTINCT ab.address) AS address_count
FROM GOLD.EVM.vw_current_balances ab
LEFT JOIN PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD al
    ON ab.address = al.address AND ab.chain = al.chain
WHERE ab.token_asset_class = 'stablecoin' AND ab.chain = 'ethereum'
GROUP BY 1, 2, 3, 4
ORDER BY total_balance_usd DESC
LIMIT 50;
```

---

## 8. Edge Cases & Gotchas

### Carry-forward and backfills

When `fully_backfill_contracts` or `fully_backfill_addresses` is set, the carry-forward CTE **MUST exclude** those targets. Otherwise the old (potentially wrong) balance is carried forward and the running sum double-counts. The bridge table `NOT EXISTS` check handles this:

```sql
WHERE NOT EXISTS (
    SELECT 1 FROM _ab_backfill_targets bt
    WHERE (bt.backfill_type = 'chain' AND bt.backfill_value = this.chain)
       OR (bt.backfill_type = 'contract' AND bt.backfill_value = this.contract_address)
       OR (bt.backfill_type = 'address' AND bt.backfill_value = this.address)
)
```

### Zero-address exclusion

Transfers to/from `0x0000000000000000000000000000000000000000` are excluded from balance computation. These are mint/burn supply events, not real balance changes. Supply tracking uses the token_transfers enriched view (`transfer_category = 'mint'/'burn'`).

### Cumulative state

`balance_raw` on Day N depends on ALL flows from genesis through Day N. Correcting a transfer on Day 1 invalidates every subsequent balance row for that (address, contract). This is why backfills recompute from genesis.

### Pred filter prevents collateral damage

For contract/address backfill with `unique_key=(chain, date)`, the pred filter's row-level `contract_address IN (...)` / `address IN (...)` clause prevents deleting other addresses' rows in the same (chain, date) partition. Only rows matching the backfill target are deleted.

### Sparse daily grain

The base table only stores rows on dates with transfer activity. No forward-fill at the base layer. Consumers needing daily granularity use:
```sql
LAST_VALUE(balance_native IGNORE NULLS) OVER (
    PARTITION BY artemis_chain_id, address, contract_address
    ORDER BY block_date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
)
```

### Gate macro vs only_run_chains

If `only_run_chains` is set via `--vars`, it overrides the gate macro. If empty, the gate's list is used. A production run with no vars processes only gate-enabled chains.

---

## 9. Common Operations

```bash
# --- ADDRESS BALANCES ---

# Run for default gate (tempo)
dbt run -s fact_evm_address_balances

# Override gate to test ethereum
dbt run -s fact_evm_address_balances \
  --vars '{"only_run_chains": ["ethereum"]}'

# Backfill a specific token (e.g., USDC on ethereum)
dbt run -s fact_evm_address_balances \
  --vars '{"fully_backfill_contracts": ["0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48"], "only_run_chains": ["ethereum"]}'

# Backfill a specific address
dbt run -s fact_evm_address_balances \
  --vars '{"fully_backfill_addresses": ["0x..."], "only_run_chains": ["ethereum"]}'

# Increase lookback (e.g., after 7 days of missed runs)
dbt run -s fact_evm_address_balances \
  --vars '{"lookback_days": 10}'

# Compare merge vs delete+insert strategy on tempo
dbt run -s fact_evm_address_balances fact_evm_address_balances_merge

# --- DECODED EVENTS / TOKEN TRANSFERS ---

# Per-chain run
dbt run -s fact_evm_token_transfers --target prod \
  --vars '{"only_run_chains": ["ethereum"]}'

# Force backfill specific event signatures
dbt run -s fact_evm_decoded_events --target prod \
  --vars '{"fully_backfill_events": [{"topic_zero": "0xddf252ad...", "itc": 2}]}'

# --- COMPILE ONLY (safe, no writes) ---

dbt compile -s fact_evm_address_balances
dbt compile -s vw_evm_address_balances_enriched
```

---

## 10. File Locations

| Component | Path |
|-----------|------|
| **Models** | |
| decoded_events | `models/core/evm/fact_evm_decoded_events.sql` |
| token_transfers | `models/core/evm/fact_evm_token_transfers.sql` |
| address_balances (delete+insert) | `models/core/evm/fact_evm_address_balances.sql` |
| address_balances (merge variant) | `models/core/evm/fact_evm_address_balances_merge.sql` |
| enriched view | `models/core/evm/vw_evm_address_balances_enriched.sql` |
| labeled view | `models/core/evm/vw_evm_address_balances_labeled.sql` |
| **Config** | |
| Chain registry + gates | `macros/config/evm_chains_config.sql` |
| Column definitions | `macros/config/gold_schema.sql` |
| **Macros — address_balances** | |
| CTE filter | `macros/incremental/build_ab_cte_filter.sql` |
| Pred filter | `macros/incremental/build_ab_pred_filter.sql` |
| Bridge table creation | `macros/incremental/create_backfill_targets_bridge.sql` |
| **Macros — shared** | |
| CTE filter (events) | `macros/incremental/build_chain_event_date_cte_filter.sql` |
| CTE filter (events+contracts) | `macros/incremental/build_chain_contract_date_cte_filter.sql` |
| Pred filter (events) | `macros/incremental/build_chain_event_date_pred_filter.sql` |
| Pred filter (events+contracts) | `macros/incremental/build_chain_contract_date_pred_filter.sql` |
| Events bridge | `macros/incremental/create_detected_events_bridge.sql` |
| **Registries** | |
| Metadata recency | `models/registries/int_metadata_recency.sql` |
| Watermark update | `macros/snowflake/hooks/update_metadata_recency.sql` |
| Orphan cleanup | `macros/snowflake/hooks/cleanup_orphan_token_transfers.sql` |
| **Operational guide** | |
| Model-level guide | `models/core/evm/CLAUDE.md` |
| This document | `documentation/core_evm_pipeline_guide.md` |
