# EVM Registry & Incremental Architecture – Code Review

This document reviews the current **registry-driven incremental architecture** used for unified EVM fact tables, explains what is *correct*, what is *over‑engineered*, what is *dangerous*, and provides **concrete recommendations with code examples**.

The goal is to answer one core question:

> *Do we actually need a chain‑aware registry to drive incremental logic, or is it mostly unnecessary?*

---

## 1. High‑Level Verdict (Straight Talk)

**You do NOT need a chain‑aware registry for correctness.**  
You only need it for **performance optimization**, and even then only in specific situations.

Your current design:
- Is logically correct
- Is far more complex than necessary
- Fights dbt’s compile vs execution model
- Introduces subtle failure modes that will show up at scale

The biggest mistake is trying to make **compile‑time logic depend on execution‑time state**.

---

## 2. Why the Registry Can Never Be “Fresh” at Compile Time

### dbt lifecycle (non‑negotiable)

1. **Compile phase**
   - Jinja macros run
   - `run_query()` executes
   - SQL is rendered

2. **Execution phase**
   - Models run
   - MERGEs happen

3. **Post‑hooks**
   - Your registry is updated here

**Implication:**

> Any macro that queries the registry during compilation will *always* see data from the **previous run**, never the current one.

This is why requirements like:
- “updated registry before SQL creation”
- “new chain detected in same run”

**cannot be satisfied with a post‑hook‑driven registry**.

This is not a bug in your code. It’s a hard dbt constraint.

---

## 3. Core Insight: Chain Awareness Is NOT Required for Correctness

### Why date‑only predicates are sufficient

In an incremental MERGE:

- Inserts do **not** require target rows to exist
- If a chain has no rows downstream yet, **every source row inserts automatically**

So this predicate is already correct:

```sql
incremental_predicates = [
  "dbt_internal_dest.block_date >= dateadd(day, -4, current_date())"
]
```

If a chain does not exist in the target:
- There are no target rows for that `artemis_chain_id`
- Snowflake inserts everything from the source

No chain awareness required.

---

## 4. Where Chain Awareness *Actually* Matters

Chain awareness only helps in **one narrow case**:

> When **many chains are quiet**, and **only a few chains produce data**, and you want to reduce **target‑side scan cost**.

Example:
- 80 chains total
- Only 3 chains have new data today
- Date predicate alone scans recent partitions for all 80 chains

Adding this predicate can help:

```sql
dbt_internal_dest.artemis_chain_id in (
  select distinct artemis_chain_id from dbt_internal_source
)
```

This limits target scanning to chains actually present in the source.

**Important:** This is a *performance optimization*, not a correctness requirement.

---

## 5. The Bigger Performance Risk (Source‑Side, Not Target‑Side)

Your current architecture spends enormous complexity solving the *wrong* problem.

### The real danger

This pattern is expensive:

```sql
select * from {{ ref(chain_model) }}
where 1=1
```

If this happens for:
- new chains
- cold starts
- registry confusion

Then your **source relation explodes**, and the MERGE becomes expensive no matter how tight the target predicate is.

### High‑ROI optimization

**Make the SOURCE chain‑aware.**

That means:
- New chain → full historical load
- Existing chain → date window only

This is where 90% of performance wins come from.

---

## 6. Recommended Pattern: Runtime Detection Using `{{ this }}`

Instead of querying the registry at compile time, detect chain existence **at runtime** using the target table itself.

### Example: per‑chain source logic

```sql
select *
from {{ ref(model_name) }} src
where
  -- New chain: no rows exist downstream yet
  not exists (
    select 1
    from {{ this }} tgt
    where tgt.artemis_chain_id = '{{ chain_artemis_id }}'
    limit 1
  )

  -- Existing chain: incremental window
  or src.block_date >= dateadd(day, -{{ lookback_days + 1 }}, current_date())

  -- Forced override
  {% if is_forced_chain %}
  or 1=1
  {% endif %}
```

### Why this works

- No registry dependency
- No circular DAG
- Correct on cold start
- Correct on same‑run new chain
- Leverages clustering on `(artemis_chain_id, block_date)`

This alone eliminates most of the registry complexity.

---

## 7. What the Registry *Should* Be Used For

The registry is still valuable — just not for compile‑time control flow.

Good uses:
- Observability (which chains exist?)
- Alerting (chain stopped ingesting)
- Metadata (first_seen_at, last_seen_at)
- Ops dashboards

Bad uses:
- Deciding SQL shape at compile time
- Detecting new chains mid‑run
- Preventing full loads

Treat the registry as **metadata**, not **orchestration**.

---

## 8. Specific Issues in the Current Implementation

### Issue 1: `run_query()` for chain detection

```jinja
{% set existing_chain_results = run_query(existing_chains_query) %}
```

This locks behavior to *previous run state*. It can never be fresh.

**Recommendation:** Remove compile‑time registry queries entirely.

---

### Issue 2: Incorrect registry availability logic

```jinja
{% if existing_chain_results | length > 0 %}
  {% set registry_available = true %}
{% endif %}
```

Registry existence ≠ registry having rows for a fact type.

This causes accidental full loads.

---

### Issue 3: `1=1` incremental predicate fallback

```jinja
if not registry_available:
  return "1=1"
```

This disables all pruning and can cause massive merges.

**Strong recommendation:** delete this logic.

---

## 9. Final Recommended Incremental Predicate (Simple & Safe)

```sql
incremental_predicates = [
  "dbt_internal_dest.block_date >= dateadd(day, -4, current_date())",
  "dbt_internal_dest.artemis_chain_id in (select distinct artemis_chain_id from dbt_internal_source)"
]
```

- No registry dependency
- No compile‑time queries
- Stable behavior
- Optional second predicate if target scan cost matters

---

## 10. Final Architecture Summary

**Do this:**
- Source logic determines full vs incremental per chain
- Target predicate is simple and stable
- Registry is observability only

**Do NOT do this:**
- Compile‑time registry control flow
- Post‑hook‑dependent logic in macros
- `1=1` safety fallbacks

If you want, the next step would be:
- simplifying `build_evm_union_all_sql` to ~40% of its current size
- deleting `existing_chain_ids` logic entirely
- keeping forced chains as the only override mechanism

That would make this system both faster and much harder to break.

