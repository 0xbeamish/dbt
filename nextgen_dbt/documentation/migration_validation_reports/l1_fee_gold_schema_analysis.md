# `l1_fee` and `additional_chain_metadata` — Gold Transaction Schema Analysis

## Decision

**Drop `l1_fee` as a promoted top-level column in Gold transactions. Carry `additional_chain_metadata` through as a full VARIANT instead (matching Gold blocks). Fee calculation is inherently chain-specific and belongs in the analytics layer, driven by config-aware macros.**

**Date:** 2026-02-19

---

## Problem Statement

Every nextgen Gold transaction model previously included `l1_fee` as column 21 of the 24-column schema:

```sql
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee,
```

This expression was copy-pasted across all Gold models (now 28, was 22 when this analysis was written). It destructively extracted one field from `additional_chain_metadata` and discarded the full VARIANT. This was problematic for three reasons:

1. **Dishonest for 10 chains.** For chains where Bronze doesn't pack `l1_settlement_data` (Kaia, Ethereum, Polygon, etc.) or doesn't include an `l1_fee` key (Arbitrum), the expression points at a VARIANT path that doesn't exist. The NULL it returns is correct by accident of Snowflake's tolerance, not by design.

2. **Misleading for fee aggregation.** The column invites `SUM(l1_fee)` across chains for "total L1 costs" — but this misses Arbitrum (where L1 cost is embedded in `tx_fee`) and any chain needing cross-chain observation. Fee decomposition is fundamentally chain-specific and cannot be flattened into a universal column.

3. **Drops the VARIANT.** Gold transactions currently discards `additional_chain_metadata` after extracting `l1_fee`. Gold blocks carries the full VARIANT through. This asymmetry means chain-specific transaction data (timeboosted, fee_payer, l1_gas_used, l1_gas_price, l1_fee_scalar, etc.) is inaccessible at the Gold and unified layers.

---

## Why `l1_fee` Does NOT Earn Its Place on the Gold Schema

### The total-fee argument doesn't hold up

The primary argument for `l1_fee` as a column: it enables `tx_fee + COALESCE(l1_fee, 0)` as a universal total-fee formula. But:

1. **The same formula works with VARIANT extraction:**
   ```sql
   tx_fee + COALESCE(additional_chain_metadata:l1_settlement_data:l1_fee::float, 0)
   ```
   Returns the exact same result for all 28 chains. The promoted column saves one VARIANT path traversal — not worth the semantic confusion.

2. **`tx_fee` itself has inconsistent semantics across chains:**
   - OP Stack: `tx_fee` = L2 execution only (INCOMPLETE without l1_fee)
   - Everything else: `tx_fee` = total cost (L1 component already embedded or not applicable)

   Having `l1_fee` as a column patches this for the total-fee use case, but does so by creating a different silent failure for the fee-decomposition use case.

3. **You cannot guarantee accurate net fees in aggregate from the unified table.** Arbitrum needs timeboost revenue (decoded events), actual L1 cost (Ethereum cross-chain observation), and ArbOS system address filtering. OP Stack needs l1_fee from the VARIANT. L1 chains are simple. No single column set handles all of these. If aggregate fee calculation requires chain-specific logic regardless, the promoted column is useless — it serves neither the simple case (which doesn't need it) nor the complex case (which can't use it).

### The VARIANT approach is more honest

If `additional_chain_metadata` is carried through as a VARIANT, a consumer querying fees must explicitly unpack chain-specific fields. This forces them to confront the question: "how does this chain calculate fees?" instead of assuming `l1_fee` is a universal concept.

### Gold blocks already carries the VARIANT through

Gold blocks passes `additional_chain_metadata` as a full VARIANT (sequencer_data for Arbitrum, etc.). Gold transactions destructively extracting one field and dropping the rest is an inconsistency.

---

## Complete Chain Inventory

### Bronze `additional_chain_metadata` — What each chain actually packs

| # | Chain | Provider | Layer | Tech | Bronze packs `l1_settlement_data`? | Has `l1_fee` key? |
|---|-------|----------|-------|------|------------------------------------|-------------------|
| 1 | Ethereum | Flipside | L1 | — | No — packs `blobs`, `eip7702_delegation_data` | N/A |
| 2 | Optimism | Flipside | L2 | OP Stack | **Yes** — full breakdown (9 fields) | **Yes (real data)** |
| 3 | Arbitrum | Flipside | L2 | Nitro | **Yes** — only `l1_block_number`, `l1_gas_used` | **No** |
| 4 | Linea | Goldsky | L2 | ZK | **Yes** — all keys, values empty | Yes (empty) |
| 5 | Abstract | Goldsky | L2 | ZK Stack | **Yes** — full breakdown | **Yes (real data)** |
| 6 | Unichain | Goldsky | L2 | OP Stack | **Yes** — full breakdown | **Yes (real data)** |
| 7 | Soneium | Goldsky | L2 | OP Stack | **Yes** — full breakdown | **Yes (real data)** |
| 8 | Worldchain | Goldsky | L2 | OP Stack | **Yes** — full breakdown | **Yes (real data)** |
| 9 | Ink | Goldsky | L2 | OP Stack | **Yes** — full breakdown | **Yes (real data)** |
| 10 | Celo | Goldsky | L2 | OP Stack | No — packs `chain_specific_fees` only | N/A |
| 11 | Plasma | Goldsky | L1 | — | **Yes** — all keys, values empty | Yes (empty) |
| 12 | Tempo | Goldsky | L1 | reth | **Yes** — all keys, values empty | Yes (empty) |
| 13 | Berachain | Goldsky | L1 | — | **Yes** — all keys, values NULL | Yes (NULL) |
| 14 | Hyperevm | Goldsky | L1 | — | **Yes** — all keys, values empty | Yes (empty) |
| 15 | Story | Goldsky | L1 | — | **Yes** — all keys, values empty | Yes (empty) |
| 16 | Kaia | Dune | L1 | Klaytn | No — packs `chain_specific_fees` only | N/A |
| 17 | Sei | Dune | L1 | — | No — packs `chain_specific_fees` only | N/A |
| 18 | Monad | Dune | L1 | — | No — packs `chain_specific_fees`, `eip7702` | N/A |
| 19 | Gnosis | Flipside | L1 | — | No — `null::variant` | N/A |
| 20 | Polygon | Flipside | L1 | — | No — `null::variant` | N/A |
| 21 | Avalanche | Flipside | L1 | — | No — `null::variant` | N/A |
| 22 | BSC | Flipside | L1 | — | No — packs `blobs` only | N/A |

> **Note:** 6 additional chains have been onboarded since this inventory was created (Base, Codex, Plume, Sonic, Tron, ZkSync — 28 total). Their `additional_chain_metadata` packing should be verified if this inventory is referenced for decisions.

### Summary (as of original 22-chain inventory)

- **6 chains** have real `l1_fee` data (OP Stack + ZK Stack L2s)
- **6 chains** have the `l1_fee` key but empty values (Goldsky L1s/ZK rollups)
- **1 chain** has `l1_settlement_data` without `l1_fee` key (Arbitrum — architectural absence)
- **9 chains** have no `l1_settlement_data` at all (Flipside/Dune L1s, Celo)

---

## `additional_chain_metadata` Domain Inventory

What each chain packs into the VARIANT at Bronze (currently discarded by Gold transactions):

| Domain | Chains | Fields | Value to Analytics |
|--------|--------|--------|--------------------|
| `l1_settlement_data` | 13 chains | l1_fee, l1_gas_used, l1_gas_price, l1_fee_scalar, l1_blob_base_fee, l1_blob_base_fee_scalar, l1_base_fee_scalar, l1_block_number | **High** — L1/L2 fee decomposition, cost attribution |
| `chain_specific_fees` | Arbitrum, Kaia, Sei, Celo | timeboosted, fee_payer, priority_fee_per_gas, gateway_fee, fee_currency | **High** — chain-specific fee mechanics |
| `l1_to_l2_deposits_data` | Optimism | mint, mint_precise_raw, mint_precise | **Medium** — L1→L2 deposit tracking |
| `blobs` | BSC, Ethereum, Goldsky chains | max_fee_per_blob_gas, blob_gas_price | **Medium** — EIP-4844 economics |
| `eip7702_delegation_data` | Ethereum, Monad | authorization_list | **Low** — EIP-7702 tracking |
| `ingestion_metadata` | Plasma | filename, load_timestamp_utc | **Low** — Snowpipe debugging |

**All of this data is currently inaccessible at the Gold transaction layer.** Carrying `additional_chain_metadata` through fixes this.

---

## Fee Calculation Is Chain-Specific

### The fundamental problem

`tx_fee` has different semantics depending on chain type:

| Chain Type | `tx_fee` means | Separate `l1_fee`? | Total fee formula |
|-----------|-----------------|---------------------|-------------------|
| **L1** (Ethereum, Kaia, etc.) | Total fee | N/A | `tx_fee` |
| **OP Stack** (Optimism, Ink, etc.) | L2 execution only | Yes (receipt field) | `tx_fee + l1_fee` |
| **Arbitrum Nitro** | Total (L1 embedded) | No | `tx_fee` |
| **ZK Rollup** (Linea) | Total (L1 embedded) | No | `tx_fee` |

No single column or formula handles fee decomposition across all chain types. The promoted `l1_fee` column handles total-fee calculation for OP Stack (because you add it to `tx_fee`) and happens to produce the right total for everything else (because NULL + COALESCE = 0). But this is an accident of math, not a sound abstraction.

### Fee calculation tiers

Fee economics has increasing complexity that maps to different architectural layers:

**Tier 1: Total fee (self-contained, from chain's own Gold data)**
```
L1 chains:   tx_fee
OP Stack:    tx_fee + additional_chain_metadata:l1_settlement_data:l1_fee::float
Arb Nitro:   tx_fee
ZK Rollups:  tx_fee
```
Handleable by a config-driven macro on the unified table.

**Tier 2: L1/L2 fee decomposition (self-contained for some chains)**
```
OP Stack:    l1 = l1_fee (from VARIANT), l2 = tx_fee
Arb Nitro:   l1 ≈ tx_fee * gas_used_for_l1 / (gas_used + gas_used_for_l1)  [±30% estimate]
Others:      not decomposable from chain data alone
```
Handleable by a config-driven macro, with documented caveats for estimation.

**Tier 3: Cross-chain observation (requires external data)**
```
Arb actual L1 cost:  query Ethereum batch poster txns → fact_arbitrum_l1_data_cost
USD conversions:     price joins → CoinGecko / Flipside ez_prices_hourly
```
Cannot be handled from the unified table. Requires analytics models that JOIN multiple Gold tables.

**Tier 4: Protocol-specific revenue**
```
Arb timeboost:       decoded AuctionResolved events → fact_arbitrum_timeboost_fees
Arb treasury alloc:  L1 cost + timeboost + tx fees → ez_arbitrum_metrics
Revenue vaults:      native transfers to fee collector addresses → fact_arbitrum_revenue
```
Fully analytics-layer. Chain-specific models with chain-specific logic.

**The core Gold table serves Tiers 1-2. Tiers 3-4 are analytics-layer models.**

---

## Config-Driven Fee Macros (Proposed Architecture)

The chain seed already has `layer` and `consensus_mechanism` columns that distinguish fee model types. A config-driven macro can use these to generate chain-appropriate fee expressions.

### Tier 1: Total fee

```sql
{% macro get_total_fee_expr(chain_type) %}
  {% if chain_type == 'op-stack' %}
    tx_fee + COALESCE(additional_chain_metadata:l1_settlement_data:l1_fee::float, 0)
  {% else %}
    tx_fee  {# Arbitrum Nitro, ZK rollups, L1: tx_fee is already total #}
  {% endif %}
{% endmacro %}
```

### Tier 2: L1 cost estimate

```sql
{% macro get_l1_fee_estimate_expr(chain_type) %}
  {% if chain_type == 'op-stack' %}
    additional_chain_metadata:l1_settlement_data:l1_fee::float
  {% elif chain_type == 'arbitrum-nitro' %}
    tx_fee * additional_chain_metadata:l1_settlement_data:l1_gas_used::float
    / NULLIF(gas_used + additional_chain_metadata:l1_settlement_data:l1_gas_used::float, 0)
  {% else %}
    null::float  {# L1 or no decomposition available #}
  {% endif %}
{% endmacro %}
```

These macros would be used in the analytics layer (e.g., a nextgen `get_fundamental_data_for_chain`) — not in Gold itself. Gold provides the building blocks; analytics assembles them with chain-aware logic.

### Cross-chain dependencies (Tiers 3-4)

For Arbitrum's actual L1 cost, the analytics layer JOINs across chains:

```
GOLD.ARBITRUM.FACT_TRANSACTIONS       →  self-contained per-tx data
  + GOLD.ETHEREUM.FACT_TRANSACTIONS   →  batch poster actual L1 spend
  + GOLD.ARBITRUM.FACT_EVENTS         →  timeboost AuctionResolved events
  + price data                        →  USD conversion
  = ez_arbitrum_metrics               →  full fee economics
```

The core table provides building blocks. The analytics layer assembles them. No macro on the unified table can handle cross-chain dependencies.

---

## Schema Mismatch Finding

During this analysis, a schema mismatch was identified between per-chain Gold models and the unified `fact_evm_transactions`:

| Layer | Column Count | Notable Columns |
|-------|-------------|-----------------|
| Per-chain Gold (post-change) | 24 | `additional_chain_metadata` (VARIANT passthrough), no `l1_fee` |
| Unified `fact_evm_transactions` (stale) | ~36+ | `l1_fee`, `l1_transaction_metadata`, `blob_versioned_hashes`, `fallback_price`, `y_parity`, `access_list`, `authorization_list`, `r`, `s`, `v`, ... |

The unified model's outer SELECT references columns not present in the per-chain Gold 24-column schema — including the now-removed `l1_fee`. The `build_evm_union_all_sql` macro does `SELECT *` from Gold, which produces 24 columns, but the unified model expects ~36+. **This would fail at compile time.**

This mismatch is tracked for resolution in a subsequent PR. The unified model must be aligned to:
- Drop `l1_fee` from its SELECT (no longer in Gold)
- Add `additional_chain_metadata` VARIANT passthrough (now in Gold)
- Reconcile the wider schema expectations with Gold's 24-column output

---

## Implementation Status

### DONE: Gold transactions — `additional_chain_metadata` passthrough (all 28 chains)

**Implemented 2026-02-19.** All per-chain Gold transaction models updated (originally 22, now 28 with new chain additions):

```sql
-- Before (destructive extraction):
-- Selectively unpacked from additional_chain_metadata (NULL for L1 chains)
additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee,

-- After (VARIANT passthrough):
-- Chain-specific metadata VARIANT (l1_settlement_data, chain_specific_fees, blobs — unpacked by analytics layer)
additional_chain_metadata,
```

| What changed | Details |
|-------------|---------|
| `l1_fee` column removed | No longer promoted to top-level. Accessible via `additional_chain_metadata:l1_settlement_data:l1_fee::float` where it exists. |
| `additional_chain_metadata` added | Full VARIANT passthrough, matching Gold blocks. Preserves all chain-specific data for downstream. |
| Column count | 24 → 24 (swapped one column for another) |
| Header comment | Updated to `-- Passes through additional_chain_metadata VARIANT for downstream analytics` |
| Models changed | All 28: abstract, arbitrum, avalanche, base, berachain, bsc, celo, codex, ethereum, gnosis, hyperevm, ink, kaia, linea, monad, optimism, plasma, plume, polygon, sei, soneium, sonic, story, tempo, tron, unichain, worldchain, zksync |

### TODO: Unified `fact_evm_transactions` — schema alignment

The unified model must be updated in a subsequent PR to:
- Drop `l1_fee` from its SELECT (no longer in Gold)
- Add `additional_chain_metadata` VARIANT passthrough (now in Gold)
- Reconcile the wider schema expectations (~36 cols) with Gold's 24-column output

### TODO: Analytics layer — config-driven fee macros

New macros using `consensus_mechanism` from chain seed to generate chain-appropriate fee expressions (see proposed architecture above). These macros handle Tier 1-2 calculations. Tier 3-4 remain as chain-specific analytics models.

---

## Decision Framework for Future Chains

When onboarding a new chain, the Gold transaction model should:

1. **Always pass through `additional_chain_metadata`** from Bronze as a full VARIANT.
2. **Never promote chain-specific fields** to top-level Gold columns. Chain-specific data lives in the VARIANT.
3. **Document the fee model** in the Bronze model comments: does `tx_fee` include L1 cost? Is `l1_fee` a separate receipt field?
4. **Add the chain's `consensus_mechanism`** to the chain seed so fee macros can generate correct expressions.

```
Bronze packs additional_chain_metadata with chain-specific domains
  └→ Gold passes through as full VARIANT (no selective extraction)
       └→ Unified table carries VARIANT through
            └→ Analytics macros unpack per chain type using consensus_mechanism config
```

**Key principle:** Gold is a clean projection of source data. Chain-specific fee logic lives in the analytics layer, not in promoted columns that pretend to be universal.
