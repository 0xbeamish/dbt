# Chain Migration Validation Report: Abstract

## Summary
- **Validation Date:** 2026-02-18
- **Validator:** Claude Code (automated)
- **Status:** PASS
- **Provider:** Goldsky
- **Chain Type:** L2 ZK Stack / ZKsync (chain_id: 2741)
- **Fact Types:** 3 — blocks, events, transactions (no traces)
- **Special Focus:** `additional_chain_metadata` VARIANT pattern review

---

## Phase Results

| Phase | Status | Notes |
|-------|--------|-------|
| 1. Legacy Completeness | PASS | 3 core models migrated (blocks new); 4 specialty models inventoried |
| 2. RAW Layer | PASS | No forbidden patterns; clean type-cast-only extraction |
| 3. Bronze Layer | PASS | All transformations correct; `additional_chain_metadata` packed with 3 domains for transactions |
| 4. Silver Layer | PASS | Blocks/txns deprecated; events ACTIVE for tx address enrichment via LEFT JOIN |
| 5. Gold Layer | PASS | 24-column slim transactions; `l1_fee` extracted from `additional_chain_metadata`; blocks/events pass through VARIANT |
| 6. Schema.yml | PASS | All 4 layer schema.yml files present; tests comprehensive |
| 7. Project Config | PASS | `enabled: true`, 3 fact types (no traces) |
| 8. Chain Seed | PASS | `layer-2`, `zk-stack`, `settlement_chain_id=1`, `da_layer=ethereum` |
| 9. Protocol Contracts | N/A | No Abstract protocol contracts in seed |

---

## Special Focus: `additional_chain_metadata` Assessment

### Transactions (Bronze)

Abstract transactions pack `additional_chain_metadata` with **3 domains**:

```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_fee',             -- Total L1 data posting fee (Wei)
        'l1_gas_used',        -- Estimated L1 gas consumed
        'l1_gas_price',       -- L1 base fee at time of processing
        'l1_fee_scalar',      -- Scalar multiplier (nil after Ecotone)
        'l1_blob_base_fee'    -- L1 blob gas price (post-Ecotone)
    ),
    'blobs', object_construct_keep_null(
        'max_fee_per_blob_gas'  -- EIP-4844 blob gas cap
    ),
    'receipt_metadata', object_construct_keep_null(
        'receipt_root_hash'     -- Merkle root of receipts trie (always zero on ZKsync Era)
    )
)
```

**Notable:** Abstract (ZKsync) has L1 fee fields from Goldsky — unlike Linea (ZK rollup) which embeds L1 costs in gas price. Goldsky provides `receipt_l1_fee`, `receipt_l1_gas_used`, `receipt_l1_gas_price`, `receipt_l1_fee_scalar`, and `receipt_l1_blob_base_fee` in the transactions parquet. All are correctly extracted and packed.

**OP Stack fields NOT present (expected):** `l1_base_fee_scalar`, `l1_blob_base_fee_scalar` — these are Ecotone-specific OP Stack fields, not applicable to ZKsync.

**VARIANT not in hash:** Confirmed — hash computation uses underlying converted fields directly (`l1_fee_converted`, etc.), not the VARIANT object.

### Blocks and Events (Bronze)

Both use `null::variant as additional_chain_metadata` — correct. No chain-specific fields at these layers.

### Gold Extraction

- **Transactions:** `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` — correctly extracts L1 fee for cross-chain economics.
- **Blocks/Events:** Pass through `additional_chain_metadata` as column — correct.

---

## Silver Layer Status

| Model | Status | Rationale |
|-------|--------|-----------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Events | **Active** | Goldsky doesn't provide tx addresses in logs; Silver joins to Bronze transactions for `tx_from_address`/`tx_to_address`, `origin_function_signature`, `tx_succeeded` |

Silver events uses LEFT JOIN (not inner) to Bronze transactions, preserving orphan events. Hash correctly chains from Bronze hash + enriched fields.

---

## Legacy Model Inventory

### Staging (migrated to nextgen)
| Legacy Model | NextGen Equivalent |
|---|---|
| `fact_abstract_events` | RAW → Bronze → Silver → Gold events |
| `fact_abstract_transactions` | RAW → Bronze → Gold transactions |
| (no legacy blocks) | RAW → Bronze → Gold blocks (new in nextgen) |

### Staging (unmigrated specialty)
| Legacy Model | Category | Notes |
|---|---|---|
| `fact_abstract_decoded_events` | Decoded events | Requires decoded events layer |
| `fact_abstract_token_transfers` | Token transfers | Derivation of events (Transfer topic) |
| `fact_abstract_fundamental_metrics` | Metrics | Derivation of core data |

### Projects (unmigrated)
| Legacy Model | Category | Notes |
|---|---|---|
| `ez_abstract_metrics` | Metrics | Aggregation layer |

All unmigrated models are derivations of data already in Gold — no early stitching needed.

---

## Cross-Chain Comparison

Abstract is the **ZKsync reference implementation** for Goldsky chains. Key architectural differences from OP Stack (Ink):

| Aspect | Abstract (ZKsync) | Ink (OP Stack) |
|--------|-------------------|----------------|
| L1 fee data | Available from Goldsky | Available from Goldsky |
| `l1_base_fee_scalar` | Not applicable (ZKsync) | Present (Ecotone) |
| `l1_blob_base_fee_scalar` | Not applicable (ZKsync) | Present (Ecotone) |
| `receipt_root_hash` | Present (ZKsync-specific) | Not present |
| Traces | Not available | Available |
| `receipt_metadata` domain | Present | Not present |

---

## Issues

| Sev | Issue | Status |
|-----|-------|--------|
| P1 | **Metrics fee decomposition gap.** Legacy `ez_abstract_metrics` depends on decoded events and fundamental metrics not yet in nextgen. Core pipeline correct; metrics layer must solve. | Tracked |
| P2 | **Genesis block NULL `block_timestamp`.** Block 0 has no timestamp from Goldsky (expected — genesis blocks are config-defined, not validator-produced). Caused `raw_blocks_block_timestamp_not_null` test failure, cascading to SKIP Bronze + Gold blocks (7 skips). Fixed in PR #3141. | Fixed (2026-02-24) |

---

## Changelog

### 2026-02-24 — Genesis block NULL timestamp fix (PR #3141)

**Problem:** Full-refresh of Abstract blocks pipeline failed with 1 error / 7 skips. The `raw_blocks_block_timestamp_not_null` test found 1 row with NULL `block_timestamp`, blocking the entire blocks pipeline (Bronze + Gold skipped). Events and transactions unaffected.

**Root cause:** Goldsky delivers block 0 (genesis) with a NULL `block_timestamp`. This is expected — genesis blocks are hardcoded in chain config, not produced by validators. Confirmed by upstream query: block 0 has zero-address miner, 0 transactions, 0 gas, null parent hash.

**Fix (defense in depth, scoped to block 0 at both layers):**
- **RAW model:** No change — preserves NULL faithfully per layer rules
- **RAW test:** Added `where: "number != 0"` — carves out genesis only; any other NULL timestamp still fails
- **Bronze model:** `CASE WHEN number = 0 THEN COALESCE(ts, '1970-01-01') ELSE ts END` — epoch 0 sentinel scoped to block 0 only; non-genesis NULLs pass through untouched

**Follow-up:** 12 other Goldsky chains lack this genesis block guard and may hit the same failure on full-refresh.
