# MPP Metrics Methodology

This document defines the calculation, filtering, and identification methodology for every metric that appears in the `ez_mpp_metrics` family of tables. It is the authoritative reference for how MPP numbers are produced.

**Source tables** (all in `TRANSFORM.MPP`):

| Table | Description |
|-------|-------------|
| `FACT_MPP_TXNS` | One row per MPP charge transaction (one-shot payments) |
| `FACT_MPP_SESSIONS` | One row per MPP session event (channel_opened, settled, channel_closed, close_requested) |
| `FACT_MPP_FUNDED_PAIRS` | Server-funded-payer relationships for fraud detection |
| `FACT_MPP_DAILY` | Pre-aggregated daily rollup with qualified participant counts (total level) |
| `FACT_MPP_DAILY_BY_TOKEN` | Daily metrics by token address with qualified participant counts |
| `FACT_MPP_DAILY_BY_PAYMENT_TYPE` | Daily metrics by payment type with qualified participant counts |
| `FACT_MPP_DAILY_BY_VERSION` | Daily metrics by fraud_flag with qualified seller counts (no buyers) |

**Output tables** (all in `RESULTS.EZ_METRICS`):

| Table | Grain | Unique Key |
|-------|-------|------------|
| `ez_mpp_metrics` | Daily | `date` |
| `ez_mpp_metrics_by_token` | Daily x Token | `date, token` |
| `ez_mpp_metrics_by_payment_type` | Daily x Payment Type | `date, payment_type` |
| `ez_mpp_metrics_by_version` | Daily x Version | `date, version` |

---

## 1. Transaction Identification

### Charges (one-shot payments)

Identified by `TransferWithMemo` events on TIP-20 contracts (`0x20c0` prefix) on the Tempo chain. A transaction qualifies as an MPP charge if:

- The event topic matches the `TransferWithMemo` signature
- The contract address starts with `0x20c0` (TIP-20 token contracts)
- The memo field starts with `0xef1ed712` (x402 compatibility) or `0x6d7070` ("mpp" prefix)
- The transaction succeeded (`tx_succeeded = true`)
- The TIP-20 payment amount is greater than 0 (`tip20_amount_raw > 0`)

**Address mapping:**
- **Payer** (buyer): `from_address` of the transaction
- **Recipient** (seller): `to_address` of the transaction, falling back to the TIP-20 transfer recipient
- **Token**: The TIP-20 contract address
- **Amount**: `tip20_amount_raw / 1e6` (TIP-20 tokens have 6 decimals, pegged to USD)

### Sessions (streaming/escrow payments)

Identified by events emitted by the TempoStreamChannel escrow contract (`0x33b901018174DDabE4841042ab76ba85D4e24f25`). Four event types are tracked:

| Event | What it means |
|-------|---------------|
| `channel_opened` | Buyer deposits funds into escrow channel |
| `settled` | Buyer authorizes a partial payment to seller from the channel |
| `channel_closed` | Channel is closed, remaining funds returned to buyer |
| `close_requested` | One party initiates channel closure (dispute timeout begins) |

**Address mapping:**
- **Payer** (buyer): `topic_2` of the event (the channel funder)
- **Payee** (seller): `topic_3` of the event (the channel beneficiary)
- **Channel ID**: `topic_1` (links all events for a single channel)
- **Token**: Extracted from `channel_opened` event data (word 1) and propagated to all events via `channel_id`

**Volume**: Only `settled` events carry a USD amount (`deltaPaid` from event data word 2, divided by 1e6).

---

## 2. Fraud Detection

Each transaction or session event carries a `fraud_flag` (0 = real, 1 = gamed). Fraud is detected at the source table level before any metric aggregation.

### Charge fraud detection

A charge is flagged (`fraud_flag = 1`) if **either**:

1. **Circular payment**: `payer == recipient` (paying yourself)
2. **Server-funded payer**: The recipient (server) funded the payer via TIP-20 transfer within the last 7 days, detected at up to 2 hops:
   - **Depth 1**: Server transferred directly to payer
   - **Depth 2**: Server transferred to intermediary, who then transferred to payer

### Session fraud detection

Session fraud is determined **once at channel open time** and propagated to all events for that channel via `channel_id`. A session is flagged if **either**:

1. **Circular channel**: `payer == payee` (self-payment channel)
2. **Server-funded payer**: The payee (server) funded the payer within 7 days before the channel opened, using the same depth-1/depth-2 detection as charges

### Funded pairs methodology

The `transform_mpp_funded_pairs` table maintains a rolling 14-day window of server-to-payer funding relationships. It identifies MPP-relevant addresses by scanning `TransferWithMemo` events, then checks all TIP-20 transfers between those addresses for funding patterns.

**Limitation**: The 14-day rolling window means that fraud flags for transactions older than 14 days cannot be retroactively corrected. A full refresh of `transform_mpp_funded_pairs` followed by `transform_mpp_txns` is required if historical fraud flags need recalculation (and even then, only the last 14 days of funded pairs are recoverable).

---

## 3. Transaction Metrics

These metrics count **all** transactions regardless of fraud flag (both real and gamed are included in totals).

### `txns` (total transactions)

**Formula**: `charge_txns + settlements`

- **Charges**: Count of all qualifying MPP charge transactions on that day
- **Settlements**: Count of `settled` events from session channels on that day
- Each settlement counts as one transaction (representing one payment authorization within a channel)

**Available in**: all 4 tables

### `volume` (total volume, USD)

**Formula**: `charge_volume + session_volume`

- **Charge volume**: Sum of `amount_usd` across all charges
- **Session volume**: Sum of `settled_amount_usd` across all settlement events
- Amounts are in USD (TIP-20 tokens are USD-pegged stablecoins with 6 decimal places)

**Available in**: all 4 tables

### `avg_txn_size`

**Formula**: `volume / txns` (0 if txns = 0)

**Available in**: all 4 tables

### `charge_txns`

Count of MPP charge transactions (one-shot payments) on that day.

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`

### `charge_volume`

Sum of `amount_usd` across all charge transactions.

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`

### `sessions_opened`

Count of `channel_opened` events on that day.

**Available in**: `ez_mpp_metrics`

### `settlements`

Count of `settled` events on that day.

**Available in**: `ez_mpp_metrics`

### `sessions_closed`

Count of `channel_closed` events on that day.

**Available in**: `ez_mpp_metrics`

### `session_volume`

Sum of `settled_amount_usd` across all settlement events.

**Available in**: `ez_mpp_metrics`

### `session_deposits`

Sum of `deposit_amount_usd` across all `channel_opened` events. Represents total funds deposited into escrow channels, not actual payments.

**Available in**: `ez_mpp_metrics`

### `session_txns` / `session_volume` (by_token only)

Per-token session settlement counts and volume. Only appears in `ez_mpp_metrics_by_token`.

---

## 4. Fraud Breakdown Metrics

### `real_txns` / `real_volume`

Transactions and volume where `fraud_flag = 0` (not flagged as gamed).

- **Charges**: `COUNT/SUM WHERE fraud_flag = 0`
- **Sessions**: `COUNT/SUM WHERE event_type = 'settled' AND fraud_flag = 0`
- **Combined**: `charge_real + session_real`

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`, `ez_mpp_metrics_by_payment_type`

### `gamed_txns` / `gamed_volume`

Transactions and volume where `fraud_flag = 1` (flagged as circular or server-funded).

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`, `ez_mpp_metrics_by_payment_type`

### `percent_gamed_txns`

**Formula**: `gamed_txns / txns` (0 if txns = 0)

Ratio of gamed transactions to total transactions (value between 0 and 1).

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`, `ez_mpp_metrics_by_payment_type`

### `percent_gamed_volume`

**Formula**: `gamed_volume / volume` (0 if volume = 0)

Ratio of gamed volume to total volume (value between 0 and 1).

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`, `ez_mpp_metrics_by_payment_type`

---

## 5. Participant Metrics

Participant metrics use **different qualification criteria for buyers vs sellers**. This is intentional and consistent with x402's approach.

### Architecture

Qualification logic lives in the **transform layer** (not in ez_metrics). A shared dbt macro `mpp_qualified_participants` generates the qualification CTEs, used by:
- `transform_mpp_daily` (total level)
- `transform_mpp_daily_by_token` (per token)
- `transform_mpp_daily_by_payment_type` (per payment type)
- `transform_mpp_daily_by_version` (per fraud_flag, sellers only)

Each transform model unions `FACT_MPP_TXNS` and `FACT_MPP_SESSIONS`, applies the qualification criteria, and outputs pre-computed daily/new qualified participant counts. The ez_metrics models then read these pre-computed values and only add date spines, cumulative window functions, and forward-fill logic.

```
FACT_MPP_TXNS + FACT_MPP_SESSIONS
        ↓ (mpp_qualified_participants macro)
transform_mpp_daily[_by_*]  →  qualified_sellers, qualified_buyers, new_qualified_*
        ↓
ez_mpp_metrics[_by_*]      →  cumulative via SUM() OVER() + LAG() IGNORE NULLS
```

### Buyer definition (non-gamed)

A **buyer** is any payer address with at least 1 non-gamed transaction (`fraud_flag = 0`). No further qualification threshold is applied.

**Rationale**: Buyers represent the demand side. Any real (non-gamed) purchase represents genuine demand, so a simple fraud exclusion is sufficient.

### Seller definition (qualified)

A **seller** qualifies on a given day if **all** of the following are met:

1. **Non-gamed transactions only**: Only transactions with `fraud_flag = 0` are considered
2. **Activity threshold**: At least 3 real transactions on that day (`COUNT(*) > 2`, i.e. ≥3)
3. **Counterparty diversity**: At least 2 unique buyers on that day (`COUNT(DISTINCT buyer) >= 2`)

**Rationale**: Sellers are the supply side. The qualification threshold filters out bot/wash-trading sellers that would inflate supply metrics. This is consistent with x402's `qualified_sellers` logic. x402 additionally filters `facilitator_name != 'other'` (excluding unlabeled facilitators), which does not apply to MPP since MPP has no facilitator concept.

### `buyers` (daily)

Count of distinct buyer addresses with at least 1 non-gamed transaction on that day. Pre-computed as `qualified_buyers` in the transform layer.

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`, `ez_mpp_metrics_by_payment_type`
**Not available in**: `ez_mpp_metrics_by_version` (buyer definition requires fraud_flag=0, so buyers would only appear in the "Real" version, making the split meaningless)

### `sellers` (daily)

Count of distinct qualified seller addresses on that day. Pre-computed as `qualified_sellers` in the transform layer.

**Available in**: all 4 tables

### `cumulative_buyers`

Running total of unique buyers over time. A buyer enters the cumulative count on the **first day they have any non-gamed transaction** and is never removed.

**Methodology** (split across transform and ez_metrics layers):

*Transform layer* (in `transform_mpp_daily[_by_*]` via `mpp_qualified_participants` macro):
1. Union charges and sessions where `fraud_flag = 0`
2. Find first appearance of each buyer: `ROW_NUMBER() OVER (PARTITION BY [dimensions], buyer ORDER BY date) = 1`
3. Count new buyers per day → output as `new_qualified_buyers`

*ez_metrics layer*:
4. Running sum: `SUM(new_qualified_buyers) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)`
5. Forward-fill for days with no new buyers: `LAG(...) IGNORE NULLS`

**Available in**: `ez_mpp_metrics`, `ez_mpp_metrics_by_token`, `ez_mpp_metrics_by_payment_type`

### `cumulative_sellers`

Running total of unique qualified sellers over time. A seller enters the cumulative count on the **first day they meet the qualification threshold** and is never removed.

**Methodology** (split across transform and ez_metrics layers):

*Transform layer* (in `transform_mpp_daily[_by_*]` via `mpp_qualified_participants` macro):
1. Compute qualified sellers (fraud_flag=0, >2 txns, ≥2 unique buyers per day per dimension)
2. Find first appearance of each seller: `ROW_NUMBER() OVER (PARTITION BY [dimensions], seller ORDER BY date) = 1`
3. Count new qualified sellers per day → output as `new_qualified_sellers`

*ez_metrics layer*:
4. Running sum: `SUM(new_qualified_sellers) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)`
5. Forward-fill for days with no new sellers: `LAG(...) IGNORE NULLS`

**Important**: The first-appearance detection in the transform layer scans full history (no incremental date filter) to ensure correctness. At current data scale (~24K rows), this is performant.

**Available in**: all 4 tables

---

## 6. Dimension-Specific Behavior

### `ez_mpp_metrics_by_payment_type`

Splits all metrics by `payment_type`:
- **Charge**: One-shot MPP charge transactions
- **Session**: Escrow channel settlement events

Qualification for sellers and buyers is applied **within each payment type independently**. A seller may qualify for Charge but not Session (or vice versa) depending on their transaction patterns in each type.

### `ez_mpp_metrics_by_token`

Splits all metrics by `token` (TIP-20 contract address). Qualification is applied **within each token independently**.

Only transactions with a non-null `token_address` are included (excludes rare edge cases where token cannot be determined).

### `ez_mpp_metrics_by_version`

Splits by `version`:
- **Real**: `fraud_flag = 0`
- **Gamed**: `fraud_flag = 1`

This model is **seller-only** (no buyer metrics). Seller qualification is applied **within each version independently** — meaning a seller in the "Gamed" version must have >2 gamed transactions with ≥2 unique buyers within gamed transactions to qualify.

This model does not include `real_txns`/`gamed_txns`/`percent_gamed_*` columns since it is already split by fraud flag.

---

## 7. Incremental Behavior

### Transform layer (nextgen_dbt)

All `transform_mpp_daily[_by_*]` models use incremental materialization with a lookback window (via `get_lookback_days()`, typically 3 days) for transaction/volume aggregation CTEs.

**First-appearance detection** (for `new_qualified_sellers`/`new_qualified_buyers`) scans full history on every run — this is required for correctness since a seller's first qualifying day could be any historical date. At current data scale (~24K rows in source tables), this is performant. As volume grows, optimization may be needed (e.g., a separate cumulative state table).

### ez_metrics layer (legacy dbt)

All `ez_mpp_metrics` models use incremental materialization with a 3-day lookback for reading from their corresponding transform source. The cumulative window functions (`SUM() OVER()`) read from the full source (not the incrementally-filtered CTE) to ensure the running total is correct.

### Full refresh

To force a complete rebuild (e.g., after schema changes or upstream fraud flag corrections), both layers must be rebuilt:

```bash
# 1. Transform layer (from dbt/nextgen_dbt/)
cd ~/dbt && source syncenv && cd nextgen_dbt
dbt run -s transform_mpp_daily transform_mpp_daily_by_token \
    transform_mpp_daily_by_payment_type transform_mpp_daily_by_version --full-refresh

# 2. ez_metrics layer (from dbt/)
cd ~/dbt && source syncenv
dbt run -s ez_mpp_metrics ez_mpp_metrics_by_token ez_mpp_metrics_by_payment_type \
    ez_mpp_metrics_by_version --full-refresh --vars '{"full_refresh": true}'
```

The `full_refresh` var is required for ez_metrics because the model config uses `full_refresh=var("full_refresh", false)` to protect against accidental full refreshes.

---

## 8. Date Spine and Gap Filling

All models use a date spine starting from `2026-03-18` (MPP launch date) to ensure every date has a row, even if no transactions occurred. Metrics default to 0 for days with no activity. Cumulative metrics are forward-filled using `LAG(...) IGNORE NULLS` so they carry forward the last known value.

For dimension-partitioned models (`by_token`, `by_payment_type`, `by_version`), the date spine is crossed with the set of observed dimension values, starting from each dimension value's first appearance date.
