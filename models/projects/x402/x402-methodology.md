# x402 Metrics Methodology

This document defines the calculation, filtering, and identification methodology for every metric that appears in the `ez_x402_metrics` family of tables. It is the authoritative reference for how x402 numbers are produced.

**Source tables:**

| Table | Location | Description |
|-------|----------|-------------|
| `fact_x402_all_txns` | `X402` database | One row per deduplicated x402 transaction across all chains, with fraud flags and category enrichment |
| `fact_x402_agg_txns` | `X402` database | Aggregated daily metrics by (date, chain, fraud_flag, category_chain, category, token, facilitator) |
| `fact_x402_{chain}_txns` | `X402` database | Per-chain raw transactions (base, polygon, solana, arbitrum, avalanche, bsc, sei) |
| `dim_x402_facilitators` | `X402` database | Known facilitator addresses and names |
| `dim_x402_excluded_addresses` | Seed | Addresses excluded from metrics by chain and type (buyer/seller) |
| `dim_x402_sellers` | `X402` database | Resolved seller wallet → category dimension; manual override seed (priority 0) beats LLM-derived `dim_x402_server_categories` (priority 1) per `LOWER(server_wallet)`. ERROR/NULL upstream rows are filtered. |
| `dim_x402_seller_taxonomy` | Seed | Canonical category enum. Adding/removing rows here changes the valid category set; enforced by the `x402_seller_category_in_taxonomy` singular test. |
| `dim_x402_manual_seller_labels` | Seed | Manual category overrides for seller wallets (highest priority source feeding `dim_x402_sellers`). |
| `dim_x402_server_categories` | `PC_DBT_DB.PROD` | Upstream LLM-derived seller→category data, written by `extract_x402_server_labels.py`. Referenced via `dim_x402_sellers` rather than directly. |
| `int_x402_funded_pairs` | `X402` database | Buyer-seller funding relationships for fraud detection |

**Output tables** (all in `X402.CORE`):

| Table | Grain | Unique Key | Materialization |
|-------|-------|------------|-----------------|
| `ez_metrics` | Daily | `date` | Incremental (merge) |
| `ez_metrics_by_chain` | Daily x Chain | `date, chain` | Table |
| `ez_metrics_by_token` | Daily x Token | `date, contract_address, token` | Table |
| `ez_metrics_by_protocol` | Daily x Protocol | `date, protocol` | Table |
| `ez_metrics_by_category` | Daily x Category | `date, category` | Table |
| `ez_metrics_by_bucket` | Daily x Bucket | `date, bucket` | Table |
| `ez_metrics_by_version` | Daily x Version | `date, version` | Table |

---

## 1. Transaction Identification

### EVM Chains (Base, Polygon, Arbitrum, Avalanche, BSC, Sei)

x402 transactions on EVM chains are identified by the **AuthorizationUsed** event:

```
Event Signature: 0x98de503528ee59b575ef0c0a2576a82497bfc029a5685b209e9ec333479b10a5
```

The processing pipeline (implemented via the `fact_x402_evm_txns` macro):

1. **Event detection**: Find `AuthorizationUsed` events in decoded event logs
2. **Facilitator identification**: The transaction's `from_address` is the facilitator. JOIN to `dim_x402_facilitators` to get the facilitator name; unknown facilitators are labeled `'other'`
3. **Token transfer extraction**: JOIN to token transfers within the same transaction to find the payment amount. Exclude null/burn/zero-amount transfers
4. **USD pricing**: JOIN to pre-materialized token price tables (`int_x402_token_prices_{chain}`) for USD conversion
5. **Deduplication**: `QUALIFY ROW_NUMBER()` per `(tx_hash, event_index)` ordered by latest `block_timestamp`

**Address mapping:**
- **Facilitator**: `from_address` of the transaction (the entity processing the payment)
- **Buyer**: The address initiating the payment (extracted from event data)
- **Seller**: The address receiving the token transfer
- **Token**: The token contract address from the transfer

### Solana

Solana uses a different identification method (facilitator signers instead of AuthorizationUsed events) and does **not** use the EVM macro. Solana addresses are case-sensitive (base58), so `LOWER()` is not applied.

### Multi-Chain Union (`fact_x402_all_txns`)

All 7 chain-specific fact tables are unioned into `fact_x402_all_txns` with:
- Final deduplication by `(tx_hash, chain)` ordered by `amount_usd DESC, category NULLS LAST, server_url NULLS LAST`
- Category enrichment via `dim_x402_sellers` (resolved seller→category, layered: manual override seed > LLM `dim_x402_server_categories`; see Section 5)
- Fraud flag computation (see Section 2)

---

## 2. Pre-Transaction Filtering

Before any metrics are computed, several filters are applied at the `fact_x402_{chain}_txns` level:

1. **Positive amount**: `amount_usd > 0` (excludes zero-value and failed transactions)
2. **No self-dealing**: `facilitator_address != buyer_address` (facilitator cannot be the buyer)
3. **Excluded addresses**: Addresses listed in `dim_x402_excluded_addresses` are filtered out by chain and type (buyer or seller separately)
4. **Deduplication**: If the same `tx_hash` appears multiple times (e.g., multiple token transfers), keep the row with the highest `amount_usd`

---

## 3. Fraud Detection

Each transaction in `fact_x402_all_txns` carries a `fraud_flag` (0 = real, 1 = gamed). Fraud is detected at the per-chain transaction level.

### Circular transaction detection

A transaction is flagged as circular (`circular_txn_flag = 1`) if the buyer address appears in the seller's server wallet array:

```sql
ARRAY_CONTAINS(LOWER(buyer_address)::VARIANT, all_server_wallets_lower)
```

The server wallet array is built by:
1. Looking up the seller's `server_url` in `dim_x402_sellers`
2. Collecting all wallet addresses associated with that server URL
3. If no server URL match, falling back to the `original_seller_address`

This catches cases where a seller has multiple wallet addresses and the buyer is one of them (self-payment through different addresses).

### Funded-by-seller detection

A transaction is flagged as funded (`funded_by_seller_flag = 1`) if the buyer received funds from the seller within a recent time window, detected via `int_x402_funded_pairs`:

- **Depth 1**: Seller transferred tokens directly to buyer
- **Depth 2**: Seller transferred to intermediary, who transferred to buyer

The funding detection uses buyer/seller inflow/outflow analysis (`int_x402_buyer_inflows_{chain}`, `int_x402_seller_outflows_{chain}`, `int_x402_relevant_transfers_{chain}`).

### Combined fraud flag

```sql
fraud_flag = CASE WHEN circular_txn_flag = 1 OR funded_by_seller_flag = 1 THEN 1 ELSE 0 END
```

---

## 4. Facilitator System

x402 uses **facilitators** — trusted intermediaries that process payments between buyers and sellers. This is a key architectural difference from MPP (which has no facilitators).

### Facilitator sources (in priority order)

1. **Latest snapshot**: `DLT_LANDING.raw_x402_facilitators` (primary source)
2. **Watch facilitators**: `DLT_LANDING_WATCH_FACILITATORS` (secondary monitoring)
3. **Manual facilitators**: Seed file `dim_x402_manual_facilitators` (manual overrides)
4. **Unlabeled facilitators**: `dim_x402_unlabeled_facilitators` (catch-all for unknown addresses)

If a facilitator address is not found in any source, it is labeled `'other'`. **Transactions from unlabeled facilitators (`facilitator_name = 'other'`) are excluded from seller qualification** (see Section 6).

### Facilitator deduplication

Per `(chain, facilitator_address)`, the first match by source priority order wins.

---

## 5. Category and Server Mapping

Transactions are enriched with category and server information from `dim_x402_sellers`, which composes a deterministic priority order over three sources:

1. **Manual override seed** (priority 0): a curated seed of seller-wallet → category mappings for the most-frequently-traded sellers. Wins outright when a wallet appears in the seed.
2. **Deterministic rules engine** (`dim_x402_seller_rules`, priority 1): a rule table that resolves seller categories from unambiguous wallet- or url-pattern signals without invoking the LLM. Added so the LLM call is reserved for genuinely ambiguous sellers; pre-empts the LLM whenever a rule matches.
3. **LLM-derived seller labels** (`dim_x402_server_categories`, priority 2): the LLM fallback, written by `extract_x402_server_labels.py` for sellers neither the manual seed nor the rules engine resolves.

ERROR / NULL upstream rows are filtered out before category resolution. The resolved category propagates as a column on `fact_x402_all_txns` / `fact_x402_filtered_txns`:

- **`category`** — final resolved category for the row.
- **`category_source`** — which resolution path produced this row's category. Values: `'manual'` (from override seed), `'rules'` (from deterministic rules engine), `'llm'` (from LLM-derived labels), or NULL when no source resolved (defaults to `'Other'` category but `category_source` stays NULL).

Other enrichment fields:

- **Category**: The type of service (e.g., "AI", "Data", "Infrastructure"). Hyphens in category names are replaced with spaces. Defaults to `'Other'` if no resolution path matches.
- **Server URL**: The base URL of the server (truncated to the third `/`), used for grouping.
- **Server wallets**: Array of wallet addresses associated with each server URL, used for circular transaction detection.
- **Category chain** (bucket): Composite key formatted as `"Category Name (Chainname)"` for the most granular breakdown.

---

## 6. Transaction Metrics

These metrics count **all** transactions regardless of fraud flag (both real and gamed are included in totals).

### `txns` (total transactions)

Count of distinct transaction hashes on that day.

**Source**: `fact_x402_agg_txns` → `SUM(txns)` grouped by the relevant dimension.

**Available in**: all 7 tables

### `volume` (total volume, USD)

Sum of `amount_usd` across all transactions.

**Available in**: all 7 tables

### `avg_txn_size`

**Formula**: `volume / txns` (0 if txns = 0)

**Available in**: all 7 tables

---

## 7. Fraud Breakdown Metrics

### `real_txns` / `real_volume`

Transactions and volume where `fraud_flag = 0`.

```sql
COUNT(DISTINCT CASE WHEN fraud_flag = 0 THEN tx_hash END) AS real_txns
SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume
```

**Available in**: `ez_metrics`, `ez_metrics_by_chain`, `ez_metrics_by_token`, `ez_metrics_by_protocol`, `ez_metrics_by_category`, `ez_metrics_by_bucket`
**Not available in**: `ez_metrics_by_version` (already split by fraud flag)

### `gamed_txns` / `gamed_volume`

Transactions and volume where `fraud_flag = 1`.

**Available in**: same as real_txns/real_volume

### `percent_gamed_txns`

**Formula**: `gamed_txns / txns` (0 if txns = 0)

Ratio of gamed transactions to total transactions (value between 0 and 1).

**Available in**: `ez_metrics`, `ez_metrics_by_chain`, `ez_metrics_by_protocol`, `ez_metrics_by_category`, `ez_metrics_by_bucket`

### `percent_gamed_volume`

**Formula**: `gamed_volume / volume` (0 if volume = 0)

**Available in**: same as percent_gamed_txns

---

## 8. Participant Metrics

x402 tracks **sellers only** — there are no buyer metrics in x402's ez_metrics tables.

### Seller identity

In x402, a seller is identified by their **server wallet array** (`seller_address`), not a single address. This is because a single seller/server may operate multiple wallet addresses. The seller key is:

```sql
ARRAY_TO_STRING(seller_address, ',') AS seller_key
```

This means two transactions going to different wallets of the same server are attributed to the same seller for qualification and cumulative counting purposes.

### Seller qualification criteria

A seller qualifies on a given day if **all** of the following are met:

1. **Labeled facilitator**: `facilitator_name != 'other'` — transactions through unlabeled facilitators are excluded from seller metrics entirely
2. **Non-gamed transactions only**: `fraud_flag = 0` — only real transactions count toward qualification
3. **Activity threshold**: More than 2 real transactions on that day (`COUNT(*) > 2`)
4. **Counterparty diversity**: At least 2 unique buyers on that day (`COUNT(DISTINCT buyer_address) >= 2`)

```sql
SELECT date, ARRAY_TO_STRING(seller_address, ',') AS seller_key
FROM fact_x402_all_txns
WHERE facilitator_name != 'other'
    AND fraud_flag = 0
GROUP BY 1, 2
HAVING COUNT(*) > 2
    AND COUNT(DISTINCT buyer_address) >= 2
```

**Rationale**: The combination of these filters removes bot/wash-trading sellers. The facilitator filter excludes unverified transaction sources. The activity and diversity thresholds ensure sellers have meaningful, multi-party transaction activity.

### `sellers` (daily)

Count of distinct qualified seller keys on that day.

```sql
COUNT(DISTINCT seller_key) FROM qualified_sellers
```

**Available in**: all 7 tables

### `cumulative_sellers`

Running total of unique qualified sellers over time. A seller enters the cumulative count on the **first day they meet the qualification threshold** and is never removed.

**Methodology**:
1. Compute `qualified_sellers` per the criteria above
2. Find first appearance of each `seller_key`: `ROW_NUMBER() OVER (PARTITION BY seller_key ORDER BY date) = 1`
3. Count new qualified sellers per day
4. Running sum: `SUM(new_sellers) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)`
5. Forward-fill for days with no new sellers: `LAG(cumulative_sellers) IGNORE NULLS`

**Available in**: all 7 tables

### No buyer metrics

x402 does not track buyer counts or cumulative buyers. This is a deliberate choice — x402's seller-side qualification is the primary participant metric.

---

## 9. Special Behavior: `ez_metrics_by_version`

The by_version model splits metrics by `version` = "Real" (`fraud_flag = 0`) or "Gamed" (`fraud_flag = 1`).

### Seller qualification in by_version

Unlike all other models, the by_version qualified sellers CTE does **not** filter on `fraud_flag = 0`. Instead, it groups by `fraud_flag` and applies the threshold within each version:

```sql
SELECT date, fraud_flag, ARRAY_TO_STRING(seller_address, ',') AS seller_key
FROM fact_x402_all_txns
WHERE facilitator_name != 'other'
-- NOTE: no fraud_flag = 0 filter here
GROUP BY 1, 2, 3
HAVING COUNT(*) > 2
    AND COUNT(DISTINCT buyer_address) >= 2
```

This means:
- **Real version**: Sellers with >2 real txns and ≥2 unique buyers in real txns
- **Gamed version**: Sellers with >2 gamed txns and ≥2 unique buyers in gamed txns

This allows tracking of how many sellers are active in each category, useful for fraud analysis.

The by_version model also does **not** include `real_txns`/`gamed_txns`/`percent_gamed_*` columns (since it's already split by fraud flag).

---

## 10. Dimension-Specific Behavior

### `ez_metrics_by_chain`

Splits all metrics by `chain` (base, polygon, solana, arbitrum, avalanche, bsc, sei). Qualification is applied **within each chain independently**. A seller may qualify on Base but not Polygon.

### `ez_metrics_by_token`

Splits by `token` (contract_address + token_symbol). Currently **filtered to USDC only** (`token_symbol ILIKE 'usdc'`). Qualification applied per token.

### `ez_metrics_by_protocol`

Splits by `protocol` (facilitator name, formatted with `INITCAP`). Qualification applied per protocol. Since `facilitator_name != 'other'` is part of the qualification filter, the "other" protocol row will always show 0 sellers/cumulative_sellers (though it may have txns/volume).

### `ez_metrics_by_category`

Splits by `category` (server category from `dim_x402_sellers`, enforced against `dim_x402_seller_taxonomy`). Qualification applied per category.

### `ez_metrics_by_bucket`

Splits by `bucket` (formatted as `"Category Name (Chainname)"`). This is the most granular dimensional breakdown — it's the cross of category and chain. Qualification applied per bucket.

---

## 11. Incremental Behavior

### `ez_metrics` (main table)

Incremental with merge strategy, unique key `[date]`. Uses a 3-day lookback window via `ez_metrics_incremental` macro. Supports `backfill_date` var for historical rebuilds.

### All other ez_metrics tables

Materialized as **full tables** (not incremental). They rebuild completely on every run since they partition by dimensions that may change retroactively (new facilitator labels, category reassignments, etc.).

### `fact_x402_all_txns` and `fact_x402_agg_txns`

Both incremental with 3-day lookback to catch late-arriving data and upstream self-healing corrections.

### Full refresh

```bash
cd ~/dbt && source syncenv

# Rebuild fact tables first (if needed)
dbt run -s fact_x402_all_txns fact_x402_agg_txns --full-refresh

# Then rebuild ez_metrics
dbt run -s ez_x402_metrics --full-refresh --vars '{"full_refresh": true}'

# Dimensional tables are already full tables, just run them
dbt run -s ez_x402_metrics_by_chain ez_x402_metrics_by_token ez_x402_metrics_by_protocol ez_x402_metrics_by_category ez_x402_metrics_by_bucket ez_x402_metrics_by_version
```

---

## 12. Date Spine and Gap Filling

All models use a date spine starting from `2025-05-01` (x402 launch date on Base) to ensure every date has a row, even if no transactions occurred. Metrics default to 0 for days with no activity. Cumulative sellers are forward-filled using `LAG(...) IGNORE NULLS` so they carry forward the last known value.

For dimension-partitioned models, the date spine is crossed with the set of observed dimension values, starting from each dimension value's first appearance date. This prevents rows for chains/protocols/etc. that didn't exist yet.

---

## 13. Comparison with MPP

| Aspect | x402 | MPP |
|--------|------|-----|
| **Participant metrics** | Sellers only | Both buyers and sellers |
| **Seller qualification** | fraud_flag=0, >2 txns, ≥2 buyers, labeled facilitator | fraud_flag=0, >2 txns, ≥2 buyers (no facilitator concept) |
| **Buyer definition** | Not tracked | fraud_flag=0 only, no threshold |
| **Seller identity** | Server wallet array (`ARRAY_TO_STRING`) | Single address |
| **Facilitator filter** | `facilitator_name != 'other'` | N/A (no facilitators) |
| **Fraud detection** | Circular (buyer in server wallets) + funded pairs | Circular (payer == recipient) + funded pairs |
| **Chains** | 7 chains (base, polygon, solana, arbitrum, avalanche, bsc, sei) | Tempo only |
| **Payment types** | Charges only | Charges + Sessions (escrow channels) |
| **Launch date** | 2025-05-01 | 2026-03-18 |
| **Database** | X402 | RESULTS |
| **Main table materialization** | Incremental | Incremental |
| **Dimensional table materialization** | Full table | Incremental |

See `dbt/models/projects/mpp/mpp-methodology.md` for the MPP equivalent of this document.
