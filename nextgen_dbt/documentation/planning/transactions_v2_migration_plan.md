# Legacy `_transactions_v2` to Nextgen Enrichment Views: Migration Plan

**Date:** 2026-04-13
**Status:** Planning
**Scope:** Replace 17 legacy `fact_{chain}_transactions_v2` incremental tables with nextgen enrichment views on top of `GOLD.EVM.FACT_TRANSACTIONS`

---

## 1. Context & Motivation

### What We Are Replacing

The legacy `fact_{chain}_transactions_v2` tables are **labeled transaction** models: raw Flipside/Dune transactions enriched with 4 dimension joins, materialized as per-chain incremental tables. There are 17 of them:

| # | Chain | File | Provider |
|---|-------|------|----------|
| 1 | Arbitrum | `models/staging/arbitrum/fact_arbitrum_transactions_v2.sql` | Flipside |
| 2 | Avalanche | `models/staging/avalanche/fact_avalanche_transactions_v2.sql` | Flipside |
| 3 | Base | `models/staging/base/fact_base_transactions_v2.sql` | Flipside |
| 4 | Blast | `models/staging/blast/fact_blast_transactions_v2.sql` | Flipside |
| 5 | BSC | `models/staging/bsc/fact_bsc_transactions_v2.sql` | Flipside |
| 6 | Celo | `models/staging/celo/fact_celo_transactions_v2.sql` | Flipside |
| 7 | Ethereum | `models/staging/ethereum/fact_ethereum_transactions_v2.sql` | Flipside |
| 8 | Mantle | `models/staging/mantle/fact_mantle_transactions_v2.sql` | Flipside |
| 9 | Monad | `models/staging/monad/fact_monad_transactions_v2.sql` | Flipside |
| 10 | NEAR | `models/staging/near/fact_near_transactions_v2.sql` | Flipside |
| 11 | Optimism | `models/staging/optimism/fact_optimism_transactions_v2.sql` | Flipside |
| 12 | Polygon | `models/staging/polygon/fact_polygon_transactions_v2.sql` | Flipside |
| 13 | Sei | `models/staging/sei/fact_sei_transactions_v2.sql` | Flipside |
| 14 | Sei EVM | `models/staging/sei/fact_sei_evm_transactions_v2.sql` | Flipside |
| 15 | Solana | `models/staging/solana/fact_solana_transactions_v2.sql` | Flipside |
| 16 | Solana 30d | `models/staging/solana/fact_solana_30d_transactions_v2.sql` | Flipside |
| 17 | Tron | `models/staging/tron/fact_tron_transactions_v2.sql` | Flipside |

### Why Replace Them

1. **Duplication**: Each chain has its own copy of the same enrichment logic. The nextgen unified `fact_evm_transactions` already covers 26 EVM chains in a single table.
2. **Staleness**: As incremental tables, labels and pricing are baked in at materialization time. When an address gets a new label or a price backfills, the incremental row is stale until the next run window. Views are always fresh.
3. **Maintenance burden**: 17 models x 4 dimension joins = 68 join configurations to maintain. A single pair of views covers all chains.
4. **Architecture alignment**: The nextgen token_transfers pipeline already follows the `base table -> enriched view -> labeled view` pattern. Transactions should match.

### Downstream Consumers

The sole consumer pattern is the `get_fundamental_data_for_chain` family of macros (5 macros in `macros/metrics/`):

| Macro | File | Grouping |
|-------|------|----------|
| `get_fundamental_data_for_chain` | `macros/metrics/get_fundamental_data_for_chain.sql` | None (chain-level) |
| `get_fundamental_data_for_chain_by_application` | `macros/metrics/get_fundamental_data_for_chain_by_application.sql` | By `app` |
| `get_fundamental_data_for_chain_by_contract` | `macros/metrics/get_fundamental_data_for_chain_by_contract.sql` | By `contract_address` |
| `get_fundamental_data_for_chain_by_category_v2` | `macros/metrics/get_fundamental_data_for_chain_by_category_v2.sql` | By `category` |
| `get_fundamental_data_for_chain_by_subcategory` | `macros/metrics/get_fundamental_data_for_chain_by_subcategory.sql` | By `sub_category` |

These macros feed **85+ `ez_{chain}_metrics*` downstream models** across `models/projects/*/core/`. The macros read from `fact_{chain}_transactions_v2` and consume the following columns:

| Metric | Column(s) Used | Required in Nextgen? |
|--------|---------------|---------------------|
| `dau` | `COUNT(DISTINCT from_address)` | YES |
| `txns` | `COUNT(*)` or `COUNT(DISTINCT tx_hash)` | YES |
| `fees` / `fees_native` | `SUM(gas_usd)` / `SUM(tx_fee)` | YES |
| `avg_txn_fee` / `median_txn_fee` | `gas_usd` | YES |
| `new_users` / `returning_users` | First-seen on `from_address` via `MIN(block_timestamp)` | YES |
| `contract_count` (by_app) | `COUNT(DISTINCT contract_address)` | YES |
| `real_users` (by_app) | `COUNT(*) >= 2 AND SUM(gas_usd) > 0.0001` | YES (derived from gas_usd) |
| `low_sleep_users` / `high_sleep_users` | `user_type = 'LOW_SLEEP'` | DEFERRED (unmaintained) |
| `sybil_users` / `non_sybil_users` | `engagement_type = 'sybil'` | DEFERRED (unmaintained) |
| `dau_over_100` | `balance_usd >= 100` | DEFERRED (incomplete) |

---

## 2. Legacy Architecture

### Enrichment Pattern

Each legacy model performs 4 LEFT JOINs on top of the provider's raw fact_transactions table:

```
FLIPSIDE/DUNE fact_transactions
    |-- LEFT JOIN dim_all_addresses_labeled_silver (on to_address, chain)
    |       -> app, category, sub_category, friendly_name, name
    |
    |-- LEFT JOIN dim_{chain}_sybil_address (on from_address)
    |       -> user_type, engagement_type, probability, address_life_span, ...
    |
    |-- LEFT JOIN fact_{chain}_daily_balances (on from_address, date)
    |       -> balance_usd, native_token_balance, stablecoin_balance
    |
    |-- LEFT JOIN coingecko_price (on date)
            -> gas_usd (= tx_fee * native_token_price)
```

### Full Column Schema (24 columns)

| # | Column | Source | Consumed Downstream? |
|---|--------|--------|---------------------|
| 1 | `tx_hash` | Raw | **YES** -- `COUNT(*)`, `COUNT(DISTINCT)` |
| 2 | `contract_address` | `COALESCE(to_address, from_address)` | **YES** -- by_contract grouping, contract_count |
| 3 | `block_timestamp` | Raw | **YES** -- new_user first-seen detection |
| 4 | `raw_date` | `DATE_TRUNC('day', block_timestamp)` | **YES** -- all date grouping |
| 5 | `from_address` | Raw | **YES** -- DAU, new/returning users |
| 6 | `tx_fee` | Raw | **YES** -- `fees_native` |
| 7 | `gas_usd` | `tx_fee * price` | **YES** -- `fees`, `avg_txn_fee`, `median_txn_fee`, real_user filter |
| 8 | `chain` | Hardcoded string | **YES** -- chain identification |
| 9 | `name` | Address labels | NO -- only `MAX()`'d, never displayed |
| 10 | `app` | Address labels | **YES** -- by_application grouping, new_users per app |
| 11 | `friendly_name` | Address labels | **YES** -- display in by_application |
| 12 | `sub_category` | Address labels | **YES** -- by_subcategory grouping |
| 13 | `category` | Address labels + EOA fallback | **YES** -- EOA filtering, by_category grouping |
| 14 | `user_type` | Sybil dim | YES (but unmaintained) -- `low_sleep_users` |
| 15 | `engagement_type` | Sybil dim | YES (but unmaintained) -- `sybil_users` |
| 16 | `probability` | Sybil dim | **NO** -- never aggregated |
| 17 | `address_life_span` | Sybil dim | **NO** -- never aggregated |
| 18 | `cur_total_txns` | Sybil dim | **NO** -- never aggregated |
| 19 | `cur_distinct_to_address_count` | Sybil dim | **NO** -- never aggregated |
| 20 | `balance_usd` | Daily balances | YES (but incomplete) -- `dau_over_100` |
| 21 | `native_token_balance` | Daily balances | **NO** -- never aggregated |
| 22 | `stablecoin_balance` | Daily balances | **NO** -- never aggregated |
| 23 | `last_updated_timestamp` | `CURRENT_TIMESTAMP()` | Internal -- incremental predicate only |
| 24 | `contract_last_updated_timestamp` | Address labels | Internal -- incremental predicate only |

**Key finding:** 7 of 24 columns are dead (never consumed downstream). The 2 sybil columns that ARE consumed come from an unmaintained dimension. The 1 balance column that IS consumed is NULL for 5 of 17 chains (NEAR, Starknet, Blast, Tron, Monad).

### EOA Classification Logic

The legacy models apply a CASE expression on `category`:

```sql
CASE
    WHEN new_contracts.category IS NOT NULL THEN new_contracts.category
    WHEN t.input_data = '0x' AND t.value > 0 THEN 'EOA'
    ELSE NULL
END AS category
```

This classifies simple native transfers (no calldata, positive value) as `'EOA'`. The by_application macro filters these out: `WHERE NOT equal_null(category, 'EOA')`.

---

## 3. Nextgen Architecture

### Base Table

`GOLD.EVM.FACT_TRANSACTIONS` (`nextgen_dbt/models/chains/evm/_all/fact_evm_transactions.sql`)

- Unified 26-chain table (superset of legacy's 14 EVM chains)
- Delete+insert incremental, clustered by `(artemis_chain_id, block_date)`
- Pure extraction -- no dimension joins
- 24 gold columns + 3 computed columns

Core columns available:
```
block_number, block_timestamp, block_date, transaction_hash, from_address, to_address,
origin_function_signature, value, tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id, tx_type, gas_price, max_fee_per_gas,
max_priority_fee_per_gas, value_precise_raw, additional_chain_metadata, input_data,
ingested_at, source_row_hash,
is_native_transfer_from_tx (computed), is_gas_fee (computed), _dbt_load_type
```

### Available Dimensions

| Dimension | Model | Join Key | Relevant Columns |
|-----------|-------|----------|------------------|
| Chain metadata | `gold_chains_metadata` | `artemis_chain_id, is_current` | `gas_token_coingecko_id`, `native_token_symbol`, `native_token_decimals` |
| Native token prices | `daily_token_prices_by_id` | `coingecko_id, date` | `price` -- for gas_usd calculation |
| Protocol contracts | `gold_protocol_contracts` | `contract_address, artemis_chain_id, is_current` | `protocol_code`, `contract_type`, `contract_subtype`, `asset_class` |
| Address labels (legacy) | `PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD` | `address, chain` | `artemis_application_id`, `artemis_category_id`, `artemis_sub_category_id`, `friendly_name`, `name`, `type` |
| EOA addresses | `eoa_addresses` | `address, chain` | Presence = is_wallet (append-only) |

### Enriched + Labeled View Pattern

Following the established token_transfers pattern:

```
fact_evm_transactions (base table, no dims)
    |
    v
vw_evm_transactions_enriched (view: gas pricing + protocol contracts)
    |
    v
vw_evm_transactions_labeled (view: address labels + EOA detection)
```

This mirrors:
```
fact_evm_token_transfers (base table)
    |
    v
vw_evm_token_transfers_enriched (view: decimals + pricing + protocol contracts + event classification)
    |
    v
vw_evm_token_transfers_labeled (view: address labels + EOA detection)
```

### Native Token Pricing Mechanism

Transactions need the chain's **native token** price for `gas_usd = tx_fee * native_token_price`. This differs from token_transfers (which prices per contract_address).

The join path:

```
fact_evm_transactions.artemis_chain_id
    |
    v
gold_chains_metadata (WHERE is_current = true)
    -> gas_token_coingecko_id
        |
        v
    daily_token_prices_by_id (ON coingecko_id = gas_token_coingecko_id AND date = block_date)
        -> price
```

`gas_token_coingecko_id` handles L2s where the gas token differs from the chain identity (e.g., Abstract pays gas in ETH, not its own token). This pattern is already established in `fact_evm_native_transfers.sql`.

---

## 4. Gap Analysis

### GREEN -- Direct Replacement via Views

| Legacy Column | Nextgen Equivalent | Transformation |
|--------------|-------------------|----------------|
| `tx_hash` | `transaction_hash` | Alias |
| `contract_address` | `to_address` | Direct (see below for COALESCE discussion) |
| `block_timestamp` | `block_timestamp` | Direct |
| `raw_date` | `block_date` | Direct (already DATE at Bronze) |
| `from_address` | `from_address` | Direct |
| `tx_fee` | `tx_fee` | Direct (already in native token units at Gold) |
| `gas_usd` | `tx_fee * p.price` | JOIN via `gold_chains_metadata` -> `daily_token_prices_by_id` |
| `chain` | `chain` | Direct |
| `app` | `tl.artemis_application_id` | JOIN address labels on to_address |
| `friendly_name` | `tl.friendly_name` | Same join |
| `category` | `tl.artemis_category_id` + EOA fallback | Same join + CASE on `input_data` |
| `sub_category` | `tl.artemis_sub_category_id` | Same join |
| `name` | `tl.name` | Same join (dead column but cheap to include) |
| EOA detection | `eoa_addresses` | JOIN on from_address -> `is_from_wallet`, `is_to_wallet` |

### OUT OF SCOPE -- Not Replicated

| Gap | Decision | Rationale |
|-----|----------|-----------|
| Sybil/bot detection (`user_type`, `engagement_type`) | File GitHub issue | Unmaintained -- coefficients stale, not updated quarterly as required. Used almost exclusively by Polychain. Only 2 of 6 sybil columns consumed. |
| Daily balances (`balance_usd` -> `dau_over_100`) | File GitHub issue | `(address, date)` attribute denormalized onto every tx row. Already NULL for 5/17 chains. Belongs as a dimension table if needed. |
| 6 dead columns | DROP | `probability`, `address_life_span`, `cur_total_txns`, `cur_distinct_to_address_count`, `native_token_balance`, `stablecoin_balance` -- never consumed. |
| `contract_address` COALESCE hack | DROP | Legacy used `COALESCE(to_address, from_address)` to backfill NULL `to_address` on contract deployment txs. The deployer is not the contract -- this is misleading. Nextgen uses `to_address` directly; NULL deployments get no label. |
| `last_updated_timestamp` | DROP | Internal incremental predicate -- not needed in views. |
| `contract_last_updated_timestamp` | DROP | Internal incremental predicate for label re-ingestion. Views are always fresh. |

---

## 5. Implementation

### View 1: `vw_evm_transactions_enriched`

**File:** `nextgen_dbt/models/core/evm/vw_evm_transactions_enriched.sql`

**Purpose:** Gas pricing (native token price) + protocol contract classification. No address labels (those come in the labeled view).

**Config:**
```sql
{{ config(
    alias="vw_transactions_enriched",
    materialized="view",
    enabled=true,
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}
```

**Join Diagram:**

```
fact_evm_transactions (t)
    |
    |-- LEFT JOIN gold_chains_metadata (c)
    |       ON t.artemis_chain_id = c.artemis_chain_id AND c.is_current = true
    |       -> gas_token_coingecko_id (used for pricing join)
    |
    |-- LEFT JOIN daily_token_prices_by_id (p)
    |       ON c.gas_token_coingecko_id = p.coingecko_id AND t.block_date = p.date
    |       -> price (for gas_usd = tx_fee * price)
    |
    |-- LEFT JOIN gold_protocol_contracts (pc_to) on to_address
    |       ON t.to_address = pc_to.contract_address
    |          AND t.artemis_chain_id = pc_to.artemis_chain_id
    |          AND pc_to.is_current = true
    |       -> to_protocol_code, to_contract_type, to_contract_subtype
    |
    |-- LEFT JOIN gold_protocol_contracts (pc_from) on from_address
            ON t.from_address = pc_from.contract_address
               AND t.artemis_chain_id = pc_from.artemis_chain_id
               AND pc_from.is_current = true
            -> from_protocol_code, from_contract_type, from_contract_subtype
```

**Output Columns:**

```sql
select
    -- BASE TABLE PASS-THROUGH
    t.chain,
    t.artemis_chain_id,
    t.block_date,
    t.block_timestamp,
    t.block_number,
    t.transaction_hash,
    t.transaction_index,
    t.from_address,
    t.to_address,
    t.origin_function_signature,
    t.value,
    t.value_precise_raw,
    t.tx_fee,
    t.tx_succeeded,
    t.gas_used,
    t.effective_gas_price,
    t.gas_price,
    t.tx_type,
    t.input_data,
    t.additional_chain_metadata,
    t.ingested_at,
    t.source_row_hash,

    -- GAS PRICING (native token price via gold_chains_metadata -> daily_token_prices_by_id)
    t.tx_fee * p.price as gas_usd,
    p.price as native_token_price_usd,

    -- TO_ADDRESS CLASSIFICATION (from protocol_contracts)
    pc_to.protocol_code as to_protocol_code,
    pc_to.contract_type as to_contract_type,
    pc_to.contract_subtype as to_contract_subtype,

    -- FROM_ADDRESS CLASSIFICATION (from protocol_contracts)
    pc_from.protocol_code as from_protocol_code,
    pc_from.contract_type as from_contract_type,
    pc_from.contract_subtype as from_contract_subtype,

    -- SIMPLE TRANSFER DETECTION (used for EOA fallback in labeled view)
    (t.input_data = '0x' and t.value > 0 and t.to_address is not null) as is_simple_transfer

from fact_evm_transactions t                                   -- {{ ref("fact_evm_transactions") }}
left join gold_chains_metadata c                               -- {{ ref("gold_chains_metadata") }}
    on t.artemis_chain_id = c.artemis_chain_id
    and c.is_current = true
left join daily_token_prices_by_id p                           -- {{ ref("daily_token_prices_by_id") }}
    on c.gas_token_coingecko_id = p.coingecko_id
    and t.block_date = p.date
left join gold_protocol_contracts pc_to                        -- {{ ref("gold_protocol_contracts") }}
    on t.to_address = pc_to.contract_address
    and t.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
left join gold_protocol_contracts pc_from                      -- {{ ref("gold_protocol_contracts") }}
    on t.from_address = pc_from.contract_address
    and t.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
```

### View 2: `vw_evm_transactions_labeled`

**File:** `nextgen_dbt/models/core/evm/vw_evm_transactions_labeled.sql`

**Purpose:** Address labels (entity/wallet classification) + EOA detection. Reads from the enriched view.

**Config:**
```sql
{{ config(
    alias="vw_transactions_labeled",
    materialized="view",
    enabled=true,
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}
```

**Join Diagram:**

```
vw_evm_transactions_enriched (tt)
    |
    |-- LEFT JOIN DIM_ALL_ADDRESSES_LABELED_GOLD (tl) on to_address
    |       ON tt.to_address = tl.address AND tt.chain = tl.chain
    |       -> name, app (artemis_application_id), friendly_name,
    |          category (artemis_category_id), sub_category (artemis_sub_category_id)
    |
    |-- LEFT JOIN DIM_ALL_ADDRESSES_LABELED_GOLD (fl) on from_address
    |       ON tt.from_address = fl.address AND tt.chain = fl.chain
    |       -> from_label_name, from_friendly_name, from_application_id, etc.
    |
    |-- LEFT JOIN eoa_addresses (eoa_from) on from_address
    |       ON tt.from_address = eoa_from.address AND tt.chain = eoa_from.chain
    |       -> is_from_wallet
    |
    |-- LEFT JOIN eoa_addresses (eoa_to) on to_address
            ON tt.to_address = eoa_to.address AND tt.chain = eoa_to.chain
            -> is_to_wallet
```

**Output Columns (legacy-compatible aliases):**

```sql
select
    tt.*,

    -- TO ADDRESS LABELS (primary -- matches legacy "contract_address" labeling)
    tl.name as name,
    tl.artemis_application_id as app,
    tl.friendly_name as friendly_name,
    tl.artemis_sub_category_id as sub_category,
    CASE
        WHEN tl.artemis_category_id IS NOT NULL THEN tl.artemis_category_id
        WHEN tt.is_simple_transfer THEN 'EOA'
        ELSE NULL
    END as category,

    -- FROM ADDRESS LABELS
    fl.name as from_label_name,
    fl.friendly_name as from_friendly_name,
    fl.artemis_application_id as from_application_id,
    fl.artemis_category_id as from_category_id,
    fl.artemis_sub_category_id as from_sub_category_id,
    fl.type as from_entity_type,

    -- TO ADDRESS LABELS (additional)
    tl.artemis_category_id as to_category_id,
    tl.artemis_sub_category_id as to_sub_category_id,
    tl.type as to_entity_type,

    -- EOA DETECTION
    eoa_from.address IS NOT NULL as is_from_wallet,
    eoa_to.address IS NOT NULL as is_to_wallet

from vw_evm_transactions_enriched tt                           -- {{ ref("vw_evm_transactions_enriched") }}
-- TODO: Replace with ref("dim_address_labels") when nextgen address labels dimension is built
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD tl
    on tt.to_address = tl.address
    and tt.chain = tl.chain
left join PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_GOLD fl
    on tt.from_address = fl.address
    and tt.chain = fl.chain
left join eoa_addresses eoa_from                               -- {{ ref("eoa_addresses") }}
    on tt.from_address = eoa_from.address
    and tt.chain = eoa_from.chain
left join eoa_addresses eoa_to                                 -- {{ ref("eoa_addresses") }}
    on tt.to_address = eoa_to.address
    and tt.chain = eoa_to.chain
```

**Note on `category` EOA fallback:** The CASE expression replicates the legacy behavior exactly. The `is_simple_transfer` boolean from the enriched view captures `input_data = '0x' AND value > 0 AND to_address IS NOT NULL`. The `to_address IS NOT NULL` guard is added because contract deployments (NULL to_address) should not be labeled as EOA.

### Schema Registration

Both views need entries in `nextgen_dbt/models/core/evm/schema.yml`, following the existing pattern from `vw_evm_token_transfers_enriched` and `vw_evm_token_transfers_labeled`.

---

## 6. Out-of-Scope Items

### Sybil/Bot Detection

**Status:** File GitHub issue, do not replicate.

**Details:**
- Dimensions: `dim_{chain}_sybil_address` (per-chain)
- Columns: `user_type` (LOW_SLEEP/HIGH_SLEEP), `engagement_type` (sybil/not-sybil/new), `probability`, `address_life_span`, `cur_total_txns`, `cur_distinct_to_address_count`
- Only `user_type` and `engagement_type` are consumed downstream; the other 4 are dead
- The logistic regression coefficients must be updated quarterly but have not been maintained
- Used almost exclusively by Polychain team
- If needed in nextgen: build a cross-chain `dim_evm_sybil_addresses` using the existing `detect_sybil` macro approach
- The downstream macros already have conditional logic that NULLs out sybil columns for chains without data (Starknet, Blast, Monad)

### Daily Balances

**Status:** File GitHub issue, do not replicate.

**Details:**
- Dimension: `fact_{chain}_daily_balances` (per-chain)
- Columns: `balance_usd`, `native_token_balance`, `stablecoin_balance`
- Only `balance_usd` is consumed downstream (for `dau_over_100` metric)
- `balance_usd` is an `(address, date)` attribute -- baking it into every transaction row is a denormalization
- Already NULL for 5 of 17 chains: NEAR, Starknet, Blast, Tron, Monad
- The downstream macro already has conditional logic to NULL out `dau_over_100` for these chains
- If needed in nextgen: build as a proper dimension table, joined at the view layer

### Dead Columns (6)

Not replicated. These columns exist on the legacy tables but are never referenced by any downstream macro:

| Column | Source | Why Dead |
|--------|--------|----------|
| `probability` | Sybil dim | Never aggregated, never filtered |
| `address_life_span` | Sybil dim | Never aggregated, never filtered |
| `cur_total_txns` | Sybil dim | Never aggregated, never filtered |
| `cur_distinct_to_address_count` | Sybil dim | Never aggregated, never filtered |
| `native_token_balance` | Daily balances | Never aggregated, never filtered |
| `stablecoin_balance` | Daily balances | Never aggregated, never filtered |

### COALESCE `contract_address` Hack

Not replicated. Legacy computed:

```sql
COALESCE(to_address, from_address) AS contract_address
```

This backfilled NULL `to_address` (contract deployment transactions) with `from_address` (the deployer). The deployer address is not the contract address -- this is semantically misleading. In nextgen, `to_address` is used directly. Contract deployment transactions have `to_address IS NULL` and will not match any label, which is correct behavior.

The `contract_address` alias is preserved in the labeled view for backward compatibility with the `contract_count` metric in `get_fundamental_data_for_chain_by_application`, but it maps to `to_address` (not the COALESCE).

---

## 7. Non-EVM Chains

3 of the 17 legacy chains are **not** in `GOLD.EVM.FACT_TRANSACTIONS`:

| Chain | VM Type | Status in Nextgen | Notes |
|-------|---------|-------------------|-------|
| NEAR | NEAR VM | Not in EVM unified | Needs separate `fact_near_transactions` pipeline |
| Solana | SVM | Not in EVM unified | Needs separate `fact_solana_transactions` pipeline |
| Tron | TVM | Partial nextgen presence | Has traces, events, decoded_events, token_transfers via EVM layer, but transactions are not in `fact_evm_transactions` |

**This plan covers only the 14 EVM chains** that are in (or will be in) `GOLD.EVM.FACT_TRANSACTIONS`. The non-EVM chains need separate nextgen pipelines or continued legacy support.

Current EVM chains in the unified table (26 total, superset of legacy's 14 EVM chains):
```
abstract, arbitrum, avalanche, base, blast, bsc, celo, corn, ethereum, gnosis,
ink, kaia, mantle, monad, optimism, plasma, polygon, ronin, scroll, sei,
sonic, stable, swell, tempo, unichain, worldchain
```

---

## 8. Verification

### Phase 1: Compile Checks

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s vw_evm_transactions_enriched vw_evm_transactions_labeled
```

Both views should compile without errors. Inspect the compiled SQL in `target/compiled/` to verify join conditions.

### Phase 2: Gas USD Spot-Checks

Compare daily gas_usd totals between legacy and nextgen for a reference chain:

```sql
-- Legacy
SELECT DATE_TRUNC('day', block_timestamp) AS dt, SUM(gas_usd) AS legacy_gas_usd
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_TRANSACTIONS_V2
WHERE block_timestamp >= '2026-04-01' AND block_timestamp < '2026-04-08'
GROUP BY 1 ORDER BY 1
LIMIT 10;

-- Nextgen (via enriched view)
SELECT block_date AS dt, SUM(gas_usd) AS nextgen_gas_usd
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = 'ethereum' AND block_date >= '2026-04-01' AND block_date < '2026-04-08'
GROUP BY 1 ORDER BY 1
LIMIT 10;
```

Small differences are expected due to:
- Different price source join paths (legacy uses `get_coingecko_price_with_latest`, nextgen uses `daily_token_prices_by_id` via `gas_token_coingecko_id`)
- Row-level differences between Flipside source and Goldsky/nextgen source

### Phase 3: Label Spot-Checks

Compare top apps and category distributions:

```sql
-- Legacy: top apps by txns
SELECT app, COUNT(*) AS txns
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_TRANSACTIONS_V2
WHERE raw_date = '2026-04-10' AND app IS NOT NULL
GROUP BY 1 ORDER BY 2 DESC
LIMIT 20;

-- Nextgen: same query on labeled view
SELECT app, COUNT(*) AS txns
FROM GOLD.EVM.VW_TRANSACTIONS_LABELED
WHERE block_date = '2026-04-10' AND chain = 'ethereum' AND app IS NOT NULL
GROUP BY 1 ORDER BY 2 DESC
LIMIT 20;
```

The top apps should be similar. Differences come from:
- Address label coverage differences between `dim_all_addresses_labeled_silver` (legacy) and `DIM_ALL_ADDRESSES_LABELED_GOLD` (nextgen uses gold)
- Row-level differences between data sources

### Phase 4: Performance Checks

```sql
-- The view should leverage cluster pruning on (artemis_chain_id, block_date)
-- Verify via Snowflake query profile that partition pruning activates
SELECT COUNT(*), SUM(gas_usd)
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain = 'ethereum' AND block_date = '2026-04-10';
```

The base table is clustered on `(artemis_chain_id, block_date)`. Filtering on `chain` (which maps 1:1 to `artemis_chain_id`) and `block_date` should achieve full partition pruning through the view. Verify this in the Snowflake query profile -- look for `Partitions scanned` vs `Partitions total`.

### Phase 5: Coverage Validation

Verify all 14 legacy EVM chains are present:

```sql
SELECT DISTINCT chain
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE chain IN (
    'arbitrum', 'avalanche', 'base', 'blast', 'bsc', 'celo',
    'ethereum', 'mantle', 'monad', 'optimism', 'polygon', 'sei'
)
ORDER BY 1
LIMIT 20;
```

Note: The full set of 26 chains in the unified table is a superset. Some legacy chains (e.g., Monad) may be recent additions and their presence depends on the `evm_chains_config()` rollout status.

### Phase 6: Pricing Coverage

```sql
-- Check what % of transactions have non-null gas_usd
SELECT
    chain,
    COUNT(*) AS total_txns,
    COUNT_IF(gas_usd IS NOT NULL AND gas_usd > 0) AS priced_txns,
    ROUND(priced_txns / total_txns * 100, 2) AS pct_priced
FROM GOLD.EVM.VW_TRANSACTIONS_ENRICHED
WHERE block_date = '2026-04-10'
GROUP BY 1
ORDER BY 1
LIMIT 30;
```

Pricing coverage should be near 100% for dates within the CoinGecko price data range. Chains with missing `gas_token_coingecko_id` in `gold_chains_metadata` will have 0% coverage.

---

## 9. Key Files

| File | Role |
|------|------|
| `models/staging/ethereum/fact_ethereum_transactions_v2.sql` | Legacy reference implementation |
| `macros/metrics/get_fundamental_data_for_chain.sql` | Primary downstream consumer macro |
| `macros/metrics/get_fundamental_data_for_chain_by_application.sql` | By-app downstream consumer |
| `macros/metrics/get_fundamental_data_for_chain_by_contract.sql` | By-contract downstream consumer |
| `macros/metrics/get_fundamental_data_for_chain_by_category_v2.sql` | By-category downstream consumer |
| `macros/metrics/get_fundamental_data_for_chain_by_subcategory.sql` | By-subcategory downstream consumer |
| `nextgen_dbt/models/chains/evm/_all/fact_evm_transactions.sql` | Nextgen base table |
| `nextgen_dbt/models/core/evm/vw_evm_token_transfers_enriched.sql` | Pattern to follow (enriched view) |
| `nextgen_dbt/models/core/evm/vw_evm_token_transfers_labeled.sql` | Pattern to follow (labeled view) |
| `nextgen_dbt/models/dimensions/coingecko_token_prices/gold/daily_token_prices_by_id.sql` | Native token pricing (keyed by coingecko_id) |
| `nextgen_dbt/models/dimensions/chains/gold/gold_chains_metadata.sql` | Chain -> gas_token_coingecko_id mapping |
| `nextgen_dbt/models/dimensions/protocol_contracts/gold/gold_protocol_contracts.sql` | Contract classification |
| `nextgen_dbt/models/core/evm/eoa_addresses.sql` | EOA detection dimension |
| `nextgen_dbt/models/core/evm/schema.yml` | Schema definitions (add new views here) |
