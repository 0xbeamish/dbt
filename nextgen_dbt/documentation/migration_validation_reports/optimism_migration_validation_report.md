# Optimism — NextGen Migration Validation Report

**Chain:** Optimism (OP Stack L2)
**Provider:** Flipside
**PR:** #3079 (`akhil/nextgen-god-branch`)
**Validated:** 2026-02-18 (re-validated for `additional_chain_metadata` refactor)
**Status:** PASS

---

## Phase Results

| Phase | Area | Status | Notes |
|-------|------|--------|-------|
| 0 | Orientation | PASS | Flipside L2 OP Stack, 4 layers (RAW/Bronze/Silver/Gold) |
| 1 | Legacy Completeness & Data Gaps | PASS | 4 core models migrated; ~40 staging + 25 projects models traced — all derivations, no true data gaps (genesis already handled) |
| 2 | RAW Layer | PASS | No forbidden patterns (no `null::`, `lower()`, `::date as`, `md5`) |
| 3 | Bronze Layer | PASS | `additional_chain_metadata` correctly packs `l1_settlement_data` + `l1_to_l2_deposits_data` |
| 4 | Silver Layer | PASS | 3 deprecated, events ACTIVE for genesis UNION |
| 5 | Gold Layer | PASS | 24-column transactions, correct `l1_fee` extraction |
| 6 | Schema.yml | PASS (P2 docs) | 4 stale `override_decoded_log` references in descriptions |
| 7 | Project Config | PASS | Enabled, all 4 fact types, seeds correct |
| 8 | Cross-Chain | PASS | Correct OP Stack reference implementation |

---

## `additional_chain_metadata` Assessment

### Bronze Transactions — `l1_settlement_data` + `l1_to_l2_deposits_data`

Optimism is the **canonical Flipside OP Stack reference**. Two domains packed:

```sql
object_construct_keep_null(
    'l1_settlement_data', object_construct_keep_null(
        'l1_fee', l1_fee,                          -- Total L1 data posting fee (ETH float)
        'l1_fee_precise_raw', l1_fee_precise_raw,   -- Raw uint256 string (wei)
        'l1_fee_precise', l1_fee_precise,            -- Precise string (ETH)
        'l1_fee_scalar', l1_fee_scalar,              -- Pre-Ecotone scalar
        'l1_gas_used', l1_gas_used,                  -- Estimated L1 gas for tx data
        'l1_gas_price', l1_gas_price,                -- L1 base fee at processing time
        'l1_base_fee_scalar', l1_base_fee_scalar,    -- Ecotone base fee scalar
        'l1_blob_base_fee', l1_blob_base_fee,        -- EIP-4844 blob gas price
        'l1_blob_base_fee_scalar', l1_blob_base_fee_scalar  -- Blob gas scalar
    ),
    'l1_to_l2_deposits_data', object_construct_keep_null(
        'mint', mint,                    -- ETH minted on L2 from L1 deposit
        'mint_precise_raw', mint_precise_raw,
        'mint_precise', mint_precise,
        'source_hash', source_hash       -- Bytes32 identifying L1 deposit origin
    )
)
```

All 9 L1 settlement fields + 4 deposit fields correctly packed. This matches the full set available from Flipside for OP Stack chains.

### Bronze Blocks / Events / Traces — `null::variant`

Correct. No chain-specific metadata for these fact types.

### Bronze Genesis Events — `decoded_event_data`

4 genesis stablecoin models (DAI, USDC.e, USDT, sUSD) correctly pack pre-computed decoded Transfer structures into `additional_chain_metadata:decoded_event_data`:

```sql
object_construct_keep_null(
    'decoded_event_data', object_construct_keep_null(
        'event_type', 'genesis_transfer',
        'decoded_log', object_construct(
            'from', '0x0000000000000000000000000000000000000000',
            'to', to_address,
            'value', balance_raw
        )
    )
)
```

This is the **UNION ALL tack-in pattern**: Bronze builds `additional_chain_metadata` directly as part of a complete synthetic event row. Silver UNIONs these with regular events. No intermediate columns, no repacking. This is the reference implementation for pre-decoded event data — Tempo's TIP-20 LEFT JOIN enrichment pattern was aligned to match this approach (2026-02-19).

### Hash Validation

`additional_chain_metadata` is NOT in `source_row_hash`. Hash uses underlying L1 fee fields directly (`l1_fee`, `l1_fee_precise_raw`, `l1_gas_used`, `l1_gas_price`). Correct — avoids serializing VARIANT.

---

## Silver Layer Status

| Model | Status | Justification |
|-------|--------|---------------|
| Blocks | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |
| Transactions | Deprecated (`enabled=false`) | No genesis txns (unlike Ethereum); Gold reads from Bronze |
| **Events** | **ACTIVE** | UNIONs bronze_optimism_events with 4 genesis stablecoin transfer models (~178,916 synthetic Transfer events for DAI, USDC.e, USDT, sUSD). Only included on `--full-refresh`. |
| Traces | Deprecated (`enabled=false`) | No enrichment needed; Gold reads from Bronze |

Silver events correctly carries `additional_chain_metadata` through as passthrough (line 93).

---

## Gold Layer — 24-Column Transaction Schema

Verified column set matches expected standard:

```
block_number, block_timestamp, block_date, transaction_hash,
from_address, to_address, origin_function_signature, value,
tx_fee, tx_succeeded, gas_used, effective_gas_price,
transaction_index, chain, artemis_chain_id,
tx_type, gas_price, max_fee_per_gas, max_priority_fee_per_gas, value_precise_raw,
l1_fee,           -- additional_chain_metadata:l1_settlement_data:l1_fee::float
input_data,
ingested_at, source_row_hash
```

`l1_fee` correctly extracted: `additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee` — **populated** for Optimism (OP Stack provides `l1_fee` as a separate receipt field).

Gold configuration correct:
- `cluster_by=["block_date"]`
- `snowflake_warehouse='NEXTGEN_OPTIMISM_SMALL'`
- `pre_hook=[dynamic_warehouse_prehook('NEXTGEN_OPTIMISM_SMALL', 'NEXTGEN_OPTIMISM_XL')]`

---

## L1 Fee Handling — OP Stack vs Arbitrum/Linea Comparison

Optimism is the **canonical case** for OP Stack L1 fee handling:

| Chain | Architecture | `tx_fee` Meaning | `l1_fee` at Gold | Total Cost |
|-------|-------------|-----------------|-----------------|------------|
| **Optimism** (OP Stack) | Separate L1 fee | L2 execution only | **Populated** (from receipt) | `tx_fee + l1_fee` |
| Arbitrum (Nitro) | Embedded L1 cost | L2 + L1 combined | NULL | `tx_fee` |
| Linea (ZK) | Embedded in gas price | L2 + L1 combined | NULL | `tx_fee` |

Flipside provides all 9 L1 settlement fields for Optimism. The cross-chain query pattern `tx_fee + COALESCE(l1_fee, 0)` gives correct totals for all architectures.

### Legacy `fact_optimism_l1_data_cost.sql` — Superseded

Legacy model queries Ethereum L1 txns to 6 batch poster contracts:
- `0x4BF681894abEc828B212C906082B444Ceb2f6cf6`
- `0x5E4e65926BA27467555EB562121fac00D24E9dD2`
- `0xFF00000000000000000000000000000000000010`
- `0xbe5dab4a2e9cd0f27300db4ab94bee3a233aeb19`
- `0xd2e67b6a032f0a9b1f569e63ad6c38f7342c2e00`
- `0xe969c2724d2448f1d1a6189d3e2aa1f37d5998c1`

Unlike Arbitrum (where L1 cost is only available via this cross-chain observation), Optimism nextgen has per-tx `l1_fee` natively from receipts. The legacy L1 data cost model is an aggregate approximation; nextgen is per-tx precision. **Improvement over legacy.**

---

## Issues Found

| Sev | Issue | Details |
|-----|-------|---------|
| ~~P2 (Doc)~~ | Gold transactions `l1_fee` comment imprecision | **Resolved 2026-02-19**: `l1_fee` dropped as promoted column. Gold now passes through `additional_chain_metadata` VARIANT. See [l1_fee analysis](l1_fee_gold_schema_analysis.md). |
| ~~P2 (Doc)~~ | Gold transactions schema.yml `l1_fee` description | **Resolved 2026-02-19**: Column removed from Gold schema. |
| P2 (Doc) | 4 stale `override_decoded_log` references in schema.yml | RAW schema.yml line 347, Bronze schema.yml lines 350, 354, 397. Code correctly uses `additional_chain_metadata:decoded_event_data` but descriptions still reference old pattern. Part of broader `override_decoded_log` cleanup tracked cross-codebase. |
| P2 (Doc) | Bronze transactions `additional_chain_metadata` schema.yml uses flat `l1.` prefix | Description uses `l1.l1_fee` format instead of documenting domain structure (`l1_settlement_data.l1_fee`). |

---

## Legacy Models: Data Gap vs. Derivation Assessment

### Conclusion: No true data gaps. All legacy models are derivations.

Every legacy staging and projects model for Optimism traces back to Flipside sources that are **already captured** in the nextgen Gold layer. The only true data gap — genesis stablecoin balances — is already handled (stitched into Silver events).

**Evidence:** Each legacy model's ultimate source was traced:

| Legacy Source | What It Really Is | Nextgen Equivalent |
|---------------|-------------------|-------------------|
| `source('*_FLIPSIDE', 'fact_event_logs')` | Raw event logs | `GOLD.OPTIMISM.FACT_EVENTS` |
| `source('*_FLIPSIDE', 'ez_decoded_event_logs')` | Decoded `fact_event_logs` | Gold events + ABI decode |
| `source('*_FLIPSIDE', 'ez_native_transfers')` | Filtered `fact_traces` (value > 0) | `GOLD.OPTIMISM.FACT_TRACES` |
| `source('*_FLIPSIDE', 'ez_token_transfers')` | Decoded Transfer events from `fact_event_logs` | Gold events + Transfer decode |
| Hardcoded VALUES | External/manual data | Seed CSVs |

### What this means for nextgen architecture

**Nothing needs to be stitched into the core pipeline (RAW/Bronze/Silver/Gold).** The 4-model pipeline is complete. All legacy specialty models sit properly as late-stage derivations:

| Category | Models | Where in Nextgen |
|----------|--------|-----------------|
| **Token/stablecoin/native transfers** | `fact_optimism_token_transfers`, `native_transfers`, `stablecoin_transfers` | **Decoded events / trace-derived layer** (post-Gold). Data is in Gold events/traces — needs decoding + contract filtering. |
| **Decoded events** | `fact_optimism_decoded_events` | **Unified decoded events model** (already planned, currently disabled). |
| **Bridge, DEX, revenue** | `fact_optimism_bridge_*`, `daily_dex_volumes`, `revenue_share` | **Decoded events layer** — filter/decode specific contract events from Gold. Revenue share is cross-chain (reads Base, Ethereum, Unichain events). |
| **Supply/tokenomics** | 10 models in `projects/raw/supply_metrics/` | **Seed CSVs** (hardcoded schedules) + **decoded events** (mints/burns, grants from Gold events). Self-contained DAG. |
| **Metrics/analytics** | `ez_optimism_metrics*`, retention, stablecoin rollups, P2P, etc. | **Analytics/metrics layer** — rebuild on top of decoded events + seeds using shared macros. |
| **Cross-chain** | `fact_optimism_l1_data_cost` | **Superseded** — nextgen has per-tx `l1_fee` natively. |
| **Wallet dimensions** | `dim_optimism_wallet_*` | Separate modeling concern (heuristic-based classification). |

### Dependency chain for metrics parity

```
Gold events/traces (COMPLETE)
  └→ Decoded events layer (PLANNED — blocked on unified layer fix)
       ├→ Token transfers (stablecoin, ERC-20, native)
       ├→ Bridge events
       ├→ DEX swap events
       ├→ Mints/burns
       └→ Revenue vault transfers
            └→ Analytics/metrics layer
                 ├→ ez_optimism_metrics (master)
                 ├→ Stablecoin metrics
                 ├→ Supply metrics (+ seed CSVs)
                 └→ All other ez_* models
```

The bottleneck is the **decoded events layer**, not the core pipeline.

---

## Seeds Validation

| Seed | Status |
|------|--------|
| `chains_seed.csv` | PASS — `optimism,evm,eip155,10,...,layer-2,...,op-stack,ethereum` |
| `protocol_contracts_seed.csv` | PASS — 14 contracts (stablecoins, WETH, OP token, canonical bridge) |
| `protocols_seed.csv` | PASS — All 13 protocol codes verified present |
| `dbt_project.yml` | PASS — `enabled: true`, `fact_types: [blocks, events, traces, transactions]` |

---

## Genesis Stablecoin Transfers

Optimism has a unique **genesis transfer** pattern (similar to Ethereum's genesis tack-ins):

| Token | Contract | Decimals |
|-------|----------|----------|
| DAI | `0xda10009cbd5d07dd0cecc66161fc93d7c9000da1` | 18 |
| USDC.e | `0x7f5c764cbc14f9669b88837ca1490cca17c31607` | 6 |
| USDT | `0x94b008aa00579c1307b0ef2c499ad98a8ce58e58` | 6 |
| sUSD | `0x8c6f28f2f1a3c87f0f938b96d27520d9751ec8d9` | 18 |

- **~178,916 synthetic Transfer events** at mainnet launch (2021-11-11)
- RAW: Extract from landing JSON, type cast only
- Bronze: Schema-aligned with `bronze_optimism_events`, decoded structures packed in `additional_chain_metadata:decoded_event_data`
- Silver: UNION ALL with regular events (full refresh only)
- Gold: Passthrough from Silver

---

## Verdict

**PASS.** Optimism is the canonical Flipside OP Stack L2 reference implementation. Clean architecture with proper `additional_chain_metadata` domain packing for both L1 settlement data and L1→L2 deposit data. Genesis transfer models correctly use the VARIANT `decoded_event_data` domain (replacing old `override_decoded_log` columns). Only P2 documentation items flagged. No data gaps in core pipeline — `l1_fee` is natively available from receipts (improvement over legacy's Ethereum L1 observation approach).
