# EVM Fact Table Registry: Synthesis Review & Simplification Path

**Date**: 2026-01-14
**Reviewer**: Claude Code (Synthesis of all external reviews + implementation analysis)
**Files Analyzed**:
- `int_evm_fact_chain_registry.sql`
- `build_evm_union_all_sql.sql`
- `build_chain_date_pred_filter.sql`
- `update_registry_for_fact_table.sql`
- `fact_evm_events.sql`
- All 3 external reviews + decoded events comparison

---

## Executive Summary

You've built a **logically correct but operationally complex** chain-aware registry system. After reviewing the implementation and all external reviews, the consensus is clear:

**The registry adds significant complexity for marginal benefit over simpler alternatives.**

### The Core Problem

You're trying to solve: *"How do I load new chains fully but existing chains incrementally, automatically?"*

Your solution: *"Maintain a registry updated via post-hooks, query it at compile-time, use the result to generate different SQL per chain."*

**The issue**: This fights dbt's compile→execute model and adds 4+ layers of indirection.

### The Simpler Alternative (Unanimously Recommended)

**Query the target table directly during SQL execution** (not compilation).

```sql
-- Instead of checking registry at compile time to generate WHERE 1=1 vs WHERE block_date
-- Just use this pattern in the source CTE for each chain:

select * from {{ ref('silver_ethereum_events') }}
where
    -- New chain: No rows exist downstream yet
    not exists (
        select 1 from {{ this }}
        where artemis_chain_id = 'eip155:1'
        limit 1
    )
    -- OR existing chain: incremental window
    or block_date >= dateadd(day, -{{ lookback_days + 1 }}, sysdate())
    {% if 'ethereum' in force_full_chains %}
    or 1=1  -- Forced full load
    {% endif %}
```

**Why this is better**:
- ✅ No registry table needed
- ✅ No post-hooks needed
- ✅ No circular dependency concerns
- ✅ No run_query() at compile time
- ✅ Works correctly on same run chain is added
- ✅ Leverages clustering (exists check is metadata-only on clustered tables)

---

## What You Built: Architecture Analysis

### Component 1: Registry Table (int_evm_fact_chain_registry)

**What it does**: Maintains scaffold of all valid (fact_type, chain) combinations with metadata

**Good decisions**:
- Config-driven scaffold ✅
- Protected from accidental full refresh ✅
- Never uses ref() to query fact tables ✅
- Clear documentation ✅

**Complexity cost**:
- Separate model to maintain
- Separate run required (or explicit dependency)
- State lag (always shows previous run's data)

### Component 2: Post-Hook (update_registry_for_fact_table)

**What it does**: After each fact table runs, MERGE stats into registry

**The Performance Problem** (Lines 74-80):

```sql
WHERE
    artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
    OR
    (artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
     AND block_date >= DATEADD(day, -4, CURRENT_TIMESTAMP()))
```

**Why this is dangerous**:
- OR condition prevents partition pruning
- Snowflake may scan entire fact table (100B+ rows)
- Runs EVERY INCREMENTAL RUN (not just new chains)
- Cost: Potentially $50-200 per post-hook execution

**All 3 reviews flagged this as HIGH severity.**

**Fix** (from Claude's review):
```sql
-- Replace OR with UNION ALL for proper pruning
WITH new_chain_stats AS (
    SELECT ... FROM {{ this }}
    WHERE artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
    GROUP BY ...
),
existing_chain_stats AS (
    SELECT ... FROM {{ this }}
    WHERE artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
      AND block_date >= DATEADD(day, -4, CURRENT_TIMESTAMP())
    GROUP BY ...
)
SELECT * FROM new_chain_stats
UNION ALL
SELECT * FROM existing_chain_stats
```

### Component 3: Compile-Time Query (build_evm_union_all_sql)

**What it does**: Queries registry at compile time to determine which chains are new

**The Staleness Issue**:
- Compile phase sees data from previous run
- New chain added in current run won't be detected until next run
- This is **unavoidable** with dbt's architecture

**Consensus from all reviews**: This is acceptable, not a bug.

**However**, all reviews suggest this entire pattern is unnecessary.

### Component 4: Predicate Macro (build_chain_date_pred_filter)

**The "1=1" Fallback** (Line 61):

```sql
{%- if not registry_available -%}
    {%- do return("1=1") -%}
{%- endif -%}
```

**Why this is dangerous**:
- If registry is accidentally dropped, predicate becomes `1=1`
- MERGE scans entire target table (100B rows)
- Cost: Potentially $1000+ per run

**Gemini's recommendation**: Default to safe lookback, not `1=1`:

```sql
{%- if not registry_available -%}
    {%- do return(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}
{%- endif -%}
```

---

## Comparison: Decoded Events Registry (Works Better)

The event signature registry (`int_evm_event_signature_registry.sql`) uses a **similar pattern but simpler execution**:

### Key Differences:

| Aspect | Fact Chain Registry | Event Signature Registry |
|--------|---------------------|--------------------------|
| Update mechanism | Post-hooks (complex) | Normal incremental (simple) |
| Query timing | Compile-time run_query() | Runtime query in CTE |
| Circular dependency risk | High (requires careful management) | Low (normal ref pattern) |
| Performance concern | Post-hook OR condition | None (standard incremental) |
| External reviews | "Over-engineered" | "Correct pattern" |

### Why Event Registry Works Better:

1. **No post-hooks** - Just a normal incremental model
2. **Uses `ingested_at`** - Clean incremental predicate
3. **Sources from fact_evm_events** - Not from downstream (no circular dependency)
4. **Queried at runtime** - No compile-time staleness concerns

**You can apply this pattern to chain registry too** (see recommendations).

---

## Consensus from All Reviews

### Universal Agreement:

All 3 external reviews (Claude, Gemini, OpenAI) + decoded events analysis agree:

1. **Post-hook OR condition is dangerous** - High performance risk
2. **"1=1" fallback is dangerous** - Could cause massive scans
3. **Compile-time registry query adds complexity** - For limited benefit
4. **Direct target inspection is simpler** - Use `{{ this }}` instead of registry
5. **Chain-awareness is optional** - Not required for correctness

### Divergent Opinions:

| Topic | Claude | Gemini | OpenAI |
|-------|--------|--------|--------|
| Keep registry at all? | Optional, add caching | No, use direct inspection | No, simplify |
| Post-hook race condition | Flag as HIGH risk | Not mentioned | Not mentioned |
| Registry as observability | Good idea (separate from logic) | Good idea | Good idea |

---

## The Fundamental Question

**Do you need chain-awareness for correctness?**

**Answer from all reviews: NO.**

### Why Chain-Awareness Isn't Needed:

In an incremental MERGE:
- New chain → Source has data, target has no matching rows → **Inserts automatically**
- Existing chain → Source has data, target has matching rows → **Updates based on unique_key**

The predicate `block_date >= lookback` is sufficient:
- New chain: All source rows insert (no target matches)
- Existing chain: Only recent source rows merge with recent target rows

**Chain-awareness is a performance optimization, not a correctness requirement.**

### When Chain-Awareness Helps:

Only in this narrow case:
- 80 chains exist
- Only 3 chains have new data
- Date predicate alone scans recent partitions for all 80 chains

Adding:
```sql
dbt_internal_dest.artemis_chain_id IN (
    SELECT DISTINCT artemis_chain_id FROM dbt_internal_source
)
```

Reduces target scan to 3 chains instead of 80.

**But**: This can be done WITHOUT a registry table.

---

## Recommended Simplification Path

### Option 1: Direct Target Inspection (Simplest - Recommended)

**Remove**:
- `int_evm_fact_chain_registry.sql` (delete entirely)
- `update_registry_for_fact_table.sql` (delete entirely)
- `run_query()` logic in `build_evm_union_all_sql.sql`

**Change `build_evm_union_all_sql.sql`** to:

```sql
{% macro build_evm_union_all_sql(fact_type, lookback_days=none, force_full_chains=[]) %}
    {% set evm_chains = var('evm_chains', []) %}
    {% set actual_lookback_days = lookback_days if lookback_days is not none else var('lookback_days', 3) %}
    {% set actual_force_chains = force_full_chains if force_full_chains|length > 0 else var('force_full_chains', []) %}
    {% set chain_id_map = get_artemis_chain_id_map() %}

    {% for chain in evm_chains %}
        {%- set model_name = chain.model_ref ~ "_" ~ fact_type -%}
        {%- set chain_artemis_id = chain_id_map.get(chain.name | lower) -%}
        {%- set is_forced_chain = chain.name in actual_force_chains -%}

        -- {{ chain.name | upper }}: {{ model_name }}{% if is_forced_chain %} (FORCED){% endif %}
        select * from {{ ref(model_name) }}
        where
            {% if not is_incremental() %}
            1=1  -- Full refresh
            {% elif is_forced_chain %}
            1=1  -- Forced full load
            {% else %}
            -- New chain: No rows in target yet (metadata-only check on clustered table)
            not exists (
                select 1 from {{ this }}
                where artemis_chain_id = '{{ chain_artemis_id }}'
                limit 1
            )
            -- OR existing chain: incremental window
            or block_date >= dateadd(day, -{{ actual_lookback_days + 1 }}, sysdate())
            {% endif %}

        {% if not loop.last %}
        UNION ALL
        {% endif %}
    {% endfor %}
{% endmacro %}
```

**Change `build_chain_date_pred_filter.sql`** to:

```sql
{% macro build_chain_date_pred_filter(lookback_days, force_full_chains=[]) %}
    {%- set prefix = "dbt_internal_dest." -%}
    {%- set chain_map = get_artemis_chain_id_map() -%}
    {%- set clauses = [] -%}

    {# Always include date-based filter (safe default) #}
    {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}

    {# Add chain-aware pruning (optional performance optimization) #}
    {%- do clauses.append(prefix ~ "artemis_chain_id IN (SELECT DISTINCT artemis_chain_id FROM dbt_internal_source)") -%}

    {# Add forced chains if specified #}
    {%- if force_full_chains|length > 0 -%}
        {%- set chain_ids = [] -%}
        {%- for chain in force_full_chains -%}
            {%- set chain_id = chain_map.get(chain) -%}
            {%- do chain_ids.append("'" ~ chain_id ~ "'") -%}
        {%- endfor -%}
        {%- do clauses.append(prefix ~ "artemis_chain_id IN (" ~ (chain_ids|join(", ")) ~ ")") -%}
    {%- endif -%}

    {%- do return(clauses|join(" OR ")) -%}
{% endmacro %}
```

**Remove from `fact_evm_events.sql`**:
```sql
-- Remove this line:
post_hook=update_registry_for_fact_table('events'),
```

**Benefits**:
- 🚀 Removes 2 files entirely (registry model + post-hook)
- 🚀 Removes ~100 lines of complex logic
- 🚀 No post-hook performance concerns
- 🚀 No compile-time staleness
- 🚀 Works correctly on same run
- 🚀 Easier to understand and maintain

**Trade-offs**:
- ❌ Loses observability metadata (first_seen_at, last_seen_at)
- ❌ EXISTS check runs per chain per execution (but it's fast on clustered tables)

### Option 2: Keep Registry for Observability Only

If you value the registry metadata (first_seen_at, last_seen_at, record_count):

**Keep**:
- `int_evm_fact_chain_registry.sql`

**Change**: Make it a normal incremental model (like event signature registry)

```sql
-- int_evm_fact_chain_registry.sql
{{ config(
    materialized='incremental',
    unique_key=['fact_type', 'artemis_chain_id'],
    incremental_strategy='merge',
    merge_exclude_columns=['first_seen_at'],
) }}

-- Observability registry: Track which chains exist in which fact tables
-- NOT used for incremental logic (fact tables use direct target inspection)
-- Updated via normal incremental run (no post-hooks)

with fact_tables as (
    select 'events' as fact_type, * from {{ ref('fact_evm_events') }}
    union all
    select 'blocks' as fact_type, * from {{ ref('fact_evm_blocks') }}
    union all
    select 'transactions' as fact_type, * from {{ ref('fact_evm_transactions') }}
    union all
    select 'traces' as fact_type, * from {{ ref('fact_evm_traces') }}
)

select
    fact_type,
    artemis_chain_id,
    min(block_date) as first_seen_at,
    max(block_date) as last_seen_at,
    count(*) as record_count,
    max(ingested_at) as last_processed_at
from fact_tables
{% if is_incremental() %}
where ingested_at > (select coalesce(max(last_processed_at), '1900-01-01'::timestamp) from {{ this }})
{% endif %}
group by 1, 2
```

**Change**: Don't query it in macros (use direct target inspection as in Option 1)

**Benefits**:
- ✅ Keeps observability metadata
- ✅ No post-hooks (normal incremental)
- ✅ No compile-time queries
- ✅ Registry is derived, not source of truth

**Trade-offs**:
- ⚠️ Queries 4 fact tables (could be expensive)
- ⚠️ May need to run separately or after fact tables

### Option 3: Fix Post-Hook Performance (If Keeping Registry)

If you insist on keeping the current architecture:

**Fix the post-hook OR condition** (Lines 74-80 of `update_registry_for_fact_table.sql`):

```sql
-- Replace this:
WHERE
    artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
    OR
    (artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
     AND block_date >= DATEADD(day, -4, CURRENT_TIMESTAMP()))

-- With this:
{% set fact_stats_sql %}
    WITH existing_chains AS (
        SELECT DISTINCT artemis_chain_id
        FROM CORE.EVM.fact_evm_chain_registry
        WHERE fact_type = '{{ fact_type }}'
          AND last_processed_at IS NOT NULL
    ),
    new_chain_stats AS (
        -- New chains: Full scan (one-time cost)
        SELECT
            '{{ fact_type }}' as fact_type,
            artemis_chain_id,
            MIN(block_date) as first_seen_at,
            MAX(block_date) as last_seen_at,
            COUNT(*) as record_count,
            MAX(ingested_at) as last_processed_at
        FROM {{ this }}
        WHERE artemis_chain_id NOT IN (SELECT artemis_chain_id FROM existing_chains)
        GROUP BY 1, 2
    ),
    existing_chain_stats AS (
        -- Existing chains: Recent window only (fast)
        SELECT
            '{{ fact_type }}' as fact_type,
            artemis_chain_id,
            MIN(block_date) as first_seen_at,
            MAX(block_date) as last_seen_at,
            COUNT(*) as record_count,
            MAX(ingested_at) as last_processed_at
        FROM {{ this }}
        WHERE artemis_chain_id IN (SELECT artemis_chain_id FROM existing_chains)
          AND block_date >= DATEADD(day, -{{ var('lookback_days', 3) + 1 }}, CURRENT_TIMESTAMP())
        GROUP BY 1, 2
    )
    SELECT * FROM new_chain_stats
    UNION ALL
    SELECT * FROM existing_chain_stats
{% endset %}
```

**Fix the "1=1" fallback** in `build_chain_date_pred_filter.sql` (Line 61):

```sql
{# If registry missing: return safe lookback, not 1=1 #}
{%- if not registry_available -%}
    {%- do return(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())") -%}
{%- endif -%}
```

---

## Testing Strategy for Each Option

### Test 1: New Chain Addition

```sql
-- Before change
SELECT * FROM CORE.EVM.fact_evm_chain_registry WHERE artemis_chain_id = 'eip155:81457';
-- Expected: No rows (new chain)

-- Add new chain to dbt_project.yml
-- Run: dbt run --select fact_evm_events

-- After change
SELECT
    artemis_chain_id,
    count(*) as row_count,
    min(block_date) as earliest_block,
    max(block_date) as latest_block
FROM GOLD.EVM.fact_events
WHERE artemis_chain_id = 'eip155:81457'
GROUP BY 1;
-- Expected: Rows present (full load occurred)
```

### Test 2: Existing Chain Incremental

```sql
-- Check data before
SELECT count(*) FROM GOLD.EVM.fact_events
WHERE artemis_chain_id = 'eip155:1'
  AND block_date = current_date - 1;
-- Note the count

-- Run: dbt run --select fact_evm_events

-- Check data after
SELECT count(*) FROM GOLD.EVM.fact_events
WHERE artemis_chain_id = 'eip155:1'
  AND block_date = current_date - 1;
-- Expected: Same count or slightly different (only changed records)
```

### Test 3: Performance (Post-Hook if keeping)

```sql
-- Check query profile for post-hook
SELECT
    query_text,
    total_elapsed_time / 1000 as seconds,
    bytes_scanned / 1e12 as tb_scanned,
    partitions_scanned,
    partitions_total
FROM snowflake.account_usage.query_history
WHERE query_text ILIKE '%fact_evm_chain_registry%'
  AND query_text ILIKE '%MERGE%'
ORDER BY start_time DESC
LIMIT 5;
```

**PASS criteria** (with UNION ALL fix):
- `seconds` < 30
- `bytes_scanned` < 1TB
- `partitions_scanned / partitions_total` < 10%

**FAIL indicators** (with OR condition):
- `seconds` > 300
- `bytes_scanned` > 10TB
- `partitions_scanned / partitions_total` > 50%

---

## Final Recommendation

### Path Forward:

1. **Week 1: Implement Option 1 (Direct Target Inspection)**
   - Remove registry table and post-hooks
   - Update macros to use `not exists` pattern
   - Test with new chain addition
   - Measure performance improvement

2. **Week 2: Validate & Monitor**
   - Confirm new chains load fully
   - Confirm existing chains load incrementally
   - Check Snowflake query profiles (should see faster merges)
   - Monitor credit usage (should decrease)

3. **Week 3: Decide on Observability**
   - If you miss the registry metadata, implement Option 2
   - Otherwise, you're done - system is simpler and works

### Why Option 1 is Best:

✅ **Simplicity**: 2 fewer files, 100+ fewer lines
✅ **Performance**: No post-hook scans
✅ **Correctness**: Works same-run for new chains
✅ **Maintainability**: Easier to understand
✅ **Proven pattern**: Used by OpenAI, Gemini recommendations

### When to Use Option 3 Instead:

Only if you have strong requirements for:
- Explicit registry table for audit/compliance
- Historical metadata (first_seen_at) for business logic
- Centralized chain tracking across multiple teams

Even then, I'd recommend Option 2 over Option 3.

---

## Key Insights from All Reviews

### What All Reviews Agree On:

1. **Your thinking is sound** - The architecture is logically correct
2. **You're over-engineering** - Simpler alternatives exist
3. **Post-hook OR is dangerous** - Performance time-bomb
4. **"1=1" fallback is dangerous** - Cost time-bomb
5. **Direct target inspection is simpler** - Use `{{ this }}`

### What Your Decoded Events Implementation Shows:

The event signature registry works better because:
- No post-hooks (normal incremental)
- Simpler update logic (ingested_at)
- Clear separation (event detection vs chain detection)

**You can apply the same pattern to chain detection** (Option 2).

### What You Said That's Important:

> "I believe the macros that create predicates are good right now. They can afford to be chain-unaware."

**You're right.** The predicates don't need chain-awareness for correctness. The date predicate + source chain list is sufficient.

> "I think I am okay with making the build union all macro use the chain/date macro and just check the direct target table for chain presence instead of using the registry table."

**This is the right instinct.** Trust it.

---

## Comparison with Decoded Events Registry

| Aspect | Fact Chain Registry (Current) | Event Signature Registry (Working) |
|--------|------------------------------|-----------------------------------|
| Purpose | Track which chains exist | Track which events exist |
| Update method | Post-hooks (complex) | Normal incremental (simple) |
| Performance risk | OR condition in post-hook | None |
| Compile-time queries | Yes (run_query) | No |
| Circular dependency | Managed via post-hooks | None (clean ref pattern) |
| External review consensus | "Remove or simplify" | "Good pattern" |

**Lesson**: The event registry pattern is superior. Apply it to chains if you need a registry.

---

## Questions to Discuss

When we talk, let's discuss:

1. **Do you actually need the registry metadata** (first_seen_at, last_seen_at)? For what use case?

2. **What's your tolerance for complexity vs performance?** The registry adds ~5% compile time, post-hooks add runtime cost.

3. **Have you measured post-hook performance?** Do you know if the OR condition is actually causing full scans?

4. **Why did you choose post-hooks over normal incremental** for the fact chain registry? (Event registry uses normal incremental)

5. **What's your plan for the similar patterns?** You mention other registries - apply lessons from decoded events.

6. **Are you okay with deleting code?** Option 1 removes ~200 lines and 2 files. Sometimes deletion is the best refactor.

---

## End of Review

**TL;DR**: Your implementation is logically correct but operationally complex. All external reviews + the decoded events pattern suggest: **Query `{{ this }}` directly, skip the registry entirely**. If you need observability, make the registry a derived/reporting table, not part of the incremental logic.

**Next step**: Discuss which option resonates with you, then I'll help implement it.
