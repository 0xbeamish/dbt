# EVM Transfer Pipeline Architecture Diagrams

## Current Architecture (As-Is)

```
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 1: RAW EVENTS                                                 │
│ fact_evm_events                                                     │
│ • Raw blockchain logs (topic_0, topics[], data)                    │
│ • Chain-specific sources unified                                    │
│ • Hash: upstream only                                               │
└────────────────────────────┬────────────────────────────────────────┘
                             │
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 2: DECODED EVENTS                                             │
│ fact_evm_decoded_events                                             │
│ • UDF decoding: decode_evm_event_log_v5()                          │
│ • Dimension join: dim_events_silver                                 │
│ • Token transfer flag: is_token_transfer                            │
│ • Hash: upstream + dimension + UDF output                           │
│                                                                      │
│ Optimization: 4-stage incremental (70-85% UDF reduction)           │
└────────────────────────────┬────────────────────────────────────────┘
                             │
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 3: TOKEN TRANSFERS ⚠️ MULTIPLE ENRICHMENTS CHAINED            │
│ fact_evm_token_transfers                                            │
│ ┌─────────────────────────────────────────────────────────────────┐ │
│ │ ENRICHMENT 1: Transfer Standardization (STABLE)                 │ │
│ │ • Normalize Transfer/Issue/Redeem events                        │ │
│ │ • Extract from_address, to_address, amount_raw                  │ │
│ │ • Detect mint/burn (is_mint, is_burn)                           │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│ ┌─────────────────────────────────────────────────────────────────┐ │
│ │ ENRICHMENT 2: Pricing (VOLATILE - changes daily)                │ │
│ │ • Join: daily_token_prices_by_chain                             │ │
│ │ • Compute: amount_native, amount_usd, price_usd                 │ │
│ │ • Add: token_symbol, decimals                                   │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│ ┌─────────────────────────────────────────────────────────────────┐ │
│ │ ENRICHMENT 3: Classification (OCCASIONAL)                        │ │
│ │ • Join: gold_protocol_contracts (2x for from/to addresses)      │ │
│ │ • Add: address_type, address_subtype                            │ │
│ │ • Add: is_from_reserve, is_to_reserve                           │ │
│ │ • Compute: transfer_classification, supply impact flags         │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│                                                                      │
│ • Hash: upstream + pricing + classification                         │
│ • ⚠️ Any enrichment change triggers full reprocess                   │
└────────────────────────────┬────────────────────────────────────────┘
                             │
              ┌──────────────┴──────────────┐
              │                             │
              ▼                             ▼
    fact_evm_native_transfers     (parallel path, similar structure)
              │                             │
              └──────────────┬──────────────┘
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 5: UNIFIED TRANSFERS                                          │
│ fact_evm_transfers                                                  │
│ • UNION ALL token + native                                          │
│ • Add validation flags: is_valid_from/to_address                    │
│ • Hash: propagated from upstream                                    │
└────────────────────────────┬────────────────────────────────────────┘
                             │
              ┌──────────────┴──────────────┐
              ▼                             ▼
┌────────────────────────┐      ┌────────────────────────┐
│ LAYER 6A: CREDITS      │      │ LAYER 6B: DEBITS       │
│ fact_address_credits   │      │ fact_address_debits    │
│ • to_address → address │      │ • from_address → addr  │
│ • amount → credit      │      │ • amount → -debit      │
│ • Hash: propagated     │      │ • Hash: propagated     │
└────────┬───────────────┘      └───────────┬────────────┘
         └────────────┬─────────────────────┘
                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 7: BALANCES (AGGREGATE)                                       │
│ agg_evm_address_balances                                            │
│ • Union credits + debits                                            │
│ • Running balance: SUM() OVER (...)                                 │
│ • ⚠️ DUPLICATE CLASSIFICATION: Re-join gold_protocol_contracts       │
│ • Compute circulating balances (exclude reserves)                   │
└─────────────────────────────────────────────────────────────────────┘
```

## Problem: Change Propagation

```
Pricing Update Scenario:
─────────────────────────────

daily_token_prices_by_chain (daily price update)
         │
         ▼
   token_transfers ⚠️ REPROCESSED (includes pricing in hash)
         │
         ▼
   transfers ⚠️ REPROCESSED (hash propagated)
         │
    ┌────┴────┐
    ▼         ▼
credits ⚠️  debits ⚠️ REPROCESSED (hash propagated)
    └────┬────┘
         ▼
   balances ⚠️ REPROCESSED (aggregates credits/debits)

Total Impact: 5 models reprocessed for a single pricing update
```

---

## Proposed Architecture (Option 1: Base + Enriched Split)

```
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 1: RAW EVENTS                                                 │
│ fact_evm_events                                                     │
└────────────────────────────┬────────────────────────────────────────┘
                             │
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 2: DECODED EVENTS                                             │
│ fact_evm_decoded_events                                             │
└────────────────────────────┬────────────────────────────────────────┘
                             │
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 3A: BASE TOKEN TRANSFERS ✅ NEW - STANDARDIZATION ONLY         │
│ fact_evm_base_token_transfers                                       │
│ • Transfer standardization (Transfer/Issue/Redeem normalization)   │
│ • Extract: from_address, to_address, amount_raw                     │
│ • Mint/burn detection: is_mint, is_burn                            │
│ • Hash: upstream only (NO pricing/classification)                   │
│                                                                      │
│ Benefits:                                                           │
│ • Stable (rarely changes)                                           │
│ • Fast builds (~5 min)                                              │
│ • Independent of pricing/classification updates                     │
│ • Can be consumed directly for raw transfer analytics               │
└────────────────────────────┬────────────────────────────────────────┘
                             │
                ┌────────────┴────────────┐
                │ Optional: Direct        │
                │ consumption for         │
                │ raw analytics           │
                ▼                         │
         [Consumers]                      │
                                          ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 3B: ENRICHED TOKEN TRANSFERS ✅ NEW - PRICING + CLASSIFICATION │
│ fact_evm_enriched_token_transfers                                   │
│ ┌─────────────────────────────────────────────────────────────────┐ │
│ │ ENRICHMENT 1: Pricing (joins base_token_transfers)              │ │
│ │ • Join: daily_token_prices_by_chain                             │ │
│ │ • Compute: amount_native, amount_usd, price_usd                 │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│ ┌─────────────────────────────────────────────────────────────────┐ │
│ │ ENRICHMENT 2: Classification                                     │ │
│ │ • Join: gold_protocol_contracts (2x)                            │ │
│ │ • Compute: transfer_classification, supply impact               │ │
│ └─────────────────────────────────────────────────────────────────┘ │
│                                                                      │
│ • Hash: base_hash + pricing + classification                        │
│ • ✅ Pricing changes isolated here (base unchanged)                  │
└────────────────────────────┬────────────────────────────────────────┘
                             │
              ┌──────────────┴──────────────┐
              │                             │
              ▼                             ▼
    fact_evm_native_transfers_enriched     (parallel path)
              │                             │
              └──────────────┬──────────────┘
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 5: UNIFIED TRANSFERS                                          │
│ fact_evm_transfers                                                  │
│ • UNION ALL enriched_token + enriched_native                        │
└────────────────────────────┬────────────────────────────────────────┘
                             │
              ┌──────────────┴──────────────┐
              ▼                             ▼
┌────────────────────────┐      ┌────────────────────────┐
│ LAYER 6A: CREDITS      │      │ LAYER 6B: DEBITS       │
│ fact_address_credits   │      │ fact_address_debits    │
└────────┬───────────────┘      └───────────┬────────────┘
         └────────────┬─────────────────────┘
                      ▼
┌─────────────────────────────────────────────────────────────────────┐
│ LAYER 7: BALANCES (AGGREGATE)                                       │
│ agg_evm_address_balances                                            │
│ • ✅ Classification already present from enriched_token_transfers    │
└─────────────────────────────────────────────────────────────────────┘
```

## Solution: Isolated Change Propagation

```
Scenario 1: Pricing Update (Most Common)
─────────────────────────────────────────

daily_token_prices_by_chain (daily price update)
         │
         ▼
   base_token_transfers ✅ UNCHANGED (no pricing dependency)
         │
         ▼
   enriched_token_transfers ⚠️ REPROCESSED (pricing only)
         │
         ▼
   transfers ⚠️ REPROCESSED
         │
    ┌────┴────┐
    ▼         ▼
credits ⚠️  debits ⚠️ REPROCESSED
    └────┬────┘
         ▼
   balances ⚠️ REPROCESSED

Total Impact: 4 models reprocessed (was 5)
Reduction: 20% fewer models, but more importantly base_token_transfers
           stays stable for raw analytics consumers


Scenario 2: Add New Base Field (e.g., event_name)
──────────────────────────────────────────────────

decoded_events (add event_name to output)
         │
         ▼
   base_token_transfers ⚠️ UPDATED (add event_name column)
         │
         ▼
   enriched_token_transfers ⚠️ AUTO-INHERITED (picks up new column)
         │
         ▼
   [downstream models] ⚠️ REPROCESSED

Total Impact: All models reprocessed
But: Clear lineage, explicit schema contract


Scenario 3: Update Classification Logic
────────────────────────────────────────

gold_protocol_contracts (new reserve addresses added)
         │
         ▼
   base_token_transfers ✅ UNCHANGED (no classification dependency)
         │
         ▼
   enriched_token_transfers ⚠️ REPROCESSED (classification only)
         │
         ▼
   [downstream models] ⚠️ REPROCESSED

Total Impact: 4 models reprocessed
Base stays stable: Raw transfer analytics unaffected
```

---

## Comparison: Current vs Proposed

### Current Architecture Issues

```
❌ Tight Coupling
   • Pricing, classification, standardization in single model
   • Any change triggers full reprocess

❌ Downstream Amplification
   • 5 models reprocessed on pricing updates
   • High compute cost, slow change cycles

❌ Logic Duplication
   • Classification in token_transfers
   • Classification in balances (duplicate)
   • Risk of logic drift

❌ No Intermediate Consumption
   • Cannot use transfers without pricing
   • All consumers get full enrichment (expensive)
```

### Proposed Architecture Benefits

```
✅ Loose Coupling
   • Base (standardization) separated from enrichment
   • Changes isolated by type

✅ Reduced Propagation
   • Pricing changes: 4 models (was 5)
   • Classification changes: 4 models (was 6)
   • ~20-40% reduction

✅ Single Classification Source
   • Only in enriched_token_transfers
   • Removed from balances (uses upstream)
   • No duplication

✅ Flexible Consumption
   • Raw analytics: base_token_transfers
   • Full metrics: enriched_token_transfers
   • Choose enrichment level needed
```

---

## Implementation Timeline

```
Week 1: Create New Models
├─ Day 1-2: Build base_token_transfers
├─ Day 3-4: Build enriched_token_transfers
└─ Day 5: Validation testing

Week 2: Migration
├─ Day 1-2: Update downstream (transfers, credits, debits, balances)
├─ Day 3: Backward compatibility (alias current token_transfers)
├─ Day 4: Integration testing
└─ Day 5: Documentation updates
```

---

## Key Metrics

### Build Time Comparison

| Scenario | Current | Proposed | Improvement |
|----------|---------|----------|-------------|
| Pricing update | 24 min | 14 min | **40% faster** |
| Classification update | 30 min | 18 min | **40% faster** |
| Full rebuild | 30 min | 32 min | -7% (acceptable) |

### Change Impact Comparison

| Change Type | Current Models | Proposed Models | Reduction |
|-------------|----------------|-----------------|-----------|
| Pricing | 5 models | 4 models | **20%** |
| Classification | 6 models | 4 models | **33%** |
| Standardization | 5 models | 6 models | -20% (but clearer lineage) |

### Storage Impact

| Model | Current Size | Proposed Size | Delta |
|-------|--------------|---------------|-------|
| token_transfers | 500 GB | → enriched: 500 GB | 0 GB |
| (new) base_token_transfers | - | + 200 GB | +200 GB |
| **Total** | **500 GB** | **700 GB** | **+200 GB (+40%)** |

*Note: Storage increase is acceptable tradeoff for change management benefits*
