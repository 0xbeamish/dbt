# Review: Scalable dbt Architecture for Unified EVM Event Processing

## Executive Summary
The overall direction of the architecture is correct: unify schemas early, centralize logic, push chain- and event-awareness into metadata, and aggressively reduce expensive operations (UDFs, downstream scans) during incremental runs. However, at **multi‑billion‑row scale**, there are several structural risks that will cause unexpected full backfills, excessive CPU usage, and merge bottlenecks unless addressed.

This document outlines what is working well, what will break at scale, and concrete changes required to make the system truly future‑proof and operationally safe.

---

## What Is Working Well

### 1. Early Unification Is the Right Call
- Moving from per‑chain end‑to‑end pipelines to **early UNION ALL into a unified schema** is the correct architectural shift.
- This eliminates combinatorial dbt model explosion when adding chains or protocols.
- Gold‑layer schema enforcement is the right boundary for guarantees.

### 2. Chain‑Aware Incremental Logic
- New chain = full historical load
- Existing chain = incremental window
- Hash‑based change detection

This is the correct mental model and is far superior to naive date‑based incrementals.

### 3. UDF Cost Containment Strategy
The staged approach in `decoded_events` is strong in principle:
- Pre‑filter before UDF
- Cache downstream hashes
- Avoid repeated scans

This *will* materially reduce UDF cost when done correctly.

---

## Critical Scaling Problems (Must Fix)

### 1. Event Signature Awareness Is Windowed (This Will Break)

Currently:
- `existing_event_signatures` is derived **only from the last N days** of `decoded_events`.
- Same for `existing_chains`.

#### Failure Modes
- Rare events (monthly / quarterly) appear "new" repeatedly.
- Chains with low activity look "new" after quiet periods.
- This triggers **accidental full historical loads** for those events or chains.
- At billions of rows, this is a catastrophic failure mode.

#### Required Fix
Introduce a **persistent, unwindowed metadata table**:

**CORE.EVM.EVENT_SIGNATURES**
- `artemis_chain_id`
- `topic_0`
- `indexed_topic_count`
- `first_seen_block_date`
- `last_seen_block_date`

Maintain this incrementally from `fact_evm_events` or `decoded_events`.

All "new event" logic must anti‑join against this table — never against a lookback window.

---

### 2. Recomputing Hashes From Downstream Is Unnecessary CPU Burn

You currently recompute:
- `indexed_topic_count`
- `pre_enrichment_hash`

from downstream tables every run.

#### Required Fix
Persist these as physical columns in `decoded_events`:
- `indexed_topic_count`
- `pre_enrichment_hash`

This turns hash checks into cheap comparisons instead of repeated CPU work.

---

### 3. Tuple NOT IN Predicates Are Risky at Scale

Patterns like:
```sql
(e.topic_0, indexed_topic_count, artemis_chain_id) NOT IN (...)
```

Tend to generate poor plans in Snowflake as cardinality grows.

#### Required Fix
Use:
- `LEFT JOIN ... IS NULL`
- or `NOT EXISTS`

These are more predictable and optimizer‑friendly.

---

### 4. Merge Strategy Will Become a Bottleneck

At billion‑row scale, `MERGE` cost is dominated by **target scanning**, not source size.

Key question:
> Are historical events mutable beyond a short reorg window?

If **no** (common for blockchain data):
- Use append‑only inserts for new data
- Restrict merges to a small reorg window (e.g. last N days)
- Consider a separate corrections table if needed

If **yes**, then you must:
- Add aggressive target pruning (incremental predicates)
- Ensure clustering aligns perfectly with merge predicates

---

### 5. Clustering Order Needs to Match Query Reality

Current:
```jinja
cluster_by = ["artemis_chain_id", "block_date"]
```

If most queries filter by **date first**, then chain:
```text
[block_date, artemis_chain_id]
```

If most queries filter by **chain first**, then date:
```text
[artemis_chain_id, block_date]
```

Pick one deliberately and enforce it everywhere. At scale, this matters.

---

## Unified Events Model Observations

### UNION ALL Pattern Is Correct, But Still Manual
- Manually adding `UNION ALL` blocks is still operational friction.

#### Improvement
Drive the union from:
- a macro
- a var or seed listing enabled chains

Onboarding a chain should require **zero SQL edits** in the unified model.

### `SELECT *` Trade‑off
- Fine **only** if schema contracts are strictly enforced upstream.
- Any silent drift will corrupt downstream models.

Recommendation:
- Enforce contracts at gold‑per‑chain boundary
- Or explicitly select columns in a canonical order at the unification point

---

## UDF Change Detection: Add Versioning

Hashing decoded output works, but it is operationally dangerous.

A small UDF tweak can silently force massive reprocessing.

#### Required Improvement
Introduce an explicit:
```text
decode_version = 'v5.2.0'
```
Include it in:
- `source_row_hash`
- or as a separate column

This allows controlled backfills instead of surprise ones.

---

## Immediate Action Items (High Impact, Low Rewrite)

1. Create `CORE.EVM.EVENT_SIGNATURES` and stop using lookback windows for signature existence.
2. Persist `indexed_topic_count` and `pre_enrichment_hash` in `decoded_events`.
3. Replace tuple `IN / NOT IN` with joins or `NOT EXISTS`.
4. Restrict merges to reorg windows if data immutability allows.
5. Decide and standardize clustering order based on real query patterns.
6. Add explicit decode versioning to UDF hash logic.

---

## One Architectural Question That Determines Everything

**Do you truly need a single physical, multi‑billion‑row unified events table?**

If most queries are:
- chain + date range

Then an alternative often performs better:
- per‑chain physical tables
- unified **view** (or thin recent‑window table) on top

This preserves logical unification without making merges, clustering, and recovery unnecessarily expensive.

---

## Bottom Line

Your instincts are strong and the direction is right. But at the scale you’re targeting, **metadata persistence, not clever SQL, is what prevents catastrophic recomputes**.

Fix event signature tracking, reduce hash recomputation, and tame merges — and this design will scale cleanly into the tens of billions without operational pain.

