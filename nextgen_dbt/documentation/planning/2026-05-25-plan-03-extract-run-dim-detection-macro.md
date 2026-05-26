# Plan 03 — Extract `run_dim_detection` macro (consolidates inline decoded_events / token_transfers detection + `run_stablecoin_detection`)

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** none (internal refactor, no behavior change).
**Blocks:** Plan 04 (`run_upstream_change_detection` borrows the same shape).

---

## Executive summary

Three call sites in the EVM facts pipeline implement the same watermark-driven SCD2 detection algorithm:

1. **`fact_evm_decoded_events.sql:53–220`** — inline ~170 lines. Detects new/changed `gold_events_metadata` entries since AB watermark.
2. **`fact_evm_token_transfers.sql:106–220`** — inline ~115 lines. Same algorithm but filtered to `event_category = 'token_transfer'` and with an orphan-detection appendage.
3. **`nextgen_dbt/macros/incremental/run_stablecoin_detection.sql`** (~80 lines) — already extracted as a macro for the cube layer, but uses a different dim (`gold_protocol_contracts`), different output-hash, no orphan handling.

The three implementations diverge in non-essential ways (parameter shape, log format, output-hash columns) but share the same core: read watermark → ratio rebuild guard → safety cap → fetch entries → emit to bridge. The divergence is copy-paste drift, not real semantic difference.

Goal: extract a single `run_dim_detection` macro that subsumes all three call sites. Migrate the two inline implementations + `run_stablecoin_detection` to the new primitive. Net result: ~365 lines of duplicated detection logic → ~120 lines of macro + 3 thin call sites.

---

## How it works today — the three implementations side by side

### Common skeleton (all three implementations)

```
1. Get watermark
   SELECT COALESCE(MIN(synced_through_ts), '1970-01-01')
   FROM CORE.REGISTRY.metadata_recency
   WHERE dimension_name = <D> AND consumer_model = <C>
     AND synced_through_ts > '1970-01-01'
     [AND chain IN <only_run>]

2. If watermark = epoch: skip detection (new chains only — chain detection handles them)

3. Count check (ratio rebuild guard + safety cap)
   SELECT COUNT(*), (SELECT COUNT(*) FROM <dim> WHERE is_current) AS total
   FROM <dim>
   WHERE is_current AND effective_start_ts > watermark
     [AND <dim_filter>]
     [AND <output_hash_not_exists>]

4. If detected_count > total * 0.5: skip (rebuild detected)
   If detected_count > safety_cap: skip (too many)

5. Fetch entries
   SELECT <bridge_columns> FROM <dim>
   WHERE is_current AND effective_start_ts > watermark
     [AND <dim_filter>]
     [AND <output_hash_not_exists>]

6. Append to Jinja list + create bridge
```

### Per-call-site variations

| Aspect | decoded_events (inline) | token_transfers (inline) | run_stablecoin_detection (macro) |
|--------|-------------------------|--------------------------|-----------------------------------|
| `consumer_model` arg | `'decoded_events'` | `'token_transfers'` | passed via arg |
| `dimension_name` | `'events_metadata'` | `'events_metadata'` | `'stablecoin_contracts'` |
| `dim` (FQN) | `gold_events_metadata` | `gold_events_metadata` | `gold_protocol_contracts` |
| `dim_filter` | (none) | `event_category = 'token_transfer'` | `asset_class = 'stablecoin'` |
| Bridge columns | `(topic_zero, indexed_topic_count)` | `(topic_zero, indexed_topic_count)` | `(contract_address)` |
| Output-hash suppression | `event_metadata_output_hash_not_exists(..., ['event_name', 'event_info::varchar'])` | `event_metadata_output_hash_not_exists(..., ['event_name', 'event_subtype'], event_category='token_transfer')` | (none — relies on transition-based detection via SCD2 prior-version LEFT JOIN) |
| Ratio guard threshold | `> 0.5` (50%) | `> 0.5` | `> 0.5` |
| Safety cap | `> 10000` | `> 10000` | `> 10000` |
| Orphan detection follow-up | (no) | YES (lines 202–219) | (no) |
| Bridge macro | `create_detected_events_bridge` | `create_detected_events_bridge` | `create_stablecoin_detection_bridge` |
| Detection-summary log | open-coded inline (lines 224–270) | open-coded inline (lines 224–270, slightly different format) | open-coded inside run_stablecoin_detection |

The variations are all parameter-shaped. Nothing in the algorithm is genuinely different across the three.

---

## Proposed design

### Macro signature

```jinja
{% macro run_dim_detection(
    consumer_model,
    dimension_name,
    dim_ref,
    bridge_table,
    bridge_columns,                 {# list of column names emitted from dim #}
    bridge_create_macro=none,       {# defaults to create_session_bridge once Plan 05 lands #}
    dim_filter=none,                {# e.g. 'event_category = \'token_transfer\'' #}
    output_hash_columns=none,       {# e.g. ['event_name', 'event_subtype'] — calls event_metadata_output_hash_not_exists #}
    transition_detection=false,     {# enables SCD2 LEFT JOIN prior-version trick used by stablecoin detection #}
    transition_columns=none,        {# e.g. ['asset_class'] — for transition detection #}
    rebuild_threshold=0.5,
    safety_cap=10000,
    only_run_chains=[],
    enable_var,                     {# REQUIRED — name of the gating var, e.g. 'enable_event_detection' #}
    log_header=none,                {# defaults to consumer_model.upper() #}
    detect_orphans=false,           {# enables the orphan-detection follow-up #}
    orphan_filter=none              {# e.g. 'event_category = \'token_transfer\'' for the prev side of the SCD2 join #}
) %}
```

Output: returns `none`. Side effects: populates Jinja variables (read via `varargs` pattern, OR returns a dict the caller assigns), creates the bridge, emits the detection-summary log block.

**Output mechanism — DECIDED: list-by-reference + return dict (hybrid).** The macro both mutates caller-passed lists AND returns a small dict for logging/status. This is the canonical contract:

```jinja
{# Caller initializes mutable lists #}
{% set detected_events = [] %}
{% set orphan_ids = [] %}

{# Macro mutates the lists AND returns a status dict #}
{% set status = run_dim_detection(
    consumer_model='decoded_events',
    dimension_name='events_metadata',
    dim_ref=ref('gold_events_metadata'),
    bridge_table='_de_detected_events',
    bridge_columns=['topic_zero', 'indexed_topic_count'],
    output_hash_columns=['event_name', 'event_info::varchar'],
    enable_var='enable_event_detection',
    only_run_chains=only_run_chains,
    detected_list=detected_events,    {# mutated in-place: .append per detected item #}
    orphan_list=orphan_ids,           {# mutated in-place: .append per orphan event_id #}
    detect_orphans=false
) %}

{# status keys: skip_reason, detected_count, total_dim_count, distinct_ts_count, synced_through, orphan_count #}
{# Pass status to emit_detection_summary (Plan 07) or inspect inline. #}
```

**Why hybrid:**
- List-by-ref is required for compatibility with the parse-time-locked `incremental_predicates` config — the detected items must populate a Jinja list before the macro returns. This matches the existing `apply_metrics_chain_presence_detection` pattern (it mutates `fully_backfill_chains` via `.append()` per `nextgen_dbt/macros/incremental/apply_metrics_chain_presence_detection.sql:81-90`).
- The status dict gives callers a clean handle for logging without each caller manually tracking the same fields.

**Anti-pattern (do NOT do this):** calling `run_dim_detection(...)` without `detected_list=...` and then trying to read the detected items from the returned dict. The dict is for logging metadata only; the actual items always come through the list.

**Mandatory macro-level docstring (review feedback 2026-05-25):** the `detected_list` / `orphan_list` parameters mutate caller-passed Jinja lists in place via `.append()`. This is the same pattern as `apply_metrics_chain_presence_detection` and is load-bearing for the parse-time `incremental_predicates` lockout — but it's an easy footgun if a future caller passes a list they also reference elsewhere. **The macro source file MUST carry the following docstring at the top:**

```jinja
{# ============================================================
   CONTRACT — MUTATION SEMANTICS

   This macro mutates caller-passed Jinja lists IN PLACE via
   `.append()`:
     - `detected_list` (always)
     - `orphan_list` (when detect_orphans=true)

   Callers MUST pass dedicated, single-use lists. Passing a list
   that is also bound to another variable (or one that flows into
   another macro that ALSO mutates it) will result in cross-talk
   and silent data corruption.

   Pattern lock test: `macros/tests/test_apply_metrics_chain_presence_detection.sql`
   (covers the same mutation contract for chain-presence detection).

   This is identical in spirit to the warning in
   apply_metrics_chain_presence_detection.sql:30-40 — if you change
   the contract here, also update that macro's contract and the lock
   test, and update nextgen_dbt/CLAUDE.md.
   ============================================================ #}
```

The docstring is not optional — it's the difference between "spec-level constraint" and "load-bearing macro contract." Without it, the constraint is invisible to anyone who finds the macro by grep instead of by plan reference.

### Detection-summary logging

Extract the log block (decoded_events lines 224–270) into a partner macro:

```jinja
{% macro emit_detection_summary(
    model_label,
    only_run_chains=[],
    detected_new_chains=[],
    detected_items=[],
    skip_reason=none,
    detected_count=0,
    total_dim_count=0,
    distinct_ts=0,
    synced_through=none,
    orphan_count=0,
    backfill_chains=[],
    backfill_events=[],
    backfill_contracts=[],
    enable_chain_detection=true,
    enable_event_detection=false
) %}
```

This is part of Plan 07 ("glue macros"). For Plan 03's scope, leave the log block open-coded in callers if Plan 07 hasn't landed; refactor once it has.

### Output-hash macro generalization

`event_metadata_output_hash_not_exists` (`nextgen_dbt/macros/evm/event_metadata_output_hash_not_exists.sql:53`) is named specifically for the events dim and hardcodes `artemis_event_id` as the SCD2 dim key. Generalize to:

```jinja
{% macro dim_output_hash_not_exists(
    dim_ref,
    synced_through,
    output_columns,           {# e.g. ['event_name', 'event_info::varchar'] #}
    dim_key_columns,          {# e.g. ['artemis_event_id'] for events;
                                 ['artemis_chain_id', 'contract_address'] for protocol_contracts #}
    dim_filter=none,          {# e.g. "event_category = 'token_transfer'" #}
    curr_alias='curr'
) %}
    AND NOT EXISTS (
        SELECT 1
        FROM {{ dim_ref }} prev
        WHERE
        {%- for key_col in dim_key_columns %}
            prev.{{ key_col }} = {{ curr_alias }}.{{ key_col }}{{ ' AND' if not loop.last }}
        {%- endfor %}
        AND prev.is_current = FALSE
        AND prev.effective_end_ts >= '{{ synced_through }}'
        AND prev.effective_end_ts < to_timestamp_ntz('9999-12-31')
        {%- if dim_filter %}
        AND ({{ dim_filter }})
        {%- endif %}
        AND MD5(concat_ws('|',
        {%- for col in output_columns %}
            coalesce({{ col }}, ''){{ ',' if not loop.last }}
        {%- endfor %}
        )) =
        (SELECT MD5(concat_ws('|',
        {%- for col in output_columns %}
            coalesce({{ curr_alias }}.{{ col }}, ''){{ ',' if not loop.last }}
        {%- endfor %}
        )))
    )
{% endmacro %}
```

The composite-key form (`dim_key_columns` as list) covers both single-key dims (events, `['artemis_event_id']`) and multi-key dims (protocol_contracts, `['artemis_chain_id', 'contract_address']`) uniformly.

**Backwards compatibility:** keep `event_metadata_output_hash_not_exists` as a one-line wrapper:

```jinja
{% macro event_metadata_output_hash_not_exists(synced_through, output_columns, event_category=none) %}
    {{ dim_output_hash_not_exists(
        ref('gold_events_metadata'),
        synced_through,
        output_columns,
        dim_key_columns=['artemis_event_id'],
        dim_filter=(("event_category = '" ~ event_category ~ "'") if event_category else none)
    ) }}
{% endmacro %}
```

Existing callers in `fact_evm_decoded_events.sql:192` and `fact_evm_token_transfers.sql:160` continue to work unchanged.

### Migration: three call sites, three diffs

#### decoded_events

Today (`fact_evm_decoded_events.sql:53–220` paraphrased):

```jinja
{% set detected_event_topics = [] %}
{% set detected_new_chains = [] %}
{% if is_incremental() and needs_model_build() %}
  {{ set_detection_warehouse('NEXTGEN_EVM_XL') }}
  {# chain detection unchanged #}
  {% if enable_event_detection %}
    {# ~120 lines of inline detection #}
  {% endif %}
{% endif %}
```

After:

```jinja
{% set detected_event_topics = [] %}
{% set detected_new_chains = [] %}
{% if is_incremental() and needs_model_build() %}
  {{ set_detection_warehouse('NEXTGEN_EVM_XL') }}
  {# chain detection unchanged #}
  {{ run_dim_detection(
      consumer_model='decoded_events',
      dimension_name='events_metadata',
      dim_ref=ref('gold_events_metadata'),
      bridge_table='_de_detected_events',
      bridge_columns=['topic_zero', 'indexed_topic_count'],
      output_hash_columns=['event_name', 'event_info::varchar'],
      enable_var='enable_event_detection',
      only_run_chains=only_run_chains,
      detected_list=detected_event_topics,
      log_header='DECODED EVENTS'
  ) }}
{% endif %}
```

Replaces ~120 lines with ~12.

#### token_transfers

Same diff as decoded_events, plus:
- `dim_filter='event_category = \'token_transfer\''`
- `output_hash_columns=['event_name', 'event_subtype']`
- `detect_orphans=true, orphan_filter='event_category = \'token_transfer\''`

Replaces ~115 lines with ~14.

#### Cubes (existing `run_stablecoin_detection`)

`run_stablecoin_detection` becomes a thin wrapper that delegates to `run_dim_detection`:

```jinja
{% macro run_stablecoin_detection(consumer_model, bridge_table_name, log_header) %}
    {{ run_dim_detection(
        consumer_model=consumer_model,
        dimension_name='stablecoin_contracts',
        dim_ref=ref('gold_protocol_contracts'),
        bridge_table=bridge_table_name,
        bridge_columns=['contract_address'],
        dim_filter='asset_class = \'stablecoin\'',
        transition_detection=true,
        transition_columns=['asset_class'],
        enable_var='enable_stablecoin_detection',
        only_run_chains=var('only_run_chains', []),
        log_header=log_header
    ) }}
{% endmacro %}
```

Existing cube call sites don't need changes — `run_stablecoin_detection(...)` keeps the same signature.

---

## Migration plan

| Step | Action | Notes |
|------|--------|-------|
| 1 | Implement `run_dim_detection` in `nextgen_dbt/macros/incremental/run_dim_detection.sql`. Cover all parameters in the signature above. | Mirror the existing inline implementations exactly — no behavior changes. |
| 2 | Implement `dim_output_hash_not_exists` (generalized) and keep `event_metadata_output_hash_not_exists` as a thin backwards-compatible alias. | Optional but cleaner. |
| 3 | Add unit tests at `nextgen_dbt/macros/tests/test_run_dim_detection.sql` — enumerated matrix below. **Commit the test file in the same PR as the macro itself, not as a follow-up.** Reviewers should refuse to merge the macro without its test matrix. | All key branches. |
| 4 | Migrate `fact_evm_decoded_events.sql` to call `run_dim_detection`. Diff: 120 → 12 lines. | Compare compiled SQL before/after to verify byte-identical except for whitespace. |
| 5 | Migrate `fact_evm_token_transfers.sql` to call `run_dim_detection` (with `detect_orphans=true`). Diff: 115 → 14 lines. | Same byte-identical check. |
| 6 | Rewrite `run_stablecoin_detection` as a thin wrapper around `run_dim_detection`. Cube call sites unchanged. | |
| 7 | Run the full nextgen_dbt model + test suite in dev (`--target dev`). Confirm no failures. | |
| 8 | Stage rollout in prod with `enable_event_detection=true` for one cycle. Confirm bridge populates identically (Snowflake `QUERY_HISTORY` row counts). | |
| 9 | Update `nextgen_dbt/models/core/evm/CLAUDE.md` "Detection System" section to reference the new macro. | |
| 10 | Delete the inline detection blocks from `fact_evm_decoded_events.sql` and `fact_evm_token_transfers.sql`. | Step 4/5 already do this implicitly; this is the verification pass. |

---

## Unit test matrix (concrete)

Each case asserts a property of the emitted SQL or the returned `status` dict. The macro under test is `run_dim_detection`.

| # | Scenario | Setup | Assertion |
|---|----------|-------|-----------|
| 1 | Disabled-var skip | `enable_var='enable_event_detection'`, var not set | Empty bridge created; `status.skip_reason = 'disabled'`; no detection queries fire. |
| 2 | Epoch watermark skip | Watermark = `'1970-01-01'` | Empty bridge created; `status.skip_reason = 'epoch'`; no ratio/cap queries fire. |
| 3 | No changes detected | Watermark > epoch, count query returns 0 | Empty bridge; `status.detected_count = 0`; no fetch query fires. |
| 4 | Normal detection | Count returns 5; total_dim_count = 100 | Bridge populated with 5 items; `status.detected_count = 5`; `detected_list` has length 5. |
| 5 | Ratio rebuild guard fires | Count = 60, total_dim_count = 100 (60% changed) | Empty bridge; `status.skip_reason = 'dim_rebuild'`. |
| 6 | Safety cap fires | Count = 15,000 (under ratio guard but > cap) | Empty bridge; `status.skip_reason = 'too_many'`. |
| 7 | Dim filter applied | `dim_filter="event_category = 'token_transfer'"`; mock dim has both token_transfer and non-token rows | Detected list only contains token_transfer rows. |
| 8 | Output-hash suppression | `output_hash_columns=['event_name', 'event_subtype']`; mock SCD2 prev/curr have identical hashes | Detected list excludes the suppressed rows. |
| 9 | Transition detection (stablecoin pattern) | `transition_detection=true, transition_columns=['asset_class']`; mock has additive transition to stablecoin | Detected list includes the transition rows. |
| 10 | Orphan detection (token_transfers pattern) | `detect_orphans=true, orphan_filter="event_category = 'token_transfer'"` | `orphan_list` populated with reclassified `artemis_event_id` values; `status.orphan_count > 0`. |
| 11 | `only_run_chains` with mixed epoch/non-epoch | Watermark = epoch for ethereum, > epoch for base; `only_run_chains=['ethereum', 'base']` | Detection runs against base only; ethereum falls through to chain-presence path. |
| 12 | Composite dim key (protocol_contracts) | `dim_key_columns=['artemis_chain_id', 'contract_address']` | NOT EXISTS subquery joins on both columns. |
| 13 | Backwards-compat wrapper | Call `event_metadata_output_hash_not_exists(...)` with old signature | Emits identical SQL to the new `dim_output_hash_not_exists(...)` invocation. |
| 14 | Empty output_hash_columns | `output_hash_columns=[]` | Suppression clause is omitted (no NOT EXISTS); detection counts all changes. |
| 15 | Detection on dim with no `is_current` column | (defensive) | Macro raises a compiler error explaining the dim must support SCD2. |

## Acceptance criteria

1. `nextgen_dbt/macros/incremental/run_dim_detection.sql` exists and compiles.
2. Unit tests cover every branch (epoch skip, ratio guard, safety cap, normal, dim filter, output hash, transition, orphan).
3. `fact_evm_decoded_events.sql` Phase 1b is reduced to a single `run_dim_detection(...)` call (plus chain detection, which stays).
4. `fact_evm_token_transfers.sql` Phase 1b is reduced similarly + `detect_orphans=true`.
5. `run_stablecoin_detection.sql` is a thin wrapper that delegates to `run_dim_detection`.
6. Compiled SQL for decoded_events and token_transfers is byte-identical (modulo whitespace) before and after migration. Verify via `diff` on compiled output in `target/compiled/`.
7. No regressions in the full nextgen_dbt test suite.
8. No regressions in parity tests for the supply cubes (which use `run_stablecoin_detection`).
9. Per `nextgen_dbt/models/core/evm/CLAUDE.md` "Expected Query Sequence", the production query chain is unchanged for both models.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/macros/incremental/run_dim_detection.sql` (NEW) | Core macro implementation. |
| `nextgen_dbt/macros/incremental/run_stablecoin_detection.sql` | Rewritten as thin wrapper. |
| `nextgen_dbt/macros/evm/dim_output_hash_not_exists.sql` (NEW or rename of `event_metadata_output_hash_not_exists.sql`) | Generalized output-hash macro. |
| `nextgen_dbt/macros/evm/event_metadata_output_hash_not_exists.sql` | If kept, becomes backwards-compat alias. |
| `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql` | Phase 1b inline detection replaced by macro call. |
| `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql` | Same. |
| `nextgen_dbt/macros/tests/test_run_dim_detection.sql` (NEW) | Unit-test matrix. |
| `nextgen_dbt/models/core/evm/CLAUDE.md` | "Detection System" section updated. |
| `nextgen_dbt/CLAUDE.md` | "Detection System" section updated to reference new macro. |

---

## Open implementation choices

1. **Output mechanism (list-by-ref vs return-dict).** Plan recommends list-by-ref for consistency with `apply_metrics_chain_presence_detection`. Implementer may prefer return-dict for cleanliness — fine as long as every call site uses it consistently.
2. **`event_metadata_output_hash_not_exists` rename.** Either rename to `dim_output_hash_not_exists` (cleaner) or keep both names (backwards-compat for any external callers).
3. **Bridge create vs caller-create.** The macro could create the bridge directly (less boilerplate) or leave bridge creation to the caller (more flexibility). Recommendation: macro creates the bridge, since every existing call site does so immediately after detection.
4. **Orphan detection's home.** Today the orphan query lives inline in token_transfers Phase 1b only — decoded_events does NOT have it (no `event_category` filter ⇒ no orphans by definition). Plan keeps it inside `run_dim_detection` with a flag. Alternative: separate `run_orphan_detection` macro. Recommendation: keep flag, since orphan detection is conceptually part of "dim detection" — the watermark + ratio guard are shared. The orphan branch's SQL (replicating `fact_evm_token_transfers.sql:202–214` with `dim_key_columns` parameterized):

   ```sql
   SELECT DISTINCT
       {%- for col in dim_key_columns -%}
       prev.{{ col }}{{ ',' if not loop.last }}
       {%- endfor %}
   FROM {{ dim_ref }} prev
   INNER JOIN {{ dim_ref }} curr
       ON
       {%- for col in dim_key_columns %}
       prev.{{ col }} = curr.{{ col }}
       {%- if not loop.last %}AND{% endif %}
       {%- endfor %}
       AND curr.is_current = TRUE
   WHERE ({{ orphan_filter }})       -- e.g. "prev.event_category = 'token_transfer'"
     AND NOT ({{ orphan_filter | replace('prev.', 'curr.') }})
     AND prev.is_current = FALSE
     AND prev.effective_end_ts > '{{ synced_through }}'
     AND prev.effective_end_ts < to_timestamp_ntz('9999-12-31')
   ```
5. **Per-call output-hash logic for transitions.** The stablecoin detection's "transition" pattern (SCD2 LEFT JOIN prior version where `asset_class` changed) is structurally different from the events output-hash NOT EXISTS pattern. Plan exposes both via `output_hash_columns` and `transition_detection`/`transition_columns`. Implementer may prefer to unify them into a single hash-based mechanism — fine, but harder to validate equivalence with existing behavior.

---

## Out of scope

- Migrating SVM/MOVEVM/NEARVM-side detection (those use `run_stablecoin_detection` already, get the migration for free via Step 6).
- Changing detection semantics — this is a pure refactor.
- Changing the bridge schema or creation logic (that's Plan 05).
- The chain-presence detection in `apply_metrics_chain_presence_detection` — different macro, different purpose.

---

## Risks

| Risk | Mitigation |
|------|------------|
| Compiled SQL diverges in subtle ways (e.g., whitespace, comment formatting) and breaks query caching | Use `dbt compile` + `diff` to verify byte-identical SQL pre/post. |
| Output mechanism (list-by-ref) breaks if caller doesn't pre-initialize the list | Macro asserts the list is passed; raises compiler error if not. |
| Orphan detection inside the macro is harder to test in isolation | Unit-test matrix in Step 3 covers the orphan branch explicitly. |
| Cube parity tests catch nothing because the migration is byte-identical | Acceptable — that's the proof of correctness. |
| Implementer extends the macro with new params not in the spec | Acceptable — log the addition, update tests. |

---

## Related

- Parent: #5146
- Sibling: Plan 04 — `run_upstream_change_detection` (different primitive, same shape).
- Sibling: Plan 07 — `emit_detection_summary` glue macro.
- Reference: `nextgen_dbt/macros/incremental/run_stablecoin_detection.sql` (the existing precedent).
- Reference: `nextgen_dbt/models/core/evm/CLAUDE.md` "Detection System" + "Parse-Time vs Execute-Time" + "Inequality operators matter".
