# Chain Migration Validation Report: BSC (BNB Smart Chain)

## Summary
- **Validation Date:** 2026-02-18
- **Validator:** Claude Code (automated)
- **Status:** PASS
- **Provider:** Flipside
- **Chain Type:** L1 PoSA (chain_id: 56)
- **Fact Types:** 4 — blocks, events, transactions, traces
- **Reference Chain:** Ethereum (Flipside L1)

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 3 core models migrated (blocks new); ~35 staging + ~12 project specialty models inventoried |
| 2. RAW Layer | PASS | No forbidden patterns; clean type-cast-only extraction from Flipside |
| 3. Bronze Layer | PASS | All transformations correct; `additional_chain_metadata` packed with `blobs` domain for transactions |
| 4. Silver Layer | PASS | All 4 models deprecated (Flipside provides tx addresses in RAW) |
| 5. Gold Layer | PASS | 24-column slim transactions; `l1_fee` correctly NULL for L1; blocks/events/traces pass through |
| 6. Schema.yml | PASS | All 4 layer schema.yml files present; tests comprehensive |
| 7. Project Config | PASS | `enabled: true`, 4 fact types |
| 8. Chain Seed | PASS | `layer-1`, BNB native token, no settlement/rollup fields |
| 9. Protocol Contracts | PASS | 27 stablecoin contracts + 1 WBNB |

---

## Special Focus: `additional_chain_metadata` Assessment

### Transactions (Bronze)

BSC transactions pack `additional_chain_metadata` with **1 domain**:

```sql
object_construct_keep_null(
    'blobs', object_construct_keep_null(
        'blob_versioned_hashes',  -- KZG commitment hashes (EIP-4844)
        'max_fee_per_blob_gas',   -- Max fee per blob gas unit (Gwei→Wei: * 1e9)
        'blob_gas_used',          -- Total blob gas consumed
        'blob_gas_price'          -- Base fee per blob gas (Gwei→Wei: * 1e9)
    )
)
```

**Notable:** BSC gained EIP-4844 blob support via the Haber hard fork (June 2024). Blob fields are mostly NULL for pre-Haber blocks — this is expected and correct.

**Absent domains (expected for L1):**
- No `l1_settlement_data` — BSC is an L1, no L2 fee posting
- No `eip7702` — BSC does not have `authorization_list` field from Flipside (Ethereum-only currently)
- No `receipt_metadata` — not applicable for Flipside provider

**Pattern matches Ethereum reference:** Both use `blobs` domain with the same 4 fields. Ethereum additionally has `eip7702.authorization_list` which BSC correctly omits.

**VARIANT not in hash:** Confirmed — hash computation uses underlying source fields (`blob_gas_used`, `blob_gas_price`, `max_fee_per_blob_gas`) directly, not the VARIANT object.

### Blocks, Events, Traces (Bronze)

All use `null::variant as additional_chain_metadata` — correct. No chain-specific fields at these layers.

### Gold Extraction

- **Transactions:** `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` — correctly returns NULL for BSC L1 (no `l1_settlement_data` domain exists).
- **Blocks/Events/Traces:** Pass through `additional_chain_metadata` as column — correct.

---

## Silver Layer Status

| Model | Status | Rationale |
|-------|--------|-----------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No enrichment needed (no genesis tack-in like Ethereum) |
| Events | Deprecated (`enabled=false`) | Flipside provides tx addresses in RAW; no Silver enrichment needed |
| Traces | Deprecated (`enabled=false`) | Flipside provides tx addresses in RAW; no Silver enrichment needed |

All Silver deprecation is correct for Flipside provider — tx addresses (`origin_from_address`, `origin_to_address`) are available directly in RAW events/traces. Unlike Goldsky chains which need Silver for tx address enrichment, Flipside chains skip Silver entirely.

---

## Gas Price Conversion

Flipside provides gas prices in Gwei. Bronze correctly converts to Wei:

| Field | RAW (Gwei) | Bronze (Wei) |
|-------|-----------|-------------|
| `gas_price` | `gas_price::float` | `gas_price * 1e9` |
| `effective_gas_price` | `effective_gas_price::float` | `effective_gas_price * 1e9` |
| `max_fee_per_gas` | `max_fee_per_gas::float` | `max_fee_per_gas * 1e9` |
| `max_priority_fee_per_gas` | `max_priority_fee_per_gas::float` | `max_priority_fee_per_gas * 1e9` |
| `max_fee_per_blob_gas` | `max_fee_per_blob_gas::float` | `max_fee_per_blob_gas * 1e9` (in VARIANT) |
| `blob_gas_price` | `blob_gas_price::float` | `blob_gas_price * 1e9` (in VARIANT) |

---

## RAW Layer: BSC-Specific Fields

BSC RAW includes some fields not present in Ethereum reference:

| Field | Present In | Notes |
|-------|-----------|-------|
| `milli_timestamp` | RAW blocks only | BSC-specific Flipside field; not carried to Bronze (unused) |
| `total_difficulty` | RAW + Bronze blocks | Ethereum also has this; standard EVM field |
| `blob_gas_used` (transactions) | RAW as varchar | Typed as varchar in Flipside; carried through to VARIANT in Bronze |

All differences are explainable and correctly handled.

---

## Legacy Model Inventory

### Staging (migrated to nextgen)
| Legacy Model | NextGen Equivalent |
|---|---|
| `fact_bsc_events` | RAW → Bronze → Gold events |
| `fact_bsc_transactions_v2` | RAW → Bronze → Gold transactions |
| (no legacy blocks) | RAW → Bronze → Gold blocks (new in nextgen) |
| (no legacy traces) | RAW → Bronze → Gold traces (new in nextgen — Flipside provides) |

### Staging (unmigrated specialty)
| Legacy Model | Category |
|---|---|
| `fact_bsc_decoded_events` | Decoded events |
| `fact_bsc_token_transfers` | Token transfers |
| `fact_bsc_native_token_transfers` | Native transfers |
| `fact_bsc_stablecoin_transfers` | Stablecoin transfers |
| `fact_bsc_stablecoin_metrics_*` (3) | Stablecoin metrics |
| `fact_bsc_stablecoin_balances` | Stablecoin balances |
| `fact_bsc_stablecoin_contracts` | Stablecoin contracts |
| `fact_bsc_contracts` | Contract registry |
| `dim_bsc_contract_addresses` | Contract addresses |
| `dim_bsc_current_balances` | Balances |
| `fact_bsc_address_balances*` (4) | Address balances |
| `fact_bsc_daily_balances` | Daily balances |
| `fact_bsc_nft_trading_volume` | NFT volumes |
| `fact_bsc_rolling_active_addresses` | Active addresses |
| `fact_bsc_supply_data` | Supply data |
| `fact_bsc_p2p_stablecoin_transfers` | P2P transfers |
| `fact_bsc_transfers` | General transfers |
| `fact_bsc_daily_sleep` | Sleep metric |
| `fact_binance_*` (3) | Binance CEX data |

### Projects (unmigrated)
| Legacy Model | Category |
|---|---|
| `ez_bsc_metrics*` (6) | Metrics aggregations |
| `ez_bsc_retention` | Retention metrics |
| `ez_bsc_stablecoin_metrics_*` (2) | Stablecoin aggregations |
| `ez_bsc_address_balances_by_token` | Balance aggregation |
| `ez_bsc_stablecoin_balances` | Stablecoin balance agg |
| `ez_bsc_stablecoin_transfers` | Stablecoin transfer agg |

All unmigrated models are derivations of data already in Gold — no early stitching needed.

---

## Cross-Chain Comparison

BSC follows the **Ethereum Flipside L1 reference** closely:

| Aspect | BSC | Ethereum |
|--------|-----|----------|
| Provider | Flipside | Flipside |
| Chain type | L1 (PoSA) | L1 (PoS) |
| `additional_chain_metadata` domains (txns) | `blobs` only | `blobs` + `eip7702` |
| Silver status | All deprecated | Events/txns active (genesis tack-in) |
| Gas price conversion | Gwei→Wei (`* 1e9`) | Gwei→Wei (`* 1e9`) |
| Blob fields | Present (post-Haber fork) | Present (post-Dencun) |
| `milli_timestamp` (blocks RAW) | Present (BSC-specific) | Not present |
| `authorization_list` | Not present | Present (EIP-7702) |

Key difference: BSC has no genesis tack-in requirement, so Silver is fully deprecated (Ethereum Silver is active for genesis UNION).

---

## Issues

| Sev | Issue | Status |
|-----|-------|--------|
| P1 | **Metrics gap.** Legacy `ez_bsc_metrics` + 5 other metric models depend on decoded events and specialty models not in nextgen. Core pipeline correct; metrics layer must solve. | Tracked |
| P2 (Info) | **Heavy specialty model set.** BSC has ~35 staging + ~12 project legacy models — one of the largest. All are derivations of Gold data. No early stitching needed. | Documented |
| P2 (Info) | **Blob fields mostly NULL.** BSC gained EIP-4844 via Haber fork (June 2024); blob fields are NULL for pre-Haber blocks. Correct behavior. | Documented |
