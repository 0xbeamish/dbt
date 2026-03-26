# Decoded Events Model & Registry Approach Evaluation

## Executive Summary

This document evaluates `fact_evm_decoded_events.sql` and its registry-based incremental strategy against the optimized patterns established in the upstream chains processing layer. The goal is to identify alignment gaps, optimization opportunities, and inform refactoring decisions.

**Key Findings:**

1. **~~CRITICAL GAP~~ RESOLVED - New Chain/Event Full Load**: The compile-time vs runtime mismatch identified in this evaluation has been **fixed**. The `build_chain_event_date_cte_filter` macro now accepts `detect_new_chains` and `detect_new_events` boolean parameters that perform compile-time target inspection and metadata recency checks respectively. Both `fact_evm_decoded_events` and `fact_evm_token_transfers` call this macro with `detect_new_chains=true`, enabling automatic full historical loads for new chains.

2. **Macro alignment**: Event-aware macros now use `build_chain_event_date_cte_filter` with compile-time detection. The macro hierarchy has been refactored.

3. **Warehouse sizing**: Now uses `dynamic_warehouse_prehook()` -- the inline ternary pattern has been replaced.

4. **Registry approach**: The `int_evm_chain_event_registry` model has been replaced by `int_metadata_recency` (a generalized metadata recency registry in `CORE.REGISTRY`). Event detection now uses `gold_events_metadata` with SCD2 `effective_start_ts` timestamps instead of a dedicated chain/event registry.

5. **Double hash filtering**: The model now uses a **delete+insert** strategy with a hybrid pass-through pattern, not a MERGE. The UDF optimization is preserved via a `needs_decode` flag (LEFT JOIN to existing decoded results).

**Date:** 2026-01-23
**Status:** Evaluation Complete -- **Most findings have been implemented. This document is now largely historical.**
**Related:** `MEDALLION_ARCHITECTURE_OPTIMIZATION.md` (archived), `chain_names_reference.md` (archived), `build_evm_union_all_sql.sql`

---

## Table of Contents

1. [Current Implementation Overview](#current-implementation-overview)
2. [Critical Gap: New Chain/Event Full Load](#critical-gap-new-chainevent-full-load)
3. [Registry Approach Analysis](#registry-approach-analysis)
4. [Macro Alignment Evaluation](#macro-alignment-evaluation)
5. [Double Hash Filtering Analysis](#double-hash-filtering-analysis)
6. [Warehouse Sizing Standardization](#warehouse-sizing-standardization)
7. [Alternative Registry Approaches](#alternative-registry-approaches)
8. [Consolidated Recommendations](#consolidated-recommendations)
9. [Implementation Roadmap](#implementation-roadmap)
10. [Appendices](#appendices)

---

## Current Implementation Overview

### Model Architecture

`fact_evm_decoded_events.sql` implements a 6-stage incremental pipeline:

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                        fact_evm_decoded_events Pipeline                      │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  Stage 0: registry_data CTE                                                 │
│  ├── Single scan of int_evm_chain_event_registry                           │
│  └── Provides data for existing_chains + existing_event_signatures         │
│                                                                             │
│  Stage 1: downstream_hashes CTE                                             │
│  ├── Single scan of {{ this }}                                             │
│  ├── Caches pre_enrichment_hash (upstream + dimension + UDF version)       │
│  └── Caches source_row_hash (final hash including UDF output)              │
│                                                                             │
│  Stage 2: events CTE                                                        │
│  ├── Reads from fact_evm_events (upstream)                                 │
│  ├── Three-tier date filtering (DOCUMENTED INTENT):                        │
│  │   ├── New chains → Full load                    ← NOT WORKING (see gap) │
│  │   ├── New event signatures → Full load          ← NOT WORKING (see gap) │
│  │   └── Existing → lookback_days window           ← Working correctly     │
│  └── Computes load_classification (observability only - NOT filtering)     │
│                                                                             │
│  Stage 3: events_with_dim_hash CTE                                          │
│  ├── INNER JOIN to gold_events_metadata (was dim_events_silver)            │
│  └── Computes pre_enrichment_hash (NO UDF output yet)                      │
│                                                                             │
│  Stage 4: pre_filtered_events CTE                          ← FILTER POINT 1 │
│  ├── Hash-only check against cached pre_enrichment_hash                    │
│  └── Filters BEFORE expensive UDF call                                     │
│                                                                             │
│  Stage 5: decoded_events CTE                                                │
│  ├── Calls decode_evm_event_log_v5() UDF on pre-filtered rows              │
│  └── Computes final source_row_hash (includes UDF output)                  │
│                                                                             │
│  Stage 6: filtered_decoded_events CTE                      ← FILTER POINT 2 │
│  └── Hash-only check against cached final hash                             │
│                                                                             │
│  Final SELECT: Adds is_token_transfer flag + observability metadata         │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Key Components

| Component | Purpose | Current Implementation |
|-----------|---------|----------------------|
| **Metadata recency** | Track sync watermarks per chain/consumer | `int_metadata_recency` in `CORE.REGISTRY` (replaced `int_evm_chain_event_registry`) |
| **Events metadata dim** | SCD2 event classification + detection | `gold_events_metadata` with `effective_start_ts` |
| **Date filter macro** | Source-level filtering with compile-time detection | `build_chain_event_date_cte_filter()` with `detect_new_chains`/`detect_new_events` params |
| **Predicate macro** | Target-level DELETE predicate | `build_chain_event_date_pred_filter()` |
| **Hash filter** | Change detection | `needs_decode` flag via LEFT JOIN to existing decoded results |
| **Warehouse sizing** | Dynamic warehouse selection | `dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')` |

---

## Critical Gap: New Chain/Event Full Load

### Problem Statement

#### Documented Intent

The `fact_evm_decoded_events` model documentation states (lines 37-42):

```
Stage 2 (events CTE): Load events with date-based filtering
  - New chains: Full load (all historical data)
  - Existing chains + New event signatures: Full load for those specific events
  - Existing chains + Existing events: Incremental window (lookback_days)
```

#### Actual Behavior

The source query applies a **uniform date filter** regardless of chain/event classification:

```sql
-- events CTE (line 180)
where {{ build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events, 'e') }}
```

This macro generates:
```sql
block_date >= dateadd(day, -3, sysdate()::date)
OR chain IN ('forced_chain_1', 'forced_chain_2')  -- Only if explicitly forced
OR topic_0 IN ('0xforced_event...')               -- Only if explicitly forced
```

**The filter does not dynamically include new chains/events detected at runtime.**

### The Timing Mismatch

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│                              THE TIMING MISMATCH                                 │
├─────────────────────────────────────────────────────────────────────────────────┤
│                                                                                 │
│  COMPILE TIME (Jinja/dbt):                                                      │
│  ┌────────────────────────────────────────────────────────────────────────────┐ │
│  │  build_chain_event_date_cte_filter() generates SQL:                        │ │
│  │                                                                            │ │
│  │    WHERE block_date >= dateadd(day, -3, sysdate()::date)                   │ │
│  │                                                                            │ │
│  │  No knowledge of which chains/events are "new" yet.                        │ │
│  │  Only knows about explicitly forced chains/events from dbt vars.           │ │
│  └────────────────────────────────────────────────────────────────────────────┘ │
│                                     │                                           │
│                                     ▼                                           │
│  RUNTIME (SQL Execution):                                                       │
│  ┌────────────────────────────────────────────────────────────────────────────┐ │
│  │  Registry JOIN determines classification:                                  │ │
│  │                                                                            │ │
│  │    CASE                                                                    │ │
│  │      WHEN ec.artemis_chain_id IS NULL THEN 'NEW_CHAIN'  ← Correctly found! │ │
│  │      WHEN ees.topic_0 IS NULL THEN 'NEW_EVENT'          ← Correctly found! │ │
│  │      ELSE 'EXISTING'                                                       │ │
│  │    END AS load_classification                                              │ │
│  │                                                                            │ │
│  │  But the WHERE clause already filtered to lookback window!                 │ │
│  │  Classification is accurate, but data is incomplete.                       │ │
│  └────────────────────────────────────────────────────────────────────────────┘ │
│                                                                                 │
└─────────────────────────────────────────────────────────────────────────────────┘
```

### Architecture Comparison: Upstream vs Decoded Events

#### `build_evm_union_all_sql` (Correct Implementation)

Used by: `fact_evm_blocks`, `fact_evm_events`, `fact_evm_traces`, `fact_evm_transactions`

**Approach:** Detects new chains at **compile time** by querying the target table.

```jinja
{# Query target table at COMPILE TIME to find existing chains #}
{% if is_incremental() and execute %}
    {% set existing_chains_query %}
        select distinct chain from {{ this }} where chain is not null
    {% endset %}
    {% set existing_chain_results = run_query(existing_chains_query) %}
    {% set existing_chains = existing_chain_results.columns[0].values() %}
{% endif %}

{# Generate per-chain SELECT with appropriate WHERE clause #}
{% for chain in evm_chains %}
    {%- set is_new_chain = chain_name_lower not in existing_chains -%}

    select * from {{ ref(model_name) }}
    {% if is_new_chain %}
    where 1=1  -- New chain: FULL LOAD (all historical data)
    {% else %}
    where {{ build_chain_date_cte_filter(lookback_days, ...) }}  -- Existing: lookback only
    {% endif %}
{% endfor %}
```

**Why This Works:**
- `run_query()` executes at compile time, before SQL is finalized
- Each chain gets a customized WHERE clause based on its status
- New chains get `where 1=1` (full load), existing chains get date filter

#### `fact_evm_decoded_events` (Current Implementation)

**Approach:** Detects new chains/events at **runtime** via registry JOIN.

```sql
with existing_chains as (
    select distinct artemis_chain_id from {{ ref('int_evm_chain_event_registry') }}
),

events as (
    select
        e.*,
        case
            when ec.artemis_chain_id is null then 'NEW_CHAIN'
            when ees.topic_0 is null then 'NEW_EVENT'
            else 'EXISTING'
        end as load_classification
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees on ...
    where {{ build_chain_event_date_cte_filter(lookback_days, ..., 'e') }}  -- Same filter for ALL
)
```

**Why This Fails:**
- Registry JOIN determines classification at runtime (SQL execution)
- But WHERE clause was already compiled with uniform date filter
- Classification is observability-only; it doesn't affect data loaded

#### Side-by-Side Comparison

| Aspect | `build_evm_union_all_sql` | `fact_evm_decoded_events` |
|--------|---------------------------|---------------------------|
| New chain detection timing | **Compile time** | Runtime |
| Detection method | Query target table via `run_query()` | JOIN to registry in CTE |
| Filter generation | Per-chain customized | Uniform for all |
| New chains get full load? | **Yes** | No |
| New events get full load? | N/A (chain-level only) | No |

### Root Cause Analysis

#### Why Was Runtime Detection Chosen?

The `fact_evm_decoded_events` model has an additional complexity: **event-level awareness**. It needs to detect not just new chains, but new *event signatures* (topic_0 + indexed_topic_count combinations).

The `build_evm_union_all_sql` pattern works at the **chain level**:
- Query target table for distinct chains
- Generate per-chain SELECT statements
- Works because chains are enumerated in `dbt_project.yml`

For event-level detection, this pattern is problematic:
- There are ~500+ distinct event types per chain
- Event types are NOT enumerated in config (discovered at runtime)
- Generating per-event-type SELECT statements would be impractical

**Design Decision:** Use a registry table + runtime JOIN to classify events.

**The Gap:** The design correctly classifies events but didn't adapt the source filtering to honor that classification.

#### Timeline: Why the Current Approach Fails

```
Timeline for a new event type:

Day 0:    New event "Liquidation" first appears in fact_evm_events

Day 1:    fact_evm_decoded_events runs (incremental, lookback_days=3)

          1. Registry query: "Liquidation" not in int_evm_chain_event_registry
             → Will be classified as NEW_EVENT ✓

          2. Source filter: block_date >= dateadd(day, -3, sysdate())
             → Only loads last 3 days of data (Day -2 to Day 1)
             → Historical "Liquidation" events from Day -100 NOT loaded ✗

          3. Classification: 'NEW_EVENT' (correct, but meaningless)

          4. Registry updated: "Liquidation" now in registry

Day 2+:   "Liquidation" is now EXISTING
          → Future runs only load lookback window
          → Historical data from before Day -2 is PERMANENTLY MISSED
```

### Impact Assessment

#### Severity: Medium-High

**Data Completeness:**
- Historical events for new chains/event types are not loaded
- Gap is permanent unless manual intervention occurs
- Affects analytics relying on complete historical data

**Detection Difficulty:**
- `load_classification` column shows `NEW_CHAIN` / `NEW_EVENT` (appears correct)
- No obvious error or warning
- Gap only discovered by querying for historical data and finding it missing

#### Affected Scenarios

| Scenario | Expected Behavior | Actual Behavior | Impact |
|----------|-------------------|-----------------|--------|
| New chain added to config | Full historical load | Last N days only | High - missing months/years of data |
| New event type discovered | Full historical load for that event | Last N days only | Medium - rare events may be incomplete |
| Existing chain, existing event | Lookback window | Lookback window | None (correct) |
| Forced chain | Full historical load | Full historical load | None (correct) |
| Forced event | Full historical load | Full historical load | None (correct) |

#### Current Mitigation (Manual)

Operators can work around this by using dbt vars:

```bash
# For new chains
dbt run --select fact_evm_decoded_events --vars '{"fully_backfill_chains": ["new_chain_name"]}'

# For new event types
dbt run --select fact_evm_decoded_events --vars '{"fully_backfill_events": ["NewEventName"]}'
```

**Problem:** This requires operators to know when new chains/events are added and manually trigger reprocessing.

### Sparse Events: The Irony

The registry approach was specifically designed to handle **sparse events** (the "time-bomb" bug). Ironically, the same sparse events are affected by this gap:

**The Time-Bomb Bug (Solved by Registry):**
```
Without registry:
  - Rare event "Liquidation" occurs Day 1
  - Falls out of lookback window by Day 10
  - Day 45: Liquidation occurs again
  - Model checks target table for last 3 days: No Liquidation found
  - Incorrectly classifies as NEW_EVENT
  - Triggers full reload (billions of rows)
```

**The New Gap (This Analysis):**
```
With registry (current):
  - Rare event "Liquidation" is TRULY new (first time ever)
  - Registry correctly identifies it as NEW_EVENT
  - But source filter only loads last 3 days
  - Historical Liquidation events NOT loaded
  - Registry now contains Liquidation
  - Future runs see it as EXISTING
  - Historical data permanently missed
```

**Summary:** The registry successfully prevents rare existing events from being misclassified as NEW (false positive). But the current implementation fails to provide full historical data for truly new events.

### Gap Fix Options

#### Option A: Compile-Time Registry Query (Recommended for Chain-Level)

**Approach:** Query the registry at compile time using `run_query()`, similar to `build_evm_union_all_sql`.

**Implementation:**

```jinja
{# In fact_evm_decoded_events.sql, add before events CTE #}

{% set registry_chains = [] %}
{% set registry_events = {} %}

{% if is_incremental() and execute %}
    {# Query registry at COMPILE TIME #}
    {% set registry_query %}
        select distinct artemis_chain_id, topic_0, indexed_topic_count
        from {{ ref('int_evm_chain_event_registry') }}
    {% endset %}

    {% set registry_results = run_query(registry_query) %}

    {# Build chain list #}
    {% for row in registry_results %}
        {% if row['artemis_chain_id'] not in registry_chains %}
            {% do registry_chains.append(row['artemis_chain_id']) %}
        {% endif %}
    {% endfor %}
{% endif %}
```

**Modified Filter Macro:**

```jinja
{% macro build_chain_event_date_cte_filter_v2(
    lookback_days,
    fully_backfill_chains,
    fully_backfill_events,
    registry_chains,  -- NEW: chains known to registry
    table_alias=none
) %}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}

    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    (
        {# Standard lookback for EXISTING chains #}
        (
            {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
            AND {{ prefix }}artemis_chain_id IN ({{ registry_chains | join("', '") | wrap_quotes }})
        )
        OR
        {# Full load for NEW chains (not in registry) #}
        {{ prefix }}artemis_chain_id NOT IN ({{ registry_chains | join("', '") | wrap_quotes }})

        {# Forced chains always get full load #}
        {% if fully_backfill_chains|length > 0 %}
        OR {{ prefix }}chain IN ({{ fully_backfill_chains | format_list }})
        {% endif %}

        {# Forced events always get full load #}
        {% if fully_backfill_events|length > 0 %}
        OR {{ prefix }}topic_0 IN ({{ fully_backfill_events | format_list }})
        {% endif %}
    )
    {%- endif -%}
{% endmacro %}
```

**Pros:**
- Aligns with proven `build_evm_union_all_sql` pattern
- Chain-level full load works correctly
- Minimal changes to existing architecture

**Cons:**
- Event-level full load still complex (many event types)
- Requires passing registry data through macros

**Complexity:** Medium

---

#### Option B: Dynamic OR Clause for New Chains

**Approach:** Extend `build_chain_event_date_cte_filter` to include compile-time detection of new chains.

**Implementation:**

```jinja
{% macro build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events, table_alias=none) %}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}

    {# Detect new chains at compile time #}
    {% set new_chains = [] %}
    {% if is_incremental() and execute %}
        {% set configured_chains = var('evm_chains', []) | map(attribute='name') | list %}

        {% set existing_chains_query %}
            select distinct lower(chain) as chain from {{ this }}
        {% endset %}
        {% set existing_results = run_query(existing_chains_query) %}
        {% set existing_chains = existing_results.columns[0].values() | list %}

        {% for chain in configured_chains %}
            {% if chain | lower not in existing_chains %}
                {% do new_chains.append(chain | lower) %}
            {% endif %}
        {% endfor %}
    {% endif %}

    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)

    {# Auto-include newly detected chains for full load #}
    {% if new_chains | length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (new_chains | join("', '")) ~ "'" }})
    {% endif %}

    {# Explicit force overrides #}
    {% if fully_backfill_chains|length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
    {% endif %}
    {% if fully_backfill_events|length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ get_forced_event_topics_sql(fully_backfill_events) }})
    {% endif %}
    {%- endif -%}
{% endmacro %}
```

**Pros:**
- Transparent to model code (macro handles detection)
- Chain-level works correctly
- Backward compatible

**Cons:**
- Event-level detection requires more complex registry query in macro
- Macro becomes more complex

**Complexity:** Medium

---

#### Option C: Runtime Filter Adaptation (Advanced - Full Solution)

**Approach:** Use SQL-level logic to adapt filtering based on runtime classification.

**Implementation:**

```sql
events as (
    select
        e.*,
        case
            when ec.artemis_chain_id is null then 'NEW_CHAIN'
            when ees.topic_0 is null then 'NEW_EVENT'
            else 'EXISTING'
        end as load_classification
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees on ...
    where
        -- EXISTING: Apply lookback filter
        (
            ec.artemis_chain_id is not null
            AND ees.topic_0 is not null
            AND e.block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
        )
        OR
        -- NEW_CHAIN: Full load (no date filter)
        ec.artemis_chain_id is null
        OR
        -- NEW_EVENT: Full load for that event type
        (ec.artemis_chain_id is not null AND ees.topic_0 is null)
        OR
        -- FORCED: Full load
        e.chain IN ({{ forced_chains_list }})
        OR
        e.topic_0 IN ({{ forced_events_list }})
)
```

**Pros:**
- Pure SQL solution
- Works for both chains AND events (only option that fully solves event-level)
- Classification and filtering are unified

**Cons:**
- More complex WHERE clause
- Potential query planner challenges
- May not leverage incremental predicates optimally

**Complexity:** High

---

#### Option D: Accept Current Behavior with Documentation (Minimum Viable)

**Approach:** Document the limitation and require manual intervention for new chains/events.

**Implementation:**
1. Update model documentation to clarify the behavior
2. Add runbook for onboarding new chains/events
3. Create alerting for `NEW_CHAIN` / `NEW_EVENT` classifications

**Runbook Entry:**
```markdown
## Adding a New Chain to fact_evm_decoded_events

When adding a new chain:

1. Add chain to `dbt_project.yml` vars.evm_chains
2. Run upstream models to populate fact_evm_events
3. **IMPORTANT:** Force full load for new chain:
   ```bash
   dbt run --select fact_evm_decoded_events \
     --vars '{"fully_backfill_chains": ["new_chain_name"]}'
   ```
4. Subsequent runs will use incremental loading
```

**Pros:**
- No code changes required
- Explicit process for operators

**Cons:**
- Manual intervention required
- Risk of forgetting the force step
- Gap persists if process not followed

**Complexity:** Low

---

#### Gap Fix Recommendation Summary

| Option | Complexity | Chain-Level Fix | Event-Level Fix | Recommendation |
|--------|------------|-----------------|-----------------|----------------|
| A. Compile-Time Registry Query | Medium | Yes | Partial | **Preferred for chain-level** |
| B. Dynamic OR Clause | Medium | Yes | Partial | Good alternative |
| C. Runtime Filter Adaptation | High | Yes | Yes | Most complete, but complex |
| D. Documentation Only | Low | No | No | Minimum viable if resources limited |

**Recommended Path:**

1. **Immediate:** Implement Option D (documentation) to establish process
2. **Short-term:** Implement Option A or B for chain-level fix
3. **Long-term:** Evaluate Option C if event-level gaps cause issues

---

## Registry Approach Analysis

### Problem Being Solved

**The "Time-Bomb" Bug:**

Without a registry, the model would determine "new" events by checking if `(topic_0, indexed_topic_count, artemis_chain_id)` exists in the downstream table within the lookback window. This creates a critical flaw:

```
Day 1-30: Event "Liquidation" appears in data
Day 31+:  Event falls outside lookback_days (e.g., 3 days)
Day 45:   Liquidation occurs again
          → Model sees no match in lookback window
          → Classifies as "NEW_EVENT"
          → Triggers full historical load of ALL events for that chain
          → Billions of unnecessary rows processed
```

**Impact:** A single rare event (monthly liquidations, quarterly governance votes, yearly airdrops) can trigger catastrophic full reloads.

### ~~Current~~ Previous Solution: Persistent Registry (REPLACED)

> **Note:** `int_evm_chain_event_registry` has been replaced by `int_metadata_recency` and `gold_events_metadata`. The registry-per-chain-event pattern below is no longer used. Event detection now uses SCD2 `effective_start_ts` from `gold_events_metadata`, and per-chain sync watermarks live in `int_metadata_recency`.

```sql
-- int_evm_chain_event_registry.sql (NO LONGER EXISTS — replaced by int_metadata_recency)
-- Preserved for historical reference
{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key=['artemis_chain_id', 'topic_0', 'indexed_topic_count'],
    merge_exclude_columns=['first_seen_at'],
    tags=["registry", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_registries", false)  -- Protected!
) }}

select
    artemis_chain_id,
    topic_0,
    array_size(topics) - 1 as indexed_topic_count,
    min(block_date) as first_seen_at,
    max(block_date) as last_seen_at,
    count(*) as occurrence_count,
    max(ingested_at) as last_processed_at
from {{ ref('fact_evm_events') }}
{% if is_incremental() %}
where ingested_at > (select coalesce(max(last_processed_at), '1900-01-01'::timestamp) from {{ this }})
{% endif %}
group by 1, 2, 3
```

**Registry Characteristics:**
- **Append-only**: New event signatures accumulate, never removed
- **Protected from full refresh**: Requires explicit override variable
- **Small**: ~10K-50K rows (20 chains × ~500 event types)
- **Independent of lookback**: Maintains ALL signatures ever seen
- **Incremental via ingested_at**: Only processes new upstream data

### Registry Usage in fact_evm_decoded_events

```sql
with registry_data as (
    select artemis_chain_id, topic_0, indexed_topic_count
    from {{ ref('int_evm_chain_event_registry') }}
),

existing_chains as (
    select distinct artemis_chain_id from registry_data
),

existing_event_signatures as (
    select distinct topic_0, indexed_topic_count, artemis_chain_id
    from registry_data
),

events as (
    select
        e.*,
        case
            when ec.artemis_chain_id is null then 'NEW_CHAIN'
            when ees.topic_0 is null then 'NEW_EVENT'
            -- ... other classifications
        end as load_classification
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees
        on e.topic_0 = ees.topic_0
        and array_size(e.topics) - 1 = ees.indexed_topic_count
        and e.artemis_chain_id = ees.artemis_chain_id
    where {{ build_chain_event_date_cte_filter(...) }}
)
```

### Evaluation: Query-Time vs Registry Approach

| Aspect | Query-Time Check (target table) | Persistent Registry |
|--------|--------------------------------|---------------------|
| **Accuracy** | Fails for rare events outside lookback | Accurate (all-time history) |
| **Performance** | Full scan of target for distinct combos | Small table scan (~50K rows) |
| **Maintenance** | None | Registry must be kept current |
| **Complexity** | Simple | Additional model to manage |
| **Cold start** | Works (empty = all new) | Works (empty = all new) |
| **Recovery** | None needed | Must protect from accidental full refresh |

**Conclusion:** The registry approach is **necessary** to prevent the time-bomb bug. The alternative (query-time check on target table) is fundamentally flawed for rare events.

### Registry Concerns & Mitigations

**Concern 1: Registry becomes stale**

*Scenario:* Registry not updated, new event types classified incorrectly.

*Mitigation:* Registry runs incrementally based on `ingested_at` from upstream. As long as it runs in the DAG before `fact_evm_decoded_events`, it stays current.

*Recommendation:* Enforce DAG ordering via explicit `{{ ref() }}` dependency:
```sql
-- In fact_evm_decoded_events.sql
{{ config(
    depends_on=['int_evm_chain_event_registry']  -- Explicit dependency
) }}
```

**Concern 2: Registry accidentally full-refreshed**

*Scenario:* Someone runs `dbt build --full-refresh` and wipes the registry, causing all events to appear "new."

*Mitigation:* Already implemented via:
```sql
full_refresh=var("allow_full_refresh_registries", false)
```

*Recommendation:* Add CI check to prevent full refresh without explicit override.

**Concern 3: Registry grows unbounded**

*Current size estimate:* 20 chains × 500 event types = 10,000 rows
*Growth rate:* ~10-50 new event types per week
*10-year projection:* ~50,000-100,000 rows

*Conclusion:* Not a concern. Registry will remain small indefinitely.

---

## Macro Alignment Evaluation

### Comparison: Chain-Event Macros vs Upstream Chain Macros

The decoded events model uses extended macros that add event-awareness:

| Upstream Macro | Decoded Events Macro | Difference |
|----------------|---------------------|------------|
| `build_chain_date_cte_filter(lookback_days, fully_backfill_chains, table_alias)` | `build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events, date_column, table_alias, detect_new_chains, detect_new_events, only_run_chains)` | +events, +compile-time detection, +chain restriction |
| `build_chain_date_pred_filter(lookback_days, fully_backfill_chains)` | `build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, fully_backfill_events, only_run_chains)` | +events, +chain restriction |
| `build_hash_based_filter(unique_key, hash_column, ...)` | `needs_decode` flag via LEFT JOIN to existing decoded results | Different approach (see below) |

### Macro Implementation Comparison

**Upstream `build_chain_date_cte_filter`:**
```jinja
{% macro build_chain_date_cte_filter(lookback_days, fully_backfill_chains=[], table_alias=none) %}
    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}
    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% if fully_backfill_chains|length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
    {% endif %}
    {%- endif -%}
{% endmacro %}
```

**Decoded Events `build_chain_event_date_cte_filter`:**
```jinja
{% macro build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, fully_backfill_events, table_alias=none) %}
    {%- if lookback_days is none -%}
    1=1
    {%- else -%}
    {%- set prefix = table_alias ~ "." if table_alias else "" -%}
    {{ prefix }}block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    {% if fully_backfill_chains|length > 0 %}
    OR {{ prefix }}chain IN ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
    {% endif %}
    {% if fully_backfill_events|length > 0 %}
    OR {{ prefix }}topic_0 IN ({{ get_forced_event_topics_sql(fully_backfill_events) }})
    {% endif %}
    {%- endif -%}
{% endmacro %}
```

**Analysis:** The event macro correctly extends the chain macro pattern. The only addition is `fully_backfill_events` support, which follows the same OR pattern.

### Gap: Hash-Based Filtering

**Upstream Pattern** (used in chains/):
```sql
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

This generates:
```sql
not exists (
    select 1
    from {{ this }} _existing
    where _existing.block_number = block_number
      and _existing.source_row_hash = source_row_hash
      and _existing.block_date >= dateadd(day, -4, sysdate()::date)
)
```

**Decoded Events Pattern** (manual implementation):
```sql
with downstream_hashes as (
    select transaction_hash, event_index, artemis_chain_id,
           pre_enrichment_hash, source_row_hash
    from {{ this }}
    where {{ build_chain_event_date_cte_filter(...) }}
),

pre_filtered_events as (
    select ewdh.*
    from events_with_dim_hash ewdh
    left join downstream_hashes dh
        on ewdh.transaction_hash = dh.transaction_hash
        and ewdh.event_index = dh.event_index
        and ewdh.artemis_chain_id = dh.artemis_chain_id
    where dh.existing_pre_enrichment_hash is null
       or ewdh.pre_enrichment_hash != dh.existing_pre_enrichment_hash
)
```

**Why Different?**

The decoded events model requires **two-stage hash filtering** with **two different hash columns**:
1. `pre_enrichment_hash` - Before UDF call (catches upstream/dimension changes)
2. `source_row_hash` - After UDF call (catches UDF output changes)

The upstream `build_hash_based_filter` macro only supports a single hash column and single filter point.

**Recommendation:** The manual approach in decoded events is appropriate given the two-stage requirement. Consider creating a specialized macro if this pattern is needed elsewhere:

```jinja
{% macro build_two_stage_hash_filter(
    unique_key_columns,
    pre_hash_column,
    final_hash_column,
    lookback_days
) %}
    -- Implementation for two-stage filtering
{% endmacro %}
```

---

## Double Hash Filtering Analysis

### Question: Are Both Filter Stages Necessary?

**Stage 4 (pre_filtered_events):** Filters BEFORE UDF call
**Stage 6 (filtered_decoded_events):** Filters AFTER UDF call

### Analysis

**Scenario 1: Upstream data changes**
- Stage 4 catches: YES (pre_enrichment_hash includes upstream source_row_hash)
- Stage 6 catches: YES (final hash includes pre_enrichment_hash)
- Redundant? Partially - Stage 4 is sufficient

**Scenario 2: Dimension data changes (dim_events_silver)**
- Stage 4 catches: YES (pre_enrichment_hash includes event_name, event_info)
- Stage 6 catches: YES (final hash includes pre_enrichment_hash)
- Redundant? Partially - Stage 4 is sufficient

**Scenario 3: UDF version changes**
- Stage 4 catches: YES (pre_enrichment_hash includes UDF version string)
- Stage 6 catches: YES (final hash includes pre_enrichment_hash)
- Redundant? Partially - Stage 4 is sufficient

**Scenario 4: UDF logic changes (same version)**
- Stage 4 catches: NO (UDF not called yet)
- Stage 6 catches: YES (final hash includes UDF output)
- Redundant? NO - Stage 6 is necessary

**Scenario 5: UDF produces different output for same input (non-deterministic)**
- Stage 4 catches: NO
- Stage 6 catches: YES
- Redundant? NO - Stage 6 is necessary

### Conclusion: Both Stages Are Necessary

**Stage 4 Purpose:** Limit data flowing INTO the expensive UDF call
- Without Stage 4: UDF would process ALL rows in lookback window
- With Stage 4: UDF only processes rows with changed inputs

**Stage 6 Purpose:** Limit data flowing INTO the downstream MERGE statement
- Without Stage 6: MERGE would process ALL UDF-decoded rows
- With Stage 6: MERGE only processes rows where UDF output changed

**Cost-Benefit Analysis:**

```
Without Stage 4:                      With Stage 4:
┌──────────────────┐                 ┌──────────────────┐
│ 100M events      │                 │ 100M events      │
│ in lookback      │                 │ in lookback      │
└────────┬─────────┘                 └────────┬─────────┘
         │                                    │
         ▼                                    ▼
┌──────────────────┐                 ┌──────────────────┐
│ UDF processes    │                 │ Stage 4 filters  │
│ 100M rows        │                 │ to 500K changed  │
│ @ $0.10/row      │                 └────────┬─────────┘
│ = $10M cost      │                          │
└────────┬─────────┘                          ▼
         │                           ┌──────────────────┐
         ▼                           │ UDF processes    │
┌──────────────────┐                 │ 500K rows        │
│ MERGE processes  │                 │ @ $0.10/row      │
│ 100M rows        │                 │ = $50K cost      │
└──────────────────┘                 └────────┬─────────┘
                                              │
                                              ▼
                                     ┌──────────────────┐
                                     │ Stage 6 filters  │
                                     │ to 10K actual    │
                                     │ changes          │
                                     └────────┬─────────┘
                                              │
                                              ▼
                                     ┌──────────────────┐
                                     │ MERGE processes  │
                                     │ 10K rows         │
                                     └──────────────────┘
```

**Recommendation:** Keep both stages. Stage 4 provides the critical UDF optimization, Stage 6 catches edge cases and minimizes MERGE work.

---

## Warehouse Sizing Standardization

### Current Implementation (fact_evm_decoded_events)

```sql
{% set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (execute and is_incremental()) else 'NEXTGEN_EVM_2XL' %}

{{ config(
    snowflake_warehouse=warehouse_size,
    ...
) }}
```

**Issues:**
1. Inline ternary logic, not reusable
2. Doesn't account for `test_mode` variable
3. Different warehouse naming convention than upstream

### Upstream Pattern (dynamic_warehouse_prehook)

```sql
{% macro dynamic_warehouse_prehook(small_warehouse, large_warehouse) %}
    {%- set override_wh = var('override_warehouse', none) -%}
    {%- if override_wh is not none and override_wh != '' %}
USE WAREHOUSE {{ override_wh }}
{%- elif var('test_mode', false) %}
USE WAREHOUSE {{ small_warehouse }}
{%- elif flags.FULL_REFRESH %}
USE WAREHOUSE {{ large_warehouse }}
{%- else %}
USE WAREHOUSE {{ small_warehouse }}
    {%- endif %}
{% endmacro %}

-- Usage in model:
{{ config(
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ABSTRACT_SMALL', 'NEXTGEN_ABSTRACT_XL')],
    snowflake_warehouse='NEXTGEN_ABSTRACT_SMALL',  -- Default
    ...
) }}
```

**Benefits of upstream pattern:**
1. Reusable macro
2. Handles `test_mode` for development
3. Handles `--full-refresh` explicitly
4. Supports `override_warehouse` var for ad-hoc warehouse changes
5. Separates config default from runtime override

### Recommendation: Adopt Upstream Pattern

```sql
-- Updated fact_evm_decoded_events.sql
{{ config(
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',  -- Default for config resolution
    ...
) }}
```

**Migration Note:** The inline ternary approach works, but standardizing on the pre_hook pattern ensures consistency across the codebase and proper test_mode support.

---

## Alternative Registry Approaches

### Alternative 1: Eliminate Registry, Use Target Table with Full Event History Window

**Concept:** Instead of a separate registry, query target table with unlimited lookback for distinct event signatures only.

```sql
existing_event_signatures as (
    {% if is_incremental() %}
        select distinct topic_0, indexed_topic_count, artemis_chain_id
        from {{ this }}
        -- No date filter - scan entire table for distinct combos
    {% else %}
        select null::varchar as topic_0, ... where false
    {% endif %}
)
```

**Evaluation:**

| Aspect | Rating | Notes |
|--------|--------|-------|
| Accuracy | Good | Would capture all historical signatures |
| Performance | **POOR** | Full scan of target table (billions of rows) for DISTINCT |
| Complexity | Good | Simpler, no separate registry |

**Verdict:** Not viable. Full table scan for distinct combos on billions of rows is prohibitively expensive.

### Alternative 2: Metadata Table for Chain/Event Registration

**Concept:** Manual registration of chains and event types in a seed or static table.

```yaml
# seeds/event_type_registry.csv
artemis_chain_id,topic_0,indexed_topic_count,event_name
eip155:1,0xddf252ad...,2,Transfer
eip155:1,0x8c5be1e5...,2,Approval
...
```

**Evaluation:**

| Aspect | Rating | Notes |
|--------|--------|-------|
| Accuracy | **POOR** | Requires manual updates for new event types |
| Performance | Excellent | Tiny seed file, instant loads |
| Complexity | **POOR** | Manual maintenance burden |

**Verdict:** Not viable. Manual registration defeats the purpose of automated incremental loading.

### Alternative 3: Aggregate Window on Upstream (Subquery)

**Concept:** Use a subquery with aggregate window to find all distinct event signatures from upstream.

```sql
existing_event_signatures as (
    select distinct topic_0, indexed_topic_count, artemis_chain_id
    from {{ ref('fact_evm_events') }}
    -- No date filter - requires scanning ALL upstream data
)
```

**Evaluation:**

| Aspect | Rating | Notes |
|--------|--------|-------|
| Accuracy | Perfect | Always reflects current upstream state |
| Performance | **POOR** | Full scan of upstream (also billions of rows) |
| Complexity | Good | No separate model |

**Verdict:** Not viable. Same performance issue as Alternative 1.

### Alternative 4: Bloom Filter / Probabilistic Registry

**Concept:** Use a compact probabilistic data structure to track seen event signatures.

**Evaluation:**

| Aspect | Rating | Notes |
|--------|--------|-------|
| Accuracy | Acceptable | Small false positive rate |
| Performance | Excellent | O(1) lookups, minimal storage |
| Complexity | **POOR** | Requires custom UDF for bloom filter operations |
| Snowflake Support | **POOR** | No native bloom filter support |

**Verdict:** Over-engineered for this use case. Current registry is already small (~50K rows).

### Conclusion: Current Registry Approach is Optimal

The persistent registry table is the right solution because:
1. Small and fast (~50K rows, instant scans)
2. Accurate (all-time history)
3. Self-maintaining (incremental updates)
4. Protected from accidents (full_refresh guard)

---

## Consolidated Recommendations

### Priority 1: Document New Chain/Event Process (Immediate - Low Effort)

Create runbook documentation for operators:

```markdown
## Adding a New Chain to fact_evm_decoded_events

When adding a new chain:

1. Add chain to `dbt_project.yml` vars.evm_chains
2. Run upstream models to populate fact_evm_events
3. **IMPORTANT:** Force full load for new chain:
   ```bash
   dbt run --select fact_evm_decoded_events \
     --vars '{"fully_backfill_chains": ["new_chain_name"]}'
   ```
4. Subsequent runs will use incremental loading

## Adding Support for New Event Types

When a new event type appears that needs historical backfill:

1. Identify the event name or topic_0 hash
2. Force full load for that event:
   ```bash
   dbt run --select fact_evm_decoded_events \
     --vars '{"fully_backfill_events": ["EventName"]}'
   ```
```

**Impact:** Establishes process, mitigates gap until code fix

### Priority 2: Warehouse Sizing Standardization (Low Effort, High Consistency)

**Change:**
```sql
-- Before
{% set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (execute and is_incremental()) else 'NEXTGEN_EVM_2XL' %}

{{ config(
    snowflake_warehouse=warehouse_size,
    ...
) }}

-- After
{{ config(
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    ...
) }}
```

**Impact:** Consistency with upstream, test_mode support

### Priority 3: Explicit Registry Dependency (Low Effort, High Safety)

**Change:**
```sql
{{ config(
    ...
    depends_on=['int_evm_chain_event_registry']  -- Ensure registry runs first
) }}
```

**Impact:** Guarantees DAG ordering, prevents stale registry reads

### Priority 4: Fix New Chain Full Load Gap (Medium Effort, High Impact)

Implement Gap Fix Option A or B (compile-time chain detection) to align with upstream `build_evm_union_all_sql` pattern.

**Impact:** New chains automatically get full historical load

### ~~Priority 5: Replace Hardcoded dim_events_silver Reference~~ (DONE)

**Resolved:** `dim_events_silver` has been replaced by `gold_events_metadata` (an SCD2 dimension table managed within the nextgen dbt project). The model now uses `{{ ref("gold_events_metadata") }}` with `is_current = true`.

### Priority 6: Macro Documentation Alignment (Low Effort, High Clarity)

Document the relationship between macro families:

```
Macro Hierarchy:
├── build_date_cte_filter()           # Base: date-only
│   └── build_chain_date_cte_filter() # Extends: +chain awareness
│       └── build_chain_event_date_cte_filter() # Extends: +event awareness (compile-time)
│           └── build_chain_event_runtime_cte_filter() # Extends: +runtime adaptation (NEW)
│
├── build_date_pred_filter()          # Base: date-only
│   └── build_chain_date_pred_filter() # Extends: +chain awareness
│       └── build_chain_event_date_pred_filter() # Extends: +event awareness
│
└── build_hash_based_filter()         # Single-hash filtering (NOT USED in decoded_events)
    └── [Future] build_two_stage_hash_filter() # Two-hash filtering (for UDF patterns)
```

**NEW: `build_chain_event_runtime_cte_filter`** - Implements Option C (Runtime Filter Adaptation)
- Generates WHERE clause that adapts based on JOIN results at runtime
- Enables automatic full loads for new chains AND new events
- Requires LEFT JOINs to existing_chains, existing_event_signatures, forced_chains CTEs
- Used by: `fact_evm_decoded_events`

### Priority 7: Evaluate Event-Level Gap Fix (Future, If Needed)

If event-level historical gaps cause issues, evaluate Gap Fix Option C (runtime filter adaptation) for full solution.

---

## Implementation Roadmap

### Phase 1: Quick Wins & Documentation (This Sprint)

| Task | Effort | Impact | Owner |
|------|--------|--------|-------|
| Create new chain/event runbook documentation | 2 hours | Process establishment | Engineering |
| Adopt `dynamic_warehouse_prehook()` | 1 hour | Consistency | Engineering |
| Add explicit `depends_on` for registry | 15 min | Safety | Engineering |
| Update macro documentation | 2 hours | Clarity | Engineering |

### Phase 2: Chain-Level Gap Fix (Next Sprint)

| Task | Effort | Impact | Blocker |
|------|--------|--------|---------|
| Implement compile-time chain detection (Option A or B) | 1-2 days | New chains auto-backfill | None |
| Test with simulated new chain | 4 hours | Validation | Above |
| Update model documentation | 1 hour | Clarity | Above |

### Phase 3: Debt Reduction (Following Sprint)

| Task | Effort | Impact | Blocker |
|------|--------|--------|---------|
| Migrate dim_events_silver to dbt | 1-2 days | Maintainability | None |
| Replace hardcoded reference | 30 min | Maintainability | Above |

### Phase 4: Future Consideration

| Task | Trigger | Effort |
|------|---------|--------|
| Implement event-level gap fix (Option C) | If event gaps cause issues | 2-3 days |
| Create `build_two_stage_hash_filter` macro | If pattern reused elsewhere | 4 hours |
| Registry monitoring dashboard | If incidents occur | 1 day |

---

## Appendices

### Appendix A: Registry Model ~~Full Implementation~~ (OBSOLETE)

> **Note:** `int_evm_chain_event_registry` no longer exists. It was replaced by `int_metadata_recency` (a generalized registry at `models/registries/int_metadata_recency.sql`). The code below is preserved for historical reference only.

```sql
-- int_evm_chain_event_registry.sql (NO LONGER EXISTS)
{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key=['artemis_chain_id', 'topic_0', 'indexed_topic_count'],
    merge_exclude_columns=['first_seen_at'],
    cluster_by=['artemis_chain_id'],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="REGISTRIES",
    alias="evm_chain_event_registry",
    tags=["registry", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_registries", false)
) }}

/*
PERSISTENT CHAIN EVENT REGISTRY
===============================

Purpose:
    Track all event types (topic_0 + indexed_topic_count) ever seen per chain.
    This prevents the "time-bomb" where rare events incorrectly trigger full historical loads.

Typical Size: ~10K-50K rows
Growth Rate: ~10-50 new event types per week
*/

select
    artemis_chain_id,
    topic_0,
    array_size(topics) - 1 as indexed_topic_count,
    min(block_date) as first_seen_at,
    max(block_date) as last_seen_at,
    count(*) as occurrence_count,
    max(ingested_at) as last_processed_at
from {{ ref('fact_evm_events') }}
{% if is_incremental() %}
where ingested_at > (select coalesce(max(last_processed_at), '1900-01-01'::timestamp) from {{ this }})
{% endif %}
group by 1, 2, 3
```

---

### Appendix B: Monitoring Queries

> **Note:** These queries reference `CORE.REGISTRIES.evm_chain_event_registry` which no longer exists. The equivalent registry is `CORE.REGISTRY.metadata_recency`. Queries should be adapted accordingly.

#### ~~Registry Health Check~~ (Outdated — table no longer exists)

```sql
-- OUTDATED: evm_chain_event_registry no longer exists
-- Equivalent: query CORE.REGISTRY.metadata_recency for sync watermarks
SELECT
    dimension_name,
    consumer_model,
    chain,
    synced_through_ts
FROM CORE.REGISTRY.metadata_recency
WHERE dimension_name = 'events_metadata'
ORDER BY synced_through_ts ASC
LIMIT 20;
```

#### Load Classification Distribution

```sql
-- Monitor how events are being classified
SELECT
    block_date,
    load_classification,
    count(*) as event_count
FROM CORE.EVM.decoded_events
WHERE block_date >= dateadd(day, -7, current_date())
GROUP BY 1, 2
ORDER BY 1 DESC, 2;

-- Healthy pattern: Mostly 'EXISTING', occasional 'NEW_EVENT' for new types
-- Unhealthy pattern: Large 'NEW_CHAIN' or 'NEW_EVENT' counts (suggests registry issue)
```

#### Pre-Filter Effectiveness

```sql
-- Measure UDF optimization effectiveness
-- Run during model execution via query history
SELECT
    query_id,
    rows_produced,
    total_elapsed_time,
    query_text
FROM snowflake.account_usage.query_history
WHERE query_text ILIKE '%decode_evm_event_log_v5%'
  AND start_time >= dateadd(day, -1, current_timestamp())
ORDER BY start_time DESC;
```

#### Detect Missing Historical Data (Gap Detection)

```sql
-- Find event types that may have incomplete historical data
-- (first_seen_at in registry much earlier than earliest decoded event)
WITH registry_dates AS (
    SELECT
        artemis_chain_id,
        topic_0,
        indexed_topic_count,
        first_seen_at as registry_first_seen
    FROM CORE.REGISTRIES.evm_chain_event_registry
),
decoded_dates AS (
    SELECT
        artemis_chain_id,
        topic_0,
        indexed_topic_count,
        min(block_date) as decoded_first_seen
    FROM CORE.EVM.decoded_events
    GROUP BY 1, 2, 3
)
SELECT
    r.artemis_chain_id,
    r.topic_0,
    r.indexed_topic_count,
    r.registry_first_seen,
    d.decoded_first_seen,
    datediff(day, r.registry_first_seen, d.decoded_first_seen) as gap_days
FROM registry_dates r
LEFT JOIN decoded_dates d
    ON r.artemis_chain_id = d.artemis_chain_id
    AND r.topic_0 = d.topic_0
    AND r.indexed_topic_count = d.indexed_topic_count
WHERE d.decoded_first_seen > dateadd(day, 7, r.registry_first_seen)
   OR d.decoded_first_seen IS NULL
ORDER BY gap_days DESC NULLS FIRST;

-- Large gap_days or NULL decoded_first_seen indicates historical data was missed
```

---

### Appendix C: Gap Fix Option C Full Implementation

For reference, here is the complete implementation of the runtime filter adaptation approach:

```sql
-- fact_evm_decoded_events.sql (Option C implementation)

with registry_data as (
    select artemis_chain_id, topic_0, indexed_topic_count
    from {{ ref('int_evm_chain_event_registry') }}
),

existing_chains as (
    select distinct artemis_chain_id from registry_data
),

existing_event_signatures as (
    select distinct topic_0, indexed_topic_count, artemis_chain_id
    from registry_data
),

forced_chains as (
    {% if fully_backfill_chains|length > 0 %}
    select chain from (values {{ "'" ~ (fully_backfill_chains | map('lower') | list | join("'), ('")) ~ "'" }}) as t(chain)
    {% else %}
    select null::varchar as chain where false
    {% endif %}
),

events as (
    select
        e.*,
        array_size(e.topics) - 1 as indexed_topic_count,
        case
            when ec.artemis_chain_id is null then 'NEW_CHAIN'
            when ees.topic_0 is null then 'NEW_EVENT'
            when fc.chain is not null then 'FORCED_CHAIN'
            {% if fully_backfill_events|length > 0 %}
            when e.topic_0 in ({{ get_forced_event_topics_sql(fully_backfill_events) }}) then 'FORCED_EVENT'
            {% endif %}
            else 'EXISTING'
        end as load_classification
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec
        on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees
        on e.topic_0 = ees.topic_0
        and array_size(e.topics) - 1 = ees.indexed_topic_count
        and e.artemis_chain_id = ees.artemis_chain_id
    left join forced_chains fc
        on e.chain = fc.chain
    where
        {% if not is_incremental() or lookback_days is none %}
            -- Full refresh: Load everything
            1=1
        {% else %}
            -- Incremental: Conditional filtering based on classification
            (
                -- EXISTING chains + EXISTING events: Apply lookback filter
                ec.artemis_chain_id is not null
                AND ees.topic_0 is not null
                AND fc.chain is null
                {% if fully_backfill_events|length > 0 %}
                AND e.topic_0 not in ({{ get_forced_event_topics_sql(fully_backfill_events) }})
                {% endif %}
                AND e.block_date >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
            )
            OR
            -- NEW_CHAIN: Full load (no date filter)
            ec.artemis_chain_id is null
            OR
            -- NEW_EVENT: Full load for that event type (existing chain, new event)
            (ec.artemis_chain_id is not null AND ees.topic_0 is null)
            OR
            -- FORCED_CHAIN: Full load
            fc.chain is not null
            {% if fully_backfill_events|length > 0 %}
            OR
            -- FORCED_EVENT: Full load
            e.topic_0 in ({{ get_forced_event_topics_sql(fully_backfill_events) }})
            {% endif %}
        {% endif %}
)
-- ... rest of pipeline unchanged
```

**Note:** This approach unifies classification and filtering, ensuring new chains/events receive full historical loads automatically.

---

**Document Version:** 2.0
**Created:** 2026-01-23
**Last Updated:** 2026-01-23
**Authors:** Architecture Review Team
**Status:** Evaluation Complete - Recommendations Ready for Implementation
