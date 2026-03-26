# Token Transfers Pipeline: Incremental Processing Analysis

**Date:** 2026-02-02
**Author:** Claude Code
**Status:** **LARGELY OBSOLETE** -- The 3-tier pipeline has been consolidated and the filtering gaps described here have been fixed. See notes below.

**Target Audience:** Junior engineers who will implement changes. This document explains concepts in detail with concrete examples.

---

> **IMPORTANT UPDATE (2026-03):** The architecture described in this document has changed significantly:
>
> 1. **Pipeline consolidation:** The three-model pipeline (`fact_evm_standardized_token_transfers` / `fact_evm_classified_token_transfers` / `fact_evm_enriched_token_transfers`) has been **replaced by a single model**: `fact_evm_token_transfers.sql`. Dimensional enrichment (classification, labels) is pushed to views (`vw_evm_token_transfers_enriched`, `vw_evm_token_transfers_labeled`, `vw_evm_token_transfers_asof`).
>
> 2. **New chain detection:** `fact_evm_token_transfers` now calls `build_chain_contract_date_cte_filter()` with `detect_new_chains=true`, which performs compile-time target inspection and automatically triggers full historical loads for new chains.
>
> 3. **New event detection:** The model uses `gold_events_metadata` with `effective_start_ts` and `int_metadata_recency` watermarks to detect new token transfer event types at compile time, similar to `fact_evm_decoded_events`.
>
> 4. **Incremental strategy:** Uses `delete+insert` (not merge) with `unique_key=["artemis_chain_id", "block_date"]`.
>
> 5. **Force variables:** Uses `fully_backfill_chains`, `fully_backfill_events`, and `fully_backfill_contracts` (not the old `force_full_chains`/`force_full_events`/`force_full_tokens` names used in this document's original recommendations).
>
> The analysis below is preserved for historical context but the gaps it identifies have been addressed.

---

## Table of Contents

1. [Executive Summary](#executive-summary)
2. [Background: Why This Matters](#background-why-this-matters)
3. [System Architecture Overview](#system-architecture-overview)
4. [Current State Analysis](#current-state-analysis)
5. [Scenario Analysis](#scenario-analysis)
6. [Gap Analysis: Token Transfers vs Decoded Events](#gap-analysis-token-transfers-vs-decoded-events)
7. [Risk Assessment](#risk-assessment)
8. [Recommendations](#recommendations)
9. [Appendix: Code References](#appendix-code-references)

---

## Executive Summary

### ~~The Problem~~ (RESOLVED)

~~The token transfers pipeline (`standardized` → `classified` → `enriched`) uses **simple lookback filtering** that only processes recent data (default: 3 days).~~ The pipeline has been consolidated into a single `fact_evm_token_transfers` model that uses `build_chain_contract_date_cte_filter()` with compile-time new chain/event detection, matching the pattern of `fact_evm_decoded_events`.

### Key Findings (as of original analysis -- now outdated)

| Component | New Chain Handling | New Event Handling | Dimension Update Handling |
|-----------|-------------------|-------------------|--------------------------|
| `fact_evm_decoded_events` | ✅ Full historical load | ✅ Full historical load | ✅ Hash-based detection |
| `fact_evm_token_transfers` (consolidated) | ✅ Full historical load | ✅ Metadata recency detection | ✅ Pushed to views |

### ~~Recommendation~~ (IMPLEMENTED)

Registry-based runtime filter adaptation has been implemented for the consolidated token transfers model.

---

## Background: Why This Matters

### What is "Runtime Filter Adaptation"?

Runtime filter adaptation is a technique where the WHERE clause of a query **adapts at runtime** based on the current state of the data. Instead of always filtering to "last 3 days", the query checks:

1. **Is this a new chain?** → If yes, load ALL historical data for this chain
2. **Is this a new event type?** → If yes, load ALL historical data for this event
3. **Is this existing data?** → If yes, only load the lookback window (last 3 days)

This prevents the "new chain gap" problem where new blockchain data is only partially loaded.

### The "New Chain Gap" Problem

**Example Scenario:**

1. On February 1st, we add support for a new blockchain called "NewChain"
2. NewChain has 2 years of historical Transfer events in the source data
3. `fact_evm_decoded_events` correctly loads ALL 2 years of data (runtime filter adaptation detects "NEW_CHAIN")
4. `fact_evm_standardized_token_transfers` runs with `lookback_days=3`
5. Only the last 3 days of NewChain transfers are processed
6. **Result:** 2 years - 3 days of historical transfers are missing

This is the gap we need to close.

---

## System Architecture Overview

### Data Flow Diagram

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              SOURCE DATA                                     │
│                    (fact_evm_events - raw blockchain logs)                   │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                         fact_evm_decoded_events                              │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │ RUNTIME FILTER ADAPTATION:                                           │    │
│  │  - Checks int_evm_chain_event_registry                              │    │
│  │  - NEW_CHAIN → Full historical load                                  │    │
│  │  - NEW_EVENT → Full historical load                                  │    │
│  │  - EXISTING → Lookback window only                                   │    │
│  │  - Post-hook updates registry after run                              │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                              │
│  Output includes: is_token_transfer flag (true for Transfer/Issue/Redeem)   │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      │ is_token_transfer = true
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│               fact_evm_standardized_token_transfers (TIER 1)                 │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │ CURRENT FILTERING:                                                   │    │
│  │  - Simple lookback: block_date >= sysdate() - 3 days                │    │
│  │  - NO runtime filter adaptation                                      │    │
│  │  - NO registry check                                                 │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                              │
│  Responsibility: Standardize Transfer/Issue/Redeem events                    │
│  Output: from_address, to_address, amount_raw, is_mint, is_burn             │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                fact_evm_classified_token_transfers (TIER 2)                  │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │ CURRENT FILTERING:                                                   │    │
│  │  - Simple lookback: block_date >= sysdate() - 3 days                │    │
│  │  - NO runtime filter adaptation                                      │    │
│  │  - Joins to gold_protocol_contracts (but only for lookback window)  │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                              │
│  Responsibility: Classify addresses (treasury, bridge, etc.)                 │
│  Joins: gold_protocol_contracts dimension                                    │
│  Output: from_address_type, to_address_type, transfer_classification        │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│                  fact_evm_enriched_token_transfers (TIER 3)                  │
│  ┌─────────────────────────────────────────────────────────────────────┐    │
│  │ CURRENT FILTERING:                                                   │    │
│  │  - Simple lookback: block_date >= sysdate() - 3 days                │    │
│  │  - NO runtime filter adaptation                                      │    │
│  │  - Joins to daily_token_prices_by_chain (but only for lookback)     │    │
│  └─────────────────────────────────────────────────────────────────────┘    │
│                                                                              │
│  Responsibility: Add pricing (amount_usd, price_usd)                         │
│  Joins: daily_token_prices_by_chain, gold_chains_metadata                   │
│  Output: amount_native, amount_usd, price_usd, token_symbol                 │
└─────────────────────────────────────────────────────────────────────────────┘
                                      │
                                      ▼
                        [Downstream consumers...]
```

### Key Observation

Notice the asymmetry:
- **decoded_events** has sophisticated runtime filter adaptation with a registry
- **token transfers pipeline** has simple lookback filtering with no adaptation

This means decoded_events "does the right thing" for new chains/events, but that data doesn't flow through to the token transfers models.

---

## Current State Analysis

### Tier 1: fact_evm_standardized_token_transfers

**Location:** `models/core/evm/fact_evm_standardized_token_transfers.sql`

**Filtering Logic (lines 101-104):**
```sql
from {{ ref("fact_evm_decoded_events") }} de
where de.is_token_transfer = true
    and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
```

**What `build_date_cte_filter` does:**
```sql
-- When lookback_days = 3:
block_date >= dateadd(day, -3, sysdate()::date)

-- When lookback_days = none (full refresh):
1=1
```

**Gap:** There is no check for "is this a new chain?" or "is this a new event type?". The filter is purely date-based.

**Hash Strategy (lines 146-154):**
```sql
md5(concat_ws('|',
    upstream_source_row_hash,  -- From decoded_events
    lower(from_address_raw),
    lower(to_address_raw),
    coalesce(amount_raw::varchar, ''),
    coalesce(event_name, ''),
    ...
)) as source_row_hash
```

The hash correctly propagates changes from upstream, but if upstream data isn't selected (due to lookback filter), the hash doesn't help.

---

### Tier 2: fact_evm_classified_token_transfers

**Location:** `models/core/evm/fact_evm_classified_token_transfers.sql`

**Filtering Logic (lines 54-56):**
```sql
select * from {{ ref("fact_evm_standardized_token_transfers") }} st
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
```

**Same gap:** Simple lookback filter, no runtime adaptation.

**Dimension Join (lines 72-76):**
```sql
left join {{ ref("gold_protocol_contracts") }} pc_from
    on lower(st.from_address) = lower(pc_from.contract_address)
    and st.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
```

**Dimension Update Gap:** If `gold_protocol_contracts` is updated with a new bridge address, only transfers within the lookback window get reclassified. Historical transfers to/from that bridge remain unclassified.

---

### Tier 3: fact_evm_enriched_token_transfers

**Location:** `models/core/evm/fact_evm_enriched_token_transfers.sql`

**Filtering Logic (lines 51-53):**
```sql
select * from {{ ref("fact_evm_classified_token_transfers") }} ct
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
```

**Same gap:** Simple lookback filter, no runtime adaptation.

**Pricing Join (lines 153-157):**
```sql
left join prices p
    on ct.block_date = p.date
    and lower(ct.contract_address) = lower(p.contract_address)
    and ct.artemis_chain_id = p.artemis_chain_id
```

**Pricing Backfill Gap:** If historical pricing data is added or corrected, only the lookback window gets repriced. Historical transfers remain with old/missing prices.

---

## Scenario Analysis

### Scenario 1: New Chain Added

**Setup:**
- NewChain has 2 years of historical data
- We add NewChain to the pipeline on February 1st, 2026
- `lookback_days = 3`

**What happens:**

| Model | Behavior | Result |
|-------|----------|--------|
| `fact_evm_decoded_events` | Registry shows NewChain is NEW_CHAIN | ✅ Full 2 years loaded |
| `fact_evm_standardized_token_transfers` | Filter: `block_date >= 2026-01-29` | ❌ Only 3 days loaded |
| `fact_evm_classified_token_transfers` | Filter: `block_date >= 2026-01-29` | ❌ Only 3 days loaded |
| `fact_evm_enriched_token_transfers` | Filter: `block_date >= 2026-01-29` | ❌ Only 3 days loaded |

**Data Gap:** 2 years - 3 days of historical transfers missing from token transfers tables.

**Manual Fix Required:**
```bash
# Must run with full refresh or extended lookback
dbt run --select fact_evm_standardized_token_transfers \
        --vars '{"lookback_days": 730}'  # 2 years
# Then cascade to downstream models
```

---

### Scenario 2: New Event Type Added (e.g., USDT Issue/Redeem)

**Setup:**
- USDT uses non-standard `Issue` and `Redeem` events instead of `Transfer` for mints/burns
- These events are added to `gold_events_metadata` on February 1st, 2026
- Historical Issue/Redeem events exist going back to 2019

**What happens:**

| Model | Behavior | Result |
|-------|----------|--------|
| `fact_evm_decoded_events` | Registry shows Issue/Redeem as NEW_EVENT | ✅ Full history loaded |
| `fact_evm_standardized_token_transfers` | `is_token_transfer` now includes Issue/Redeem | ⚠️ See below |
| downstream | Filter: `block_date >= sysdate() - 3` | ❌ Only 3 days loaded |

**Important Detail:** The `is_token_transfer` flag is computed in `decoded_events`:
```sql
(
    (event_name = 'Transfer' and data != '0x')
    or event_name in ('Issue', 'Redeem')
) as is_token_transfer
```

Even though `decoded_events` has the full historical Issue/Redeem data with `is_token_transfer = true`, the token transfers pipeline only reads the lookback window.

**Data Gap:** Years of historical USDT mint/burn events missing from token transfers.

---

### Scenario 3: New Protocol Contract Added (Bridge/Treasury)

**Setup:**
- A new bridge contract is added to `gold_protocol_contracts` on February 1st
- This bridge has been receiving tokens for 6 months
- `lookback_days = 3`

**What happens:**

| Model | Behavior | Result |
|-------|----------|--------|
| `fact_evm_standardized_token_transfers` | No dimension dependency | N/A |
| `fact_evm_classified_token_transfers` | Joins to protocol_contracts | ⚠️ See below |

**Detailed behavior:**
- Transfers within the last 3 days to/from this bridge → correctly classified as `bridge_inflow`/`bridge_outflow`
- Transfers older than 3 days → remain classified as `transfer` (not reclassified)

**Data Gap:** 6 months - 3 days of bridge transfers have wrong classification.

**Why this matters:** Supply metrics (circulating vs total) will be incorrect because historical bridge deposits/withdrawals aren't recognized.

---

### Scenario 4: Pricing Data Backfilled

**Setup:**
- A token had missing price data for January 2026
- Pricing team backfills the data on February 1st
- `lookback_days = 3`

**What happens:**

| Model | Behavior | Result |
|-------|----------|--------|
| `fact_evm_enriched_token_transfers` | Joins to pricing | ⚠️ See below |

**Detailed behavior:**
- Transfers within the last 3 days → get correct pricing
- Transfers from January 2026 → remain with `amount_usd = 0` or old incorrect prices

**Data Gap:** January transfers have incorrect/missing USD values.

---

### Scenario 5: Upstream Hash Changes (Dimension Update in decoded_events)

**Setup:**
- `gold_events_metadata` is updated with corrected ABI for an event
- This changes the `event_info` field in `decoded_events`
- The hash changes: `source_row_hash` in decoded_events is different

**What happens:**

| Model | Behavior | Result |
|-------|----------|--------|
| `fact_evm_decoded_events` | Lookback window reprocessed with new ABI | ✅ Recent data correct |
| `fact_evm_standardized_token_transfers` | Hash check detects change | ✅ Recent data reprocessed |
| downstream | Hash propagates | ✅ Recent data cascades |

**This scenario works correctly** because:
1. The lookback filter passes the recent data
2. Hash comparison detects the change
3. MERGE updates the rows

**But historical data outside lookback remains with old ABI.**

---

### Scenario 6: Full Refresh of decoded_events

**Setup:**
- `decoded_events` is run with `--full-refresh`
- All historical data is reprocessed with current dimension/UDF

**What happens:**

| Model | Behavior | Result |
|-------|----------|--------|
| `fact_evm_decoded_events` | Full refresh | ✅ All data reprocessed |
| `fact_evm_standardized_token_transfers` | Still uses lookback filter | ❌ Only 3 days |

**Gap:** Full refresh of upstream doesn't cascade to full refresh of downstream (unless explicitly requested).

---

## Gap Analysis: Token Transfers vs Decoded Events

### Feature Comparison

| Feature | decoded_events | standardized_token_transfers |
|---------|---------------|------------------------------|
| Lookback filtering | ✅ Yes | ✅ Yes |
| New chain detection | ✅ Registry-based | ❌ None |
| New event detection | ✅ Registry-based | ❌ None |
| Force full chain var | ✅ `fully_backfill_chains` | ❌ None |
| Force full event var | ✅ `fully_backfill_events` | ❌ None |
| Post-hook registry update | ✅ Yes | ❌ None |
| Hash-based change detection | ✅ Yes | ✅ Yes |

### Why decoded_events Has This and Token Transfers Doesn't

**Historical context:**
- `decoded_events` was enhanced to solve the "rare event time-bomb" problem (see `scenario_analysis_runtime_filter_adaptation.md`)
- Token transfers was not updated at the same time
- The pipeline assumes upstream handles all "new data" scenarios

**The assumption that broke:**
> "If decoded_events loads historical data, downstream will process it"

This is FALSE because downstream uses its own lookback filter that ignores what upstream loaded.

---

## Risk Assessment

### Risk Matrix

| Scenario | Likelihood | Impact | Current Mitigation |
|----------|------------|--------|-------------------|
| New chain added | Medium (quarterly) | High (years of missing data) | Manual full refresh |
| New event type added | Low (rare) | High (years of missing data) | Manual full refresh |
| Protocol contract updated | Medium (monthly) | Medium (misclassified transfers) | Extended lookback |
| Pricing backfill | Medium (monthly) | Low (incorrect USD values) | Extended lookback |
| Full refresh cascade failure | Low (rare) | High (inconsistent state) | Manual coordination |

### Business Impact

**Missing historical transfers affects:**
1. **Token supply metrics** - Mint/burn counts incorrect
2. **Bridge flow analytics** - Bridge utilization understated
3. **Treasury tracking** - Reserve movements missed
4. **Historical reporting** - Past reports are incomplete

---

## Recommendations

### Recommendation 1: Implement Runtime Filter Adaptation (HIGH PRIORITY)

**Goal:** Make token transfers pipeline detect new chains/events and trigger full historical loads, just like decoded_events.

**Approach A: Chain-Level Registry (Simpler)**

Create a registry that tracks which chains have been processed through the token transfers pipeline:

```sql
-- New model: int_evm_token_transfer_chain_registry
-- Tracks which artemis_chain_ids have been processed

SELECT DISTINCT artemis_chain_id, MAX(processed_at) as last_processed_at
FROM CORE.EVM.standardized_token_transfers
GROUP BY 1
```

**In standardized_token_transfers, add:**
```sql
-- Check if chain is new
LEFT JOIN int_evm_token_transfer_chain_registry cr
    ON de.artemis_chain_id = cr.artemis_chain_id

WHERE
    -- New chains: full historical load
    cr.artemis_chain_id IS NULL
    -- Existing chains: lookback only
    OR block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
```

**Approach B: Leverage Upstream Registry (More Elegant)**

Since `decoded_events` already maintains `int_evm_chain_event_registry`, we could:
1. Add a `transfer_pipeline_processed_at` column to the registry
2. Use the registry to detect new chains for token transfers
3. Post-hook on token transfers updates this column

**Trade-offs:**

| Approach | Pros | Cons |
|----------|------|------|
| A: Separate registry | Simple, independent | Duplicate data structure |
| B: Shared registry | Single source of truth | Couples token transfers to decoded_events registry |

**Recommendation:** Start with Approach A for simplicity. Can consolidate later.

---

### Recommendation 2: Add Force Variables (MEDIUM PRIORITY)

**Goal:** Allow operators to force full historical processing without full refresh.

**Implementation:**
```sql
-- In dbt_project.yml or at runtime
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_contracts = var('fully_backfill_contracts', []) %}  -- New: force by contract_address

-- In WHERE clause
WHERE
    block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% if fully_backfill_chains|length > 0 %}
    OR artemis_chain_id IN ({{ fully_backfill_chains | join(', ') }})
    {% endif %}
    {% if fully_backfill_contracts|length > 0 %}
    OR contract_address IN ({{ fully_backfill_contracts | join(', ') }})
    {% endif %}
```

**Usage:**
```bash
# Force full reprocess for specific chain
dbt run --select fact_evm_standardized_token_transfers \
        --vars '{"fully_backfill_chains": ["newchain"]}'

# Force full reprocess for specific token
dbt run --select fact_evm_standardized_token_transfers \
        --vars '{"fully_backfill_contracts": ["0x123..."]}'
```

---

### Recommendation 3: Add Dimension Update Detection (LOWER PRIORITY)

**Goal:** Automatically reprocess when dimension tables (protocol_contracts, pricing) have updates that affect historical data.

**Challenge:** This is complex because:
1. Dimension updates don't have a clear "affected date range"
2. Reprocessing all historical data for any dimension change is expensive
3. Need to track which dimension version was used for each row

**Possible Implementation:**
1. Add `dimension_version_hash` column to classified/enriched tables
2. Compute hash of relevant dimension rows at query time
3. Compare to stored hash to detect changes

**Trade-off:** Adds complexity and may trigger unnecessary reprocessing. Consider this a Phase 2 enhancement.

---

### Recommendation 4: Document Manual Procedures (IMMEDIATE)

Until automated solutions are implemented, document the manual procedures:

**For new chains:**
```bash
# 1. After adding new chain, get the lookback needed
# (check how far back decoded_events loaded)

# 2. Run standardized with extended lookback
dbt run --select fact_evm_standardized_token_transfers \
        --vars '{"lookback_days": 730}'  # Adjust based on chain history

# 3. Cascade to downstream
dbt run --select fact_evm_classified_token_transfers \
        --vars '{"lookback_days": 730}'
dbt run --select fact_evm_enriched_token_transfers \
        --vars '{"lookback_days": 730}'
```

**For protocol contract updates:**
```bash
# If a bridge was added that's been active for 6 months:
dbt run --select fact_evm_classified_token_transfers \
        --vars '{"lookback_days": 180}'
```

---

### Recommendation 5: Consider Pipeline Consolidation (STRATEGIC)

**Current state:** Three separate models that each apply the same lookback filter independently.

**Question to consider:** Could these be consolidated into fewer models?

**Arguments for consolidation:**
- Single point of filtering logic
- Easier to implement runtime filter adaptation once
- Less complex DAG

**Arguments against consolidation:**
- Violates separation of concerns (standardization vs classification vs pricing)
- Harder to test individual components
- Mixed change frequencies (pricing changes daily, classification rarely)

**Recommendation:** Keep the 3-tier architecture but ensure filtering logic is consistent. Consider creating a shared macro for the filter.

---

## Appendix: Code References

### Key Files (Updated)

| File | Purpose | Notes |
|------|---------|-------|
| `models/core/evm/fact_evm_token_transfers.sql` | **Consolidated** token transfers (extraction + pricing) | Replaces standardized/classified/enriched |
| `models/core/evm/vw_evm_token_transfers_enriched.sql` | View: events_metadata + protocol_contracts enrichment | Dimensional enrichment pushed to view |
| `models/core/evm/vw_evm_token_transfers_labeled.sql` | View: address label enrichment | Scaffolded, dim not yet built |
| `models/core/evm/vw_evm_token_transfers_asof.sql` | View: SCD2 temporal labels | Point-in-time enrichment |
| `models/core/evm/fact_evm_decoded_events.sql` | Upstream (compile-time + model-level detection) | Uses `gold_events_metadata` + `int_metadata_recency` |
| `macros/incremental/build_chain_contract_date_cte_filter.sql` | Token transfers CTE filter | Extended version with `fully_backfill_contracts` |
| `macros/incremental/build_chain_event_date_cte_filter.sql` | Decoded events CTE filter with `detect_new_chains`/`detect_new_events` | Compile-time detection |
| `models/registries/int_metadata_recency.sql` | Generalized metadata recency registry | Replaced `int_evm_chain_event_registry` |
| `macros/registries/update_metadata_recency.sql` | Post-hook for metadata recency | Replaced `update_evm_chain_event_registry` |

### Files That No Longer Exist

| Old File | Replaced By |
|----------|-------------|
| `fact_evm_standardized_token_transfers.sql` | `fact_evm_token_transfers.sql` |
| `fact_evm_classified_token_transfers.sql` | `vw_evm_token_transfers_enriched.sql` (view) |
| `fact_evm_enriched_token_transfers.sql` | `fact_evm_token_transfers.sql` (pricing) + `vw_evm_token_transfers_enriched.sql` (classification) |
| `int_evm_chain_event_registry.sql` | `int_metadata_recency.sql` |
| `update_evm_chain_event_registry.sql` | `update_metadata_recency.sql` |

### Existing Patterns to Reuse

**From decoded_events - Registry check pattern:**
```sql
existing_chains as (
    select distinct artemis_chain_id
    from {{ ref('int_evm_chain_event_registry') }}
),

-- In main query:
left join existing_chains ec
    on e.artemis_chain_id = ec.artemis_chain_id

-- In WHERE:
where ec.artemis_chain_id is null  -- New chain: full load
   or block_date >= dateadd(...)   -- Existing: lookback
```

**From decoded_events - Force variables pattern:**
```sql
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}

-- In WHERE:
{% if fully_backfill_chains|length > 0 %}
OR chain IN ({{ "'" ~ (fully_backfill_chains | join("', '")) ~ "'" }})
{% endif %}
```

### Related Documentation

- `documentation/analyses/decoded_events/scenario_analysis_runtime_filter_adaptation.md` - Detailed scenarios for decoded_events
- `documentation/archive/analyses/transfers/EVM_TRANSFER_PIPELINE_ARCHITECTURE_ANALYSIS.md` - Overall pipeline architecture (archived)
- `documentation/analyses/future_incremental_enhancement_ideas.md` - Late-arriving data handling

---

## Summary Checklist for Implementation Team

Before implementing changes, verify understanding of:

- [ ] What `build_date_cte_filter` does and why it's insufficient
- [ ] How `decoded_events` uses registry-based runtime filter adaptation
- [ ] The difference between NEW_CHAIN and EXISTING classification
- [ ] How hash propagation works through the pipeline
- [ ] The impact of dimension updates on historical data

When implementing:

- [ ] Start with Recommendation 1A (separate registry) for simplicity
- [ ] Add Recommendation 2 (force variables) for operational flexibility
- [ ] Document manual procedures (Recommendation 4) immediately
- [ ] Test with a real new chain scenario before deploying

Questions? Refer to the scenario analysis or reach out to the data platform team.
