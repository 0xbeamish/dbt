# Chain Migration Validation Report: Arbitrum

## Summary
- **Migration Date:** 2026-02-04 (initial), 2026-02 (refactored in PR #3079)
- **Re-validation Date:** 2026-02-19 (deep fee review)
- **Validator:** Claude Code (automated)
- **Status:** PASS
- **Provider:** Flipside
- **Chain Type:** L2 Arbitrum Nitro (chain_id: 42161)
- **Special Focus:** `additional_chain_metadata` — Arbitrum L1 fee architecture vs OP Stack

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness & Data Gaps | PASS | 4 core models migrated; 50+ staging + 22 projects models traced — all derivations, no true data gaps |
| 2. RAW Layer | PASS | 1:1 Flipside extraction, no forbidden patterns |
| 2.5. Medallion Architecture | PASS | RAW has no NULL-padding, Bronze has all transforms |
| 3. Bronze Layer | PASS | All transforms correct; `additional_chain_metadata` packed with 2 domains |
| 4. Silver Layer | PASS | All 4 models correctly deprecated (Flipside provides full data at RAW) |
| 5. Gold Layer | PASS | 24-column slim schema; `l1_fee` extraction returns NULL (correct — see below) |
| 6. Schema.yml | PASS | All 4 layers have schema.yml |
| 7. Project Config | PASS | `enabled: true`, 4 fact types, warehouses correct |
| 8. Chain Seed | PASS | chain_id=42161, layer-2, arbitrum-nitro, settlement=ethereum |
| 9. Protocol Contracts | PASS | 20 entries, all protocol_codes verified |
| 10. Functional | NOT RUN | Requires Snowflake execution |

---

## `additional_chain_metadata` Assessment

### Transactions (2 domains packed)

```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_block_number', l1_block_number,
        'l1_gas_used', gas_used_for_l1
    ),
    'chain_specific_fees', object_construct_keep_null(
        'timeboosted', timeboosted
    )
) as additional_chain_metadata
```

**`l1_settlement_data` domain:** Contains `l1_block_number` and `l1_gas_used` — the only two L1-related fields Flipside provides for Arbitrum. Notably **does NOT contain `l1_fee`**.

**Why `l1_fee` is NULL for Arbitrum (P0 DOWNGRADED to P2):**

This was previously flagged as a P0 bug. After investigation and **web verification against official documentation**, it is **architecturally correct**:

- **OP Stack chains** (Optimism, Ink, etc.): `tx_fee` = L2 execution fee ONLY. `l1_fee` is a SEPARATE receipt field for L1 data posting cost. Total cost = `tx_fee + l1_fee`.
- **Arbitrum Nitro**: `tx_fee` = TOTAL fee (L2 execution + L1 data posting COMBINED). There is no separate `l1_fee` because the L1 cost is embedded in `tx_fee` by the ArbOS pricing model.

Flipside's `ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS` confirms this — it has `gas_used_for_l1` (estimated L1 gas) but no `l1_fee` column. The field simply doesn't exist upstream.

### Web Verification: Official Documentation Sources

**Arbitrum fee model** ([docs.arbitrum.io/arbos/gas](https://docs.arbitrum.io/arbos/gas), [docs.arbitrum.io/how-arbitrum-works/l1-gas-pricing](https://docs.arbitrum.io/how-arbitrum-works/l1-gas-pricing)):

> "The total fee charged to a transaction is the child chain basefee, multiplied by the sum of the child chain gas used plus the parent chain calldata charge."

The L1 component is converted into L2 gas units (estimated posting cost divided by the current L2 basefee) and **added to the L2 gas consumption** before multiplication by a single basefee. Both components merge into one unified fee — there is no separate L1 fee line item.

**Arbitrum `eth_getTransactionReceipt`** ([docs.arbitrum.io/build-decentralized-apps/arbitrum-vs-ethereum/rpc-methods](https://docs.arbitrum.io/build-decentralized-apps/arbitrum-vs-ethereum/rpc-methods)):

Arbitrum adds exactly **two** fields to transaction receipts:
- `l1BlockNumber` — the L1 block number usable for `block.number` calls
- `gasUsedForL1` — "the amount of gas spent on parent chain calldata in units of child chain gas"

**No `l1Fee` field exists** in Arbitrum receipts. The `gasUsedForL1` is informational only — the actual fee is already combined into `gasUsed * baseFee`.

**OP Stack `eth_getTransactionReceipt`** ([docs.chainstack.com/reference/optimism-gettransactionreceipt](https://docs.chainstack.com/reference/optimism-gettransactionreceipt), [docs.optimism.io/op-stack/transactions/fees](https://docs.optimism.io/op-stack/transactions/fees)):

OP Stack adds **four** L1-specific receipt fields:
- `l1Fee` — the L1 data posting cost (separate from execution fee)
- `l1GasUsed` — gas consumed on L1
- `l1GasPrice` — L1 gas price
- `l1FeeScalar` — scaling factor for dynamic L1 cost

The OP Stack fee formula is: `totalFee = gasUsed * (baseFee + priorityFee) + l1Fee` — the L1 component is **additive and separate**.

### Legacy Code Cross-Check

Validated nextgen fee handling against the legacy Arbitrum pipeline:

**`fact_arbitrum_transactions_v2.sql`** (legacy):
- Uses `tx_fee` directly from `ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS`
- Computes `gas_usd = tx_fee * price` — no separate L1 fee component added
- Never references `l1_fee`, `l1_gas`, or `gas_used_for_l1`

**`get_fundamental_data_for_chain` macro**:
- Aggregates `sum(tx_fee) as fees_native` — treats `tx_fee` as total cost

**`ez_arbitrum_metrics.sql`** (legacy):
- `fees_native = fundamental_data.fees_native + timeboost_fees_native` — total user-facing fees (output alias)
- `l1_fee_allocation` comes from `fact_arbitrum_l1_data_cost.sql`, which queries **Ethereum L1 transactions** to Arbitrum's batch poster contracts (`0x1c47...`, `0x4c6f...`). This is the actual ETH spent on L1, NOT extracted from Arbitrum receipts.
- `treasury_fee_allocation_native = fundamental_data.fees_native - l1_data_cost + 0.97 * timeboost`

**Important Snowflake alias note:** Line 165 of `ez_arbitrum_metrics.sql` reads `coalesce(fees_native, 0) - ...`. In Snowflake, column aliases from the same SELECT clause are NOT referenceable — `fees_native` here resolves to `fundamental_data.fees_native` (= `sum(tx_fee)` only, **excluding** timeboost), NOT the combined alias from line 162. Expanding the formula:
```
treasury = sum(tx_fee) - l1_data_cost + 0.97 * timeboost
         = total_fees - l1_data_cost - 0.03 * timeboost
```
This means 3% of timeboost fees are excluded from treasury (sequencer/burn share), and L1 data posting costs are deducted.

**Conclusion:** Legacy never extracted a separate `l1_fee` from Arbitrum receipts. It treats `tx_fee` as total cost and computes L1 data cost separately by observing Ethereum L1 transactions. Nextgen's `l1_fee = NULL` in Gold is fully consistent with legacy core pipeline behavior.

### P1: L1 Data Cost Decomposition Gap

**The legacy metrics layer decomposes Arbitrum fees into L1 vs L2 components. Nextgen core pipeline does not provide an equivalent mechanism.**

**How legacy does it:**

`fact_arbitrum_l1_data_cost.sql` queries `fact_ethereum_transactions_v2` for transactions sent to Arbitrum's batch poster contracts on Ethereum L1:
- `0x1c479675ad559dc151f6ec7ed3fbf8cee79582b6` (old batch poster)
- `0x4c6f947Ae67F572afa4ae0730947DE7C874F95Ef` (current batch poster)

This produces a **daily aggregate** of actual ETH spent on L1 for batch posting. `ez_arbitrum_metrics.sql` then uses it:
```sql
fees_native (output) = fundamental.fees_native + timeboost           -- total user fees
l1_fee_allocation    = l1_data_cost                                  -- actual L1 spend (from Ethereum)
treasury_fee_alloc   = fundamental.fees_native - l1_data_cost        -- base: tx fees minus L1 cost
                       + 0.97 * timeboost                            -- plus 97% of timeboost (3% to sequencer/burn)
```
Note: `fundamental.fees_native = sum(tx_fee)` from `get_fundamental_data_for_chain` — does NOT include timeboost. See Snowflake alias note above.

**What nextgen has:**

The nextgen core pipeline packs `gas_used_for_l1` into `additional_chain_metadata:l1_settlement_data:l1_gas_used`. This is the ArbOS per-transaction estimate of L1 gas consumption (in L2 gas units). It is **100% populated** in Flipside (verified via Snowflake query, 32.8M rows over 7 days).

**Can we derive L1 cost per-transaction from `gas_used_for_l1`?**

Tested two estimation methods against the legacy L1 data cost (Snowflake analysis, 2026-02-04 to 2026-02-17):

| Method | Formula | Accuracy vs Legacy |
|--------|---------|-------------------|
| A: Price × L1 gas | `gas_price_paid * gas_used_for_l1 / 1e9` | 0.70x – 1.67x (high variance) |
| B: Proportional | `tx_fee * gas_used_for_l1 / (gas_used + gas_used_for_l1)` | 0.70x – 1.26x (moderate variance) |

**Why neither method matches legacy precisely:**

These measure fundamentally different things:
- **Legacy** (`fact_arbitrum_l1_data_cost`): Actual ETH spent by the sequencer on Ethereum L1 to post batches. Observable, deterministic, but only available as a daily aggregate and requires querying Ethereum data.
- **Per-tx estimates** (from `gas_used_for_l1`): What ArbOS *charged* each user for L1 data posting. ArbOS intentionally over/under-charges per-tx using a "fee pool" model to smooth batch costs over time. The surplus/deficit adjusts the L2 basefee dynamically.

On any given day, the per-tx estimates can diverge from actual L1 cost by ±30% because ArbOS pricing is self-correcting over time, not per-batch.

**Snowflake data (sample days, 2026-02-04 to 2026-02-17):**

| Date | Total Fees (ETH) | Legacy L1 Cost (ETH) | Method B Est. (ETH) | Ratio | L1 % of Total |
|------|-----------------|---------------------|--------------------:|------:|---------------:|
| 2026-02-17 | 8.13 | 0.0315 | 0.0312 | 0.99x | 0.39% |
| 2026-02-12 | 9.99 | 0.0921 | 0.1135 | 1.23x | 0.92% |
| 2026-02-06 | 25.91 | 0.7458 | 0.7168 | 0.96x | 2.88% |
| 2026-02-05 | 36.87 | 2.2544 | 2.4225 | 1.07x | 6.11% |

L1 cost is typically 0.2-1% of total Arbitrum fees in the current regime, occasionally spiking higher.

This is flagged as **P1** because `ez_arbitrum_metrics` (and similar downstream consumers) depend on L1/L2 fee decomposition for revenue attribution. The core pipeline itself is correct, but the metrics layer migration will need to solve this.

### P1: Legacy `ez_arbitrum_metrics` Fee Section — Full Gap Analysis

The legacy metrics layer computes Arbitrum fee economics from three specialty data sources. This section maps each line of the fee section against the nextgen medallion pipeline.

**Legacy fee section** (from `ez_arbitrum_metrics.sql`):
```sql
-- Fee Data
, coalesce(fundamental_data.fees_native, 0) + coalesce(timeboost_fees_native, 0) as fees_native
, coalesce(fundamental_data.fees, 0) + coalesce(timeboost_fees, 0) as chain_fees
, coalesce(fundamental_data.fees, 0) + coalesce(timeboost_fees, 0) as fees
, coalesce(fees_native, 0) - coalesce(l1_data_cost_native, 0) + 0.97 * coalesce(timeboost_fees_native, 0) as treasury_fee_allocation_native
, coalesce(fees, 0) - coalesce(l1_data_cost, 0) + 0.97 * coalesce(timeboost_fees, 0) as treasury_fee_allocation
, l1_data_cost_native as l1_fee_allocation_native
, l1_data_cost as l1_fee_allocation
, timeboost_fees_native as timeboost_fees_native
, timeboost_fees as timeboost_fees
```

**Component-by-component mapping:**

| Component | Legacy Source | Nextgen Medallion | Status |
|-----------|-------------|-------------------|--------|
| `sum(tx_fee)` | `get_fundamental_data_for_chain` → `fact_arbitrum_transactions_v2` → Flipside `fact_transactions.tx_fee` | Gold `tx_fee` | **Available** |
| `gas_usd` (`tx_fee * eth_price`) | CoinGecko price join in `fact_arbitrum_transactions_v2` | Not in medallion | **Expected gap** — price joins are metrics layer |
| `timeboost_fees_native` | `fact_arbitrum_timeboost_fees` → Flipside `ez_decoded_event_logs` for `AuctionResolved` events at `0x5fcb496a31b7AE91e7c9078Ec662bd7A55cd3079` | **Not available** | **GAP 1** |
| `timeboost_fees` (USD) | timeboost native × WETH hourly price | **Not available** | **GAP 1** (depends on above + price) |
| `l1_data_cost_native` | `fact_arbitrum_l1_data_cost` → queries **Ethereum** `fact_ethereum_transactions_v2` for batch poster contracts (`0x1c47...`, `0x4c6f...`) | **Not available** | **GAP 2** |
| `l1_data_cost` (USD) | l1_data_cost_native × ETH price | **Not available** | **GAP 2** (depends on above + price) |
| `treasury_fee_allocation` | `fees - l1_data_cost + 0.97 * timeboost` | **Not derivable** | Depends on Gaps 1 + 2 |
| `l1_fee_allocation` | `= l1_data_cost` | **Not derivable** | Depends on Gap 2 |

**Gap 1: Timeboost Auction Fees**

Legacy reads `decoded_log:price` and `decoded_log:firstPriceAmount` from `AuctionResolved` events emitted by the timeboost contract (`0x5fcb...`). This gives the actual ETH paid by express lane auction winners.

Nextgen medallion has:
- `timeboosted` boolean per-transaction in `additional_chain_metadata:chain_specific_fees:timeboosted` — tells you WHICH transactions used the express lane
- Raw events from the timeboost contract — the `AuctionResolved` events exist in Gold events with raw `data`/`topics` fields (the data IS available, just not decoded by any nextgen model yet)

To close this gap, the nextgen analytics layer would need to either:
- Decode `AuctionResolved` events from Gold events (parse raw `data`/`topics` fields)
- Or source from Flipside `ez_decoded_event_logs` directly (same as legacy)

**Gap 2: L1 Data Cost (Ethereum Cross-Chain Observation)**

Legacy queries Ethereum L1 for actual ETH spent by the Arbitrum sequencer to post batches. This is a cross-chain dependency — it requires Ethereum transaction data, not Arbitrum data.

Nextgen medallion has `gas_used_for_l1` per-transaction, which is the ArbOS estimate of L1 gas consumed. This can approximate L1 cost but diverges ±30% daily due to ArbOS fee pool smoothing (see Snowflake analysis above).

To close this gap, the nextgen analytics layer could:
1. **Replicate legacy**: Query nextgen Ethereum Gold transactions for batch poster contract addresses. Produces the "real" L1 cost but creates cross-chain dependency.
2. **Use per-tx estimate**: Aggregate `gas_used_for_l1`-based estimates from Arbitrum data alone. Approximate but self-contained. Method B (`tx_fee * gas_used_for_l1 / (gas_used + gas_used_for_l1)`) tracks within ±30%.
3. **Both**: Per-tx estimate for transaction-level analytics; Ethereum observation for daily metrics reconciliation.

**Gap 3: USD Price Conversions**

Expected and by design. Price joins (CoinGecko, Flipside `ez_prices_hourly`) are a metrics/analytics layer concern, not core medallion. All chains share this gap equally.

**Impact:**

Without Gaps 1 and 2 resolved, the nextgen metrics layer cannot reproduce:
- `fees_native` / `fees` (missing timeboost component)
- `treasury_fee_allocation` (missing both L1 cost and timeboost)
- `l1_fee_allocation` (missing L1 cost)

These are all consumed by `ez_arbitrum_metrics` which powers the Arbitrum project dashboard. The core transaction pipeline is correct, but metrics parity is blocked until the analytics layer addresses these specialty models.

### Cross-Chain L2 Economics Implication

Consumers comparing L2 costs must understand:
- **OP Stack**: query `tx_fee` + `l1_fee` for total cost
- **Arbitrum**: query `tx_fee` alone (already includes L1)

**`chain_specific_fees` domain:** Contains `timeboosted` (Arbitrum express lane auction flag).

### Blocks (1 domain packed)

```sql
object_construct_keep_null(
    'sequencer_data', object_construct_keep_null(
        'send_count', send_count,
        'send_root', send_root
    )
) as additional_chain_metadata
```

Arbitrum sequencer-specific fields (inbox message count and merkle root) packed under `sequencer_data` domain. Good use of the pattern — preserves chain-specific data without polluting universal schema.

### Events / Traces

`null::variant` — correct, no chain-specific fields.

### Hash Computation

`additional_chain_metadata` is NOT in `source_row_hash`. The underlying source fields (`timeboosted`, `l1_block_number`, `gas_used_for_l1`) are hashed directly. Correct.

### Override Columns — Absent (Matches All Chains)

No `has_override` / `override_event_type` / `override_decoded_log` in Arbitrum Gold events. This matches all other Gold events models (Ethereum, Optimism, BSC, etc.) — none currently output override columns. However, the unified `fact_evm_events.sql` (`GOLD.EVM`) explicitly selects these three columns (lines 82-84). When Arbitrum events are included in the unified layer via `build_evm_union_all_sql` (`select *` + UNION ALL), the schema mismatch will cause a compile error. This is a **cross-cutting issue** affecting all chains, not Arbitrum-specific. Tracked separately.

---

## Phase 2: RAW Layer

### Columns Extracted from Flipside

All 31 source columns extracted with type casting. Arbitrum-specific fields:
- `timeboosted` (boolean) — express lane auction flag
- `gas_price_bid` / `gas_price_paid` (float) — Arbitrum Nitro gas naming (mapped to `gas_price` / `effective_gas_price` in Bronze)
- `l1_block_number` (number) — L1 block the batch posted to
- `gas_used_for_l1` (number) — estimated L1 gas consumed

No forbidden patterns (NULL-padding, LOWER(), computed columns).

**Unit note:** `tx_fee` is in **ETH** (not Wei, not Gwei) throughout the entire pipeline — RAW, Bronze, and Gold. This contrasts with gas price fields (`gas_price_bid`, `gas_price_paid`, `max_fee_per_gas`, `max_priority_fee_per_gas`) which are in Gwei from Flipside and converted to Wei (× 1e9) at Bronze. The asymmetry is intentional: Flipside provides `tx_fee` pre-computed in ETH.

---

## Phase 3: Bronze Layer

### Transformation Checklist

| Transformation | blocks | transactions | events | traces |
|----------------|--------|-------------|--------|--------|
| LOWER() on addresses | PASS | PASS | PASS | PASS |
| block_date computation | PASS | PASS | PASS | PASS |
| Chain metadata cross join | PASS | PASS | PASS | PASS |
| source_row_hash (md5) | PASS | PASS | PASS | PASS |
| Gas Gwei→Wei (Flipside) | N/A | PASS (4 gas fields × 1e9; `tx_fee` stays ETH) | N/A | N/A |
| additional_chain_metadata | Packed (sequencer_data) | Packed (l1_settlement_data, chain_specific_fees) | null | null |

### Unique Keys

| Table | Expected | Actual | Status |
|-------|----------|--------|--------|
| blocks | `"block_number"` | `"block_number"` | PASS |
| transactions | `"transaction_hash"` | `"transaction_hash"` | PASS |
| events | `["transaction_hash", "event_index"]` | `["transaction_hash", "event_index"]` | PASS |
| traces | `["transaction_hash", "trace_index"]` | `["transaction_hash", "trace_index"]` | PASS |

---

## Phase 4: Silver Layer

All 4 Silver models correctly deprecated (`enabled=false`):
- `silver_arbitrum_blocks.sql`
- `silver_arbitrum_transactions.sql`
- `silver_arbitrum_events.sql`
- `silver_arbitrum_traces.sql`

Flipside provides tx addresses and receipt fields in RAW, so no Silver enrichment needed. Gold reads directly from Bronze.

---

## Phase 5: Gold Layer

### Configuration

All Gold models have: `materialized="incremental"`, `incremental_strategy="merge"`, `cluster_by=["block_date"]`, `dynamic_warehouse_prehook`. Correct.

### Gold Transactions — 24-Column Schema

Verified: matches the standard slim schema exactly:
```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
l1_fee,  ← NULL for Arbitrum (correct)
input_data,
ingested_at, source_row_hash
```

### Gold Blocks

Includes `additional_chain_metadata` passthrough (sequencer_data packed at Bronze). NULL-pads missing block fields (blob_gas_used, excess_blob_gas, beacon root, withdrawals, requests_hash). All documented.

---

## Phase 6: Schema.yml

All 4 layer schema.yml files present (RAW, Bronze, Silver, Gold). `additional_chain_metadata` documented in all Bronze and Gold models with domain-specific descriptions.

### P2 (Doc): Minor Description Inaccuracies

1. Bronze transactions `additional_chain_metadata` description says it contains `fees.gas_price_bid, fees.gas_price_paid` — but those are top-level columns (`gas_price`, `effective_gas_price`), NOT packed into the VARIANT. The actual packed fields are `l1_settlement_data.l1_block_number`, `l1_settlement_data.l1_gas_used`, and `chain_specific_fees.timeboosted`.

2. Gold transactions `l1_fee` description says "NULL for L1 chains" — but Arbitrum is an L2. Should say "NULL for Arbitrum (Nitro embeds L1 cost in tx_fee) and L1 chains".

---

## Phase 7: Project Config + Seeds

- **dbt_project.yml:** `enabled: true`, `fact_types: ["blocks", "events", "traces", "transactions"]`
- **Chain seed:** chain_id=42161, layer-2, arbitrum-nitro, settlement=ethereum, ETH/18
- **Protocol contracts:** 20 entries (18 stablecoins, 1 WETH, bridge contracts, timeboost). All protocol_codes verified.

---

## Issues Found

| Sev | Issue | Status |
|-----|-------|--------|
| P1 | **Metrics fee decomposition gap** — legacy `ez_arbitrum_metrics` depends on 3 specialty sources not in nextgen medallion: (1) timeboost auction fees from decoded `AuctionResolved` events, (2) L1 data cost from Ethereum L1 batch poster txns, (3) USD price joins. Without these, `treasury_fee_allocation`, `l1_fee_allocation`, and the timeboost component of `fees` cannot be reproduced. Core pipeline is correct; metrics/analytics layer must solve (see recommendation below). | Tracked |
| P2 | **ArbOS system address filter gap** — Legacy `fact_arbitrum_transactions_v2` excludes ArbOS system address `0x00000000000000000000000000000000000a4b05` (both as sender and receiver). Nextgen does NOT apply this filter. This may cause `sum(tx_fee)` in downstream metrics to include internal protocol bookkeeping transactions that legacy excludes. Needs investigation: are ArbOS system txns material to fee totals? If yes, filter in analytics layer. | New |
| P2 | **Batch poster contracts not in seed** — L1 data cost calculation depends on Ethereum batch poster addresses (`0x1c479675ad559dc151f6ec7ed3fbf8cee79582b6`, `0x4c6f947Ae67F572afa4ae0730947DE7C874F95Ef`). These are hardcoded in legacy `fact_arbitrum_l1_data_cost.sql` but not tracked in `protocol_contracts_seed.csv`. Should be added for the nextgen analytics layer (see recommendation below). | New |
| P3 | **Override columns schema mismatch** — `fact_evm_events.sql` expects `has_override`, `override_event_type`, `override_decoded_log` but no Gold events model outputs them. Cross-cutting issue, not Arbitrum-specific. | Tracked separately |

---

## Address Tracking: Protocol Contracts Seed Status

### Already in seed (verified):

| Address | Chain | Type | Seed Entry |
|---------|-------|------|------------|
| `0x2e041280627800801e90e9ac83532fadb6cad99a` | ethereum | treasury/fee_collector | `arbitrum_l1_surplus_fee` |
| `0xbf5041fc07e1c866d15c749156657b8eed0fb649` | arbitrum | treasury/fee_collector | `arbitrum_l2_base_fee` |
| `0x32e7af5a8151934f3787d0cd59eb6edd0a736b1d` | arbitrum | treasury/fee_collector | `arbitrum_l2_surplus_fee` |
| `0x5fcb496a31b7ae91e7c9078ec662bd7a55cd3079` | arbitrum | other/auction | `arbitrum_timeboost_auction` |

### Missing from seed (should be added):

| Address | Chain | Recommended Entry | Purpose |
|---------|-------|-------------------|---------|
| `0x1c479675ad559dc151f6ec7ed3fbf8cee79582b6` | ethereum | `protocol_code=arbitrum, contract_type=infrastructure, contract_subtype=batch_poster, description="Arbitrum old batch poster - posts L2 state batches to Ethereum L1", is_active=False` | Legacy batch poster. Used by `fact_arbitrum_l1_data_cost` to compute actual L1 spend. Mark `is_active=False` since superseded. |
| `0x4c6f947ae67f572afa4ae0730947de7c874f95ef` | ethereum | `protocol_code=arbitrum, contract_type=infrastructure, contract_subtype=batch_poster, description="Arbitrum current batch poster - posts L2 state batches to Ethereum L1"` | Current batch poster. Needed for nextgen L1 data cost model. |
| `0x00000000000000000000000000000000000a4b05` | arbitrum | `protocol_code=arbitrum, contract_type=infrastructure, contract_subtype=system, description="ArbOS system address - internal protocol bookkeeping (filtered in legacy)"` | ArbOS system address. Legacy filters it from tx aggregations. Tracking it enables consistent filtering in nextgen analytics. |

---

## Recommendation: Where to Handle Fee Decomposition

### Core medallion (RAW/Bronze/Silver/Gold): No changes needed

The core pipeline is architecturally correct. `tx_fee` as the total fee, `gas_used_for_l1` as informational metadata, and `l1_fee = NULL` are all faithful to what Arbitrum's protocol provides. Adding derived fee decomposition here would violate the medallion pattern (Gold = clean projection of source data, not derived analytics).

### Analytics/metrics layer (post-Gold): Handle ALL fee economics here

All three gaps — timeboost decoding, L1 data cost, and the ArbOS system address filter — belong in the analytics layer that sits downstream of Gold. Here's why:

1. **Timeboost fees** require event decoding (`AuctionResolved` at `0x5fcb...`). This is a decoded events concern. The raw events already exist in `GOLD.ARBITRUM.FACT_EVENTS`. Once the unified decoded events layer is operational, a timeboost-specific model can decode `price`/`firstPriceAmount` from `data`/`topics` — identical pattern to how legacy reads `ez_decoded_event_logs`, just self-hosted.

2. **L1 data cost** is a cross-chain derivation (Ethereum txns to batch poster addresses). This is fundamentally a metrics/analytics concern — it observes Ethereum L1 to attribute Arbitrum L2 costs. The recommended approach is to replicate `fact_arbitrum_l1_data_cost` as a nextgen analytics model that reads from `GOLD.ETHEREUM.FACT_TRANSACTIONS` where `to_address` in batch poster addresses from the protocol contracts seed. The `gas_used_for_l1` per-tx estimate in `additional_chain_metadata` can complement this for transaction-level attribution (with the documented ±30% caveat).

3. **ArbOS system address filter** should be applied in the analytics layer's transaction aggregation model (the nextgen equivalent of `get_fundamental_data_for_chain`), not in Gold. Gold should remain a complete, unfiltered projection — downstream models choose what to include/exclude.

### Dependency ordering for metrics parity:

```
1. Add batch poster + ArbOS addresses to protocol_contracts_seed.csv (prerequisite)
2. Unified decoded events layer operational (cross-cutting blocker)
3. fact_arbitrum_timeboost_fees_v2 (decoded events → timeboost auction fees)
4. fact_arbitrum_l1_data_cost_v2 (Ethereum Gold txns → batch poster spend)
5. Nextgen get_fundamental_data_for_chain (Gold txns → sum(tx_fee), with ArbOS filter)
6. ez_arbitrum_metrics_v2 (combines 3-5 + prices + all other data sources)
```

Steps 1 can be done now. Steps 3-4 are blocked on step 2. Step 5 is a shared macro concern. Step 6 depends on all prior steps.

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

Every legacy staging and projects model for Arbitrum traces back to Flipside sources already captured in the nextgen Gold layer. Arbitrum has no genesis-style data gap (unlike Optimism/Ethereum).

**Evidence:** Each legacy model's ultimate source was traced:

| Legacy Source | What It Really Is | Nextgen Equivalent |
|---------------|-------------------|-------------------|
| `source('ARBITRUM_FLIPSIDE', 'fact_event_logs')` | Raw event logs | `GOLD.ARBITRUM.FACT_EVENTS` |
| `source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs')` | Decoded `fact_event_logs` | Gold events + ABI decode |
| `source('ARBITRUM_FLIPSIDE', 'ez_native_transfers')` | Filtered `fact_traces` | `GOLD.ARBITRUM.FACT_TRACES` |
| `source('ARBITRUM_FLIPSIDE', 'ez_token_transfers')` | Decoded Transfer events | Gold events + Transfer decode |
| `source('ETHEREUM_FLIPSIDE', 'fact_transactions')` | Ethereum L1 txns | `GOLD.ETHEREUM.FACT_TRANSACTIONS` (cross-chain) |
| Hardcoded VALUES | External/manual data | Seed CSVs |

### What this means for nextgen architecture

**Nothing needs to be stitched into the core pipeline (RAW/Bronze/Silver/Gold).** The 4-model pipeline is complete. All legacy specialty models sit properly as late-stage derivations:

| Category | Models | Where in Nextgen |
|----------|--------|-----------------|
| **Token/stablecoin/native transfers** | `fact_arbitrum_token_transfers`, `stablecoin_transfers`, etc. | **Decoded events / trace-derived layer** (post-Gold). |
| **Decoded events** | `fact_arbitrum_decoded_events` | **Unified decoded events model** (planned, currently disabled). |
| **Timeboost fees** | `fact_arbitrum_timeboost_fees` | **Decoded events layer** — `AuctionResolved` events at `0x5fcb...`. Raw events exist in Gold. P1 for metrics parity. |
| **Revenue** | `fact_arbitrum_revenue` | **Trace-derived** — native transfers to fee vault addresses. Data in Gold traces. |
| **Bridge, DEX** | `fact_arbitrum_one_bridge_*`, `daily_dex_volumes` | **Decoded events layer** — filter/decode from Gold events. |
| **Supply/tokenomics** | 6 models in `projects/raw/supply_metrics/` | **Seed CSVs** (hardcoded) + **decoded events** (burns/mints, DAO/foundation emissions from Gold events). |
| **L1 data cost** | `fact_arbitrum_l1_data_cost` | **Cross-chain derivation** — queries Ethereum Gold transactions. Nextgen also has `gas_used_for_l1` per-tx (different measurement, ±30%). |
| **Metrics/analytics** | `ez_arbitrum_metrics*`, retention, P2P, stablecoin rollups, etc. | **Analytics/metrics layer** — rebuild using shared macros. |
| **Wallet dimensions** | `dim_arbitrum_wallet_*` (6 models) | Separate modeling concern. |

### Dependency chain for metrics parity

```
Gold events/traces (COMPLETE)
  └→ Decoded events layer (PLANNED — blocked on unified layer fix)
       ├→ Token/stablecoin/native transfers
       ├→ Timeboost AuctionResolved (P1 — feeds fee decomposition)
       ├→ Bridge events
       ├→ DEX swap events
       ├→ Mints/burns + DAO/foundation emissions
       └→ Revenue vault transfers
            └→ Analytics/metrics layer
                 ├→ ez_arbitrum_metrics (master — also needs seed CSVs + L1 data cost)
                 ├→ Stablecoin metrics
                 ├→ Supply metrics (+ seed CSVs)
                 └→ All other ez_* models
```

The bottleneck is the **decoded events layer**, not the core pipeline. Timeboost decoding is the highest-priority Arbitrum-specific item for metrics parity.

---

*Re-validated 2026-02-18 by `/validate-final-chain-migration arbitrum` — P0 l1_fee issue resolved (architectural difference, not bug). Web-verified against official docs: [Arbitrum Gas](https://docs.arbitrum.io/arbos/gas), [Arbitrum RPC](https://docs.arbitrum.io/build-decentralized-apps/arbitrum-vs-ethereum/rpc-methods), [OP Stack Fees](https://docs.optimism.io/op-stack/transactions/fees)*

*Deep fee review 2026-02-19 — Treasury formula clarified (Snowflake alias resolution), ArbOS system address gap identified, batch poster seed entries recommended, override columns schema mismatch flagged, tx_fee unit documentation added. Recommendation: all fee decomposition belongs in analytics layer, not medallion.*

---

## Known Issue: Flipside Source Duplicate tx_hash (2026-03-12)

**Status:** OPEN — Flipside confirmed duplicate row can be deleted
**Severity:** P1 (blocks backfill operations)

**Finding:** `ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS` contains at least one duplicate `tx_hash`:
- Hash: `0xf135954c7b2a17c094f917fff69aa215fa9af86443e55f167e701e39afa5ff0f`
- Block 15,458,948 and Block 15,458,950 (same timestamp: `2022-06-23T03:31:06`)
- Same `from_address`, `to_address`, `tx_fee` — identical except `block_number`

**Impact:** During backfill (`fully_backfill_chains: [arbitrum]`), both rows enter the same MERGE batch, triggering Snowflake error 100090. Normal incremental loads may silently accumulate duplicates when rows arrive in different batches.

**Investigation query (requires MEDIUM+ warehouse):**

```sql
SELECT
    tx_hash,
    COUNT(*) AS row_count,
    COUNT(DISTINCT block_number) AS distinct_blocks,
    MIN(block_number) AS min_block,
    MAX(block_number) AS max_block,
    MIN(block_timestamp) AS min_ts,
    MAX(block_timestamp) AS max_ts
FROM ARBITRUM_FLIPSIDE.CORE.FACT_TRANSACTIONS
GROUP BY tx_hash
HAVING COUNT(*) > 1
ORDER BY row_count DESC
LIMIT 20;
```

**Resolution:** Flipside confirmed the duplicate is a source data issue. The erroneous row will be deleted from Flipside source. No QUALIFY dedup added to our RAW layer — adding dedup would mask future source issues and requires knowing which `block_number` is canonical.

**Follow-up:** Deploy `- unique:` test on `transaction_hash` across all Gold transaction models to detect future occurrences. See `documentation/analyses/evm_unique_key_investigation.md` for the full deployment plan.
