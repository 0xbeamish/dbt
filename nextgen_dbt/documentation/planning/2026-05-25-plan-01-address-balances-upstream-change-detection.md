# Plan 01 — `fact_evm_address_balances`: upstream-change detection + watermark + orphan propagation

> **Not for autonomous completion — human implementation required.**

**Status:** Specification, not yet executed.
**Parent:** #5146
**Depends on:** Plan 04 (`run_upstream_change_detection` primitive) — *can be implemented inline first and refactored to the primitive when Plan 04 lands.*
**Blocks:** Plan 02 (supply cubes need the same machinery one hop downstream).

---

## Executive summary

`fact_evm_address_balances` is the only fact in the `fact_evm_events → … → cubes` chain that has **no detection of upstream changes**. Its Phase 1b detection block only finds *new chains*. The consequences:

1. When `fact_evm_token_transfers` runs its orphan cleanup post-hook (`cleanup_orphan_token_transfers`) and DELETEs reclassified rows from historical dates, address_balances keeps the now-incorrect cumulative balance forever.
2. When upstream dim changes cause `fact_evm_token_transfers` to backfill historical (chain, contract, date) tuples with new or modified rows, address_balances only catches it inside the 3-day lookback window.
3. There is no watermark in `CORE.REGISTRY.METADATA_RECENCY` for `consumer_model='address_balances'`, so downstream supply cubes have no signal that AB is fresh.

This plan adds the missing detection + watermarking. The mechanism mirrors how `fact_evm_token_transfers` detects upstream dim changes (event detection + bridge + pred filter + post-hook watermark advance) but adapted to AB's grain.

---

## How it works today

Code references all point to `nextgen_dbt/models/core/evm/fact_evm_address_balances.sql` unless noted otherwise.

### Phase 1a (lines 24–34): variable initialization
Reads `lookback_days`, `fully_backfill_chains`, `fully_backfill_contracts`, `fully_backfill_addresses`, `only_run_chains`. Standard. Same as `fact_evm_token_transfers.sql:38–50`.

### Phase 1b (lines 36–61): chain detection ONLY

```jinja
{% if is_incremental() and needs_model_build() %}
    {{ set_detection_warehouse('NEXTGEN_EVM_LARGE') }}

    {%- set existing_chains_query -%}
        SELECT DISTINCT chain FROM {{ this }}
    {%- endset -%}
    {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

    {%- set source_chains_query -%}
        SELECT DISTINCT chain FROM {{ ref('fact_evm_token_transfers') }}
        WHERE block_date >= DATEADD(day, -{{ lookback_days }}, SYSDATE()::date)
        ...
    {%- endset -%}
    {%- set source_chains = run_query(source_chains_query).columns[0].values() -%}

    {%- for chain_name in source_chains -%}
        {%- if chain_name not in existing_chains -%}
            {%- do detected_new_chains.append(chain_name) -%}
            {%- do fully_backfill_chains.append(chain_name) -%}
        {%- endif -%}
    {%- endfor -%}
{% endif %}
```

That is the **entire** detection surface. There is no:
- Watermark lookup against `CORE.REGISTRY.METADATA_RECENCY`
- Dim/SCD2 detection (no equivalent of `enable_event_detection`)
- Orphan detection (no equivalent of `cleanup_orphan_token_transfers`)
- Output-hash suppression
- Post-hook watermark advance

### Phase 1c (lines 63–73): existing bridge

```jinja
{{ create_backfill_targets_bridge(
    '_ab_backfill_targets',
    fully_backfill_chains,
    fully_backfill_contracts,
    fully_backfill_addresses
) }}
```

This bridge is populated only from manual `--vars` (+ auto-detected new chains via Phase 1b). It is **never** populated by upstream-change detection.

### Phase 1e (lines 102–121): config block

Post-hooks **today**: only `"{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"`. **No `update_metadata_recency` call** — AB has no row in `CORE.REGISTRY.METADATA_RECENCY`. This plan adds two `update_metadata_recency` post-hooks (one per detection source — see "Post-hooks: two new `update_metadata_recency` calls" below).

### Compare: `fact_evm_token_transfers.sql:38–284` does all of the above

- Phase 1b lines 107–220: watermark lookup, dim-change detection (gated by `enable_event_detection`), ratio-based rebuild guard, output-hash suppression via `event_metadata_output_hash_not_exists`, orphan detection
- Phase 1c lines 277–283: bridge + `_tt_pre_run_recency` bridge for post-hook order independence
- Phase 1e lines 309–313: post-hooks `cleanup_orphan_token_transfers`, `set_clustering_key`, `update_metadata_recency('events_metadata', 'token_transfers', …, enable_var='enable_event_detection')`

AB has none of this. That is the gap.

---

## Where this breaks (concrete scenarios)

### Scenario A: event reclassified away from `token_transfer`

1. Day T: an SCD2 update in `gold_events_metadata` flips a topic from `event_category='token_transfer'` to `event_category='other'`. Affects 200,000 historical rows in `fact_evm_token_transfers` spanning 18 months on 4 chains.
2. Day T+1: `fact_evm_token_transfers` runs with `enable_event_detection=true`. Orphan detection (`fact_evm_token_transfers.sql:202–219`) catches the reclassified `artemis_event_id`. Post-hook `cleanup_orphan_token_transfers` DELETEs the 200k rows.
3. Day T+1: `fact_evm_address_balances` runs. Its Phase 1b notices nothing — no watermark, no dim awareness. Its 3-day lookback re-pulls the last 3 days of `fact_evm_token_transfers`, which is now missing those rows for the last 3 days only. Historical rows in AB for the 18-month window are **never recomputed**.
4. The affected addresses now have permanently-wrong cumulative balances. The `prior_balance_raw` carry-forward at `fact_evm_address_balances.sql:196–216` reads `{{ this }}` and uses the wrong number forever — so the error compounds into all future incrementals.

### Scenario B: contract added to `protocol_contracts` with `asset_class='stablecoin'`

1. Day T: a new USDC variant on a chain is classified as stablecoin. Its existing historical token_transfers (already in `fact_evm_token_transfers`) are now relevant to the supply cube.
2. Day T+1: `fact_evm_token_transfers` runs. Its `enable_event_detection` flow handles event-level reclassifications but not contract-level classification changes from `gold_protocol_contracts` — those are downstream-only (view-resolved on the enriched view).
3. Day T+1: `fact_evm_address_balances` runs. Sees no change. Historical balances for that contract are correct (because token_transfers has them and they haven't changed), but the absence of a watermark means downstream cubes can't know AB is current.

This scenario is less severe than A (balances are right) but reveals the secondary gap: even when AB is correct, cubes have no fresh-data signal.

### Scenario C: lookback-window misses an upstream backfill

1. Day T: someone manually runs `dbt run -s fact_evm_token_transfers --vars '{"fully_backfill_chains": ["base"]}'`. Base's full history in token_transfers is rewritten.
2. Day T+1: AB runs with default 3-day lookback. Pulls only the last 3 days of token_transfers for base. The other 18 months of base history in AB is now inconsistent with token_transfers.
3. Operator has to know to also run `dbt run -s fact_evm_address_balances --vars '{"fully_backfill_chains": ["base"]}'`. Manual coordination.

---

## Proposed design

AB adopts the watermark + bridge + post-hook idiom that decoded_events and token_transfers already use, with three sources feeding a single bridge table.

### High-level diagram

```
┌─ Phase 1b detection (NEW) ────────────────────────────────────────┐
│                                                                    │
│   Source 1: token_transfers data changes                          │
│     • Watermark: CORE.REGISTRY.metadata_recency                   │
│       (dimension_name='token_transfers_data',                     │
│        consumer_model='address_balances')                         │
│     • Detect: rows in fact_evm_token_transfers where              │
│       last_processed_at > AB_watermark                            │
│     • Emit:  (artemis_chain_id, contract_address, block_date)     │
│                                                                    │
│   Source 2: events_metadata reclassifications (orphan propagation)│
│     • Watermark: CORE.REGISTRY.metadata_recency                   │
│       (dimension_name='events_metadata',                          │
│        consumer_model='address_balances')                         │
│     • Detect: artemis_event_ids reclassified AWAY from            │
│       'token_transfer' (mirrors token_transfers' orphan query     │
│       at fact_evm_token_transfers.sql:202–214)                    │
│     • For each orphan: query upstream fact_evm_events to find     │
│       affected (chain, contract_address, block_date) tuples       │
│     • Emit:  (artemis_chain_id, contract_address, block_date)     │
│                                                                    │
│   Source 3: manual --vars (existing)                              │
│     • fully_backfill_chains, fully_backfill_contracts,            │
│       fully_backfill_addresses                                    │
│     • Emit:  (backfill_type, backfill_value) — existing shape     │
│                                                                    │
│   All three feed: _ab_upstream_changes bridge                     │
└───────────────────────────────────────────────────────────────────┘
                                  │
                                  ▼
┌─ CTE filter consumer ─────────────────────────────────────────────┐
│  build_ab_cte_filter — extend to UNION the bridge's tuple-based   │
│  scope into the existing chain/contract/address OR-clauses        │
└───────────────────────────────────────────────────────────────────┘
                                  │
                                  ▼
┌─ Pred filter consumer ────────────────────────────────────────────┐
│  build_ab_pred_filter — extend identically                        │
└───────────────────────────────────────────────────────────────────┘
                                  │
                                  ▼
┌─ Post-hooks (NEW) ────────────────────────────────────────────────┐
│  update_metadata_recency('token_transfers_data', 'address_balances',│
│                          'GOLD.EVM.TOKEN_TRANSFERS', …,           │
│                          enable_var='enable_token_transfers_change_detection')│
│  update_metadata_recency('events_metadata', 'address_balances',   │
│                          'GOLD.EVENTS_METADATA.events', …,        │
│                          enable_var='enable_event_detection')     │
└───────────────────────────────────────────────────────────────────┘
```

### Required schema change: add `last_processed_at` to `fact_evm_token_transfers`

`fact_evm_token_transfers` already carries `ingested_at` (inherited from upstream `fact_evm_decoded_events`). On a delete+insert backfill, `ingested_at` is the *original* ingestion time, not the time of the re-insert. So `ingested_at` cannot drive change detection for AB.

Add a new column:

```sql
md_processed_at timestamp_ntz  -- set to current_timestamp() at INSERT time
```

In `fact_evm_token_transfers.sql:424–464` (`final_transfers` CTE), add:

```sql
final_transfers as (
    select
        st.chain,
        ...
        st.ingested_at,
        md5(...) as source_row_hash,
        current_timestamp() as md_processed_at  -- NEW
    from standardized_transfers st
)
```

**Why `md_processed_at` not `processed_at`:** the `md_` prefix marks it as pipeline metadata (mirrors `md5` hash columns elsewhere). `processed_at` would collide with the operator expectation that the column reflects upstream ingestion time.

**Backfill on rollout:** because the column is set at INSERT time, the first deployment must either:
- (a) `--full-refresh` `fact_evm_token_transfers` once with `--vars '{"allow_full_refresh_evm_token_transfers": true}'` (multi-hour, multi-TB), OR
- (b) one-time `UPDATE fact_evm_token_transfers SET md_processed_at = current_timestamp() WHERE md_processed_at IS NULL` — fills existing rows with a single timestamp, after which incrementals naturally maintain it.

**Recommendation: option (b).** AB's first detection run after rollout will see "everything changed since `<rollout_time>`" — the bridge will be huge for one cycle. Mitigation: set the AB watermark to `<rollout_time>` immediately after the UPDATE so the first AB run sees an empty bridge, then let normal incremental cycle take over.

### Watermarks: two new rows per chain in `CORE.REGISTRY.METADATA_RECENCY`

For every chain present in `fact_evm_token_transfers`:

| dimension_name | consumer_model | chain | synced_through_ts (initial) |
|----------------|----------------|-------|-----------------------------|
| `token_transfers_data` | `address_balances` | ethereum | `1970-01-01` |
| `token_transfers_data` | `address_balances` | base | `1970-01-01` |
| … | … | … (one row per chain) | … |
| `events_metadata` | `address_balances` | ethereum | `1970-01-01` |
| `events_metadata` | `address_balances` | base | `1970-01-01` |
| … | … | … (one row per chain) | … |

`int_metadata_recency` (`nextgen_dbt/models/registries/int_metadata_recency.sql`) is the canonical writer. This plan extends it to include the new (dimension_name, consumer_model) pairs.

The `'1970-01-01'` epoch sentinel ensures the very first AB run after rollout falls through to the existing lookback-only path (epoch chains skip dim detection — see `fact_evm_decoded_events.sql:158–169` for the precedent). The post-hook will then advance the watermark normally.

### Bridge: `_ab_upstream_changes` (replaces `_ab_backfill_targets`)

Today: `(backfill_type VARCHAR, backfill_value VARCHAR)` — three logical scopes (chain, contract, address) packed into a string-typed bridge.

Tomorrow: still supports those three for manual operator scopes, **plus** a tuple-grained source-change scope:

```sql
CREATE OR REPLACE TEMPORARY TABLE _ab_upstream_changes (
    -- existing manual-scope rows
    backfill_type     VARCHAR,   -- 'chain' | 'contract' | 'address' | 'tuple'
    backfill_value    VARCHAR,   -- chain name | contract address | wallet address | NULL when tuple
    -- new tuple-scope rows (NULL when backfill_type != 'tuple')
    artemis_chain_id  VARCHAR,
    contract_address  VARCHAR,
    block_date        DATE
);
```

Rationale for the union schema: the existing three scopes (`chain` / `contract` / `address`) trigger full-history rebuilds for that scope; the new `tuple` scope is surgical — only the listed (chain, contract, date) partitions are recomputed. Mixing them in one bridge keeps the filter macros single-table.

**Alternative considered:** two separate bridges (`_ab_manual_scopes` + `_ab_tuple_changes`). Rejected because every filter macro would then have to UNION two subqueries, multiplying the noise. One bridge with a discriminator column is simpler.

### Phase 1b detection — Jinja sketch

```jinja
{# --- Phase 1b: Detection (execute-time only) --- #}
{% set detected_new_chains = [] %}
{% set detected_change_tuples = [] %}        {# list of (chain_id, contract, date) #}
{% set orphan_event_ids = [] %}
{% set enable_tt_change_detection = var('enable_token_transfers_change_detection', false) %}
{% set enable_event_detection = var('enable_event_detection', false) %}

{% if is_incremental() and needs_model_build() %}
    {{ set_detection_warehouse('NEXTGEN_EVM_LARGE') }}

    {# --- Chain presence detection (existing, unchanged) --- #}
    {# … exactly as today (fact_evm_address_balances.sql:36–61) … #}

    {# --- NEW: Source 1 — token_transfers data-change detection --- #}
    {% if enable_tt_change_detection %}
        {%- set recency_relation = adapter.get_relation(
            database='CORE', schema='REGISTRY', identifier='metadata_recency'
        ) -%}
        {%- if recency_relation is not none -%}
            {%- set tt_watermark_query -%}
                SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
                FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'token_transfers_data'
                  AND consumer_model = 'address_balances'
                  AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
                  {%- if only_run_chains | length > 0 %}
                  AND {{ build_chain_in_clause(only_run_chains) }}
                  {%- endif %}
            {%- endset -%}
            {%- set tt_watermark = run_query(tt_watermark_query).columns[0].values()[0] -%}
        {%- else -%}
            {%- set tt_watermark = '1970-01-01' -%}
        {%- endif -%}

        {%- if tt_watermark != '1970-01-01' and tt_watermark | string != '1970-01-01 00:00:00' -%}
            {#- Count first for ratio-based rebuild guard + safety cap -#}
            {%- set count_query -%}
                SELECT COUNT(*)
                FROM (
                    SELECT DISTINCT artemis_chain_id, contract_address, block_date
                    FROM {{ ref('fact_evm_token_transfers') }}
                    WHERE md_processed_at > '{{ tt_watermark }}'
                      {%- if only_run_chains | length > 0 %}
                      AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
                      {%- endif %}
                )
            {%- endset -%}
            {%- set change_count = run_query(count_query).columns[0].values()[0] | int -%}

            {%- if change_count > 100000 -%}
                {# Safety cap — likely a backfill or initial rollout; fall through to lookback-only #}
                {%- set detection_skipped_reason = 'too_many_tuples' -%}
            {%- elif change_count > 0 -%}
                {%- set tuple_query -%}
                    SELECT DISTINCT artemis_chain_id, contract_address, block_date
                    FROM {{ ref('fact_evm_token_transfers') }}
                    WHERE md_processed_at > '{{ tt_watermark }}'
                      {%- if only_run_chains | length > 0 %}
                      AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
                      {%- endif %}
                {%- endset -%}
                {%- set tuple_result = run_query(tuple_query) -%}
                {%- for i in range(tuple_result.rows | length) -%}
                    {%- do detected_change_tuples.append({
                        'artemis_chain_id': tuple_result.columns[0].values()[i],
                        'contract_address': tuple_result.columns[1].values()[i],
                        'block_date': tuple_result.columns[2].values()[i]
                    }) -%}
                {%- endfor -%}
            {%- endif -%}
        {%- endif -%}
    {% endif %}

    {# --- NEW: Source 2 — events_metadata reclassification detection (orphan propagation) --- #}
    {% if enable_event_detection %}
        {# Mirror the watermark lookup + orphan query in fact_evm_token_transfers.sql:114–219
           but with consumer_model='address_balances'. The orphan_event_ids feed
           a follow-up query against fact_evm_events to find affected (chain, contract, date)
           tuples — those are appended to detected_change_tuples. #}
        {# … see "Source 2 detail" below for the full query … #}
    {% endif %}

    {# --- Bridge creation: chain/contract/address scopes + tuple scope --- #}
    {{ create_ab_upstream_changes_bridge(
        '_ab_upstream_changes',
        fully_backfill_chains,
        fully_backfill_contracts,
        fully_backfill_addresses,
        detected_change_tuples
    ) }}
{% endif %}
```

### Source 2 detail — orphan propagation query

After the orphan `artemis_event_id` list is fetched (same query as `fact_evm_token_transfers.sql:202–214` but with `consumer_model='address_balances'` and AB's watermark), find affected tuples in the upstream `fact_evm_events`. **Verified:** `fact_evm_events` carries a top-level `contract_address` column (per `gold_schema()` macro's `evm.events` column list — position 7), so the query below is feasible without joining additional sources:

```sql
SELECT DISTINCT
    de.artemis_chain_id,
    de.contract_address,
    de.block_date
FROM {{ ref('fact_evm_events') }} de
WHERE de.artemis_event_id IN (<orphan_event_ids>)
  {%- if only_run_chains %}
  AND de.chain IN (...)
  {%- endif %}
```

`fact_evm_events` is the source-of-truth for what (chain, contract, date) tuples existed for a given topic — even after token_transfers DELETEs them. The query is bounded by the orphan list (typically small in steady state — hundreds of artemis_event_ids at most) so the scan is cluster-pruned by `artemis_chain_id` (if `only_run_chains` is set) and the topic predicate.

The returned tuples are appended to `detected_change_tuples` (same list as Source 1).

### Bridge creation macro

New macro: `nextgen_dbt/macros/incremental/create_ab_upstream_changes_bridge.sql`

```jinja
{% macro create_ab_upstream_changes_bridge(
    table_name,
    chains=[], contracts=[], addresses=[],
    tuples=[],
    preserve_case=false
) %}
    {% set all_rows = [] %}

    {# Manual scopes — same shape as today's create_backfill_targets_bridge #}
    {% for chain in chains %}
        {% do all_rows.append("('chain', '" ~ chain | lower ~ "', NULL, NULL, NULL)") %}
    {% endfor %}
    {% for contract in contracts %}
        {%- set v = contract if preserve_case else contract | lower -%}
        {% do all_rows.append("('contract', '" ~ v ~ "', NULL, NULL, NULL)") %}
    {% endfor %}
    {% for addr in addresses %}
        {%- set v = addr if preserve_case else addr | lower -%}
        {% do all_rows.append("('address', '" ~ v ~ "', NULL, NULL, NULL)") %}
    {% endfor %}

    {# Tuple scope — new #}
    {% for t in tuples %}
        {% do all_rows.append(
            "('tuple', NULL, '" ~ t.artemis_chain_id ~ "', '"
            ~ (t.contract_address | lower) ~ "', '" ~ t.block_date ~ "'::DATE)"
        ) %}
    {% endfor %}

    {% if all_rows | length > 0 %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " AS SELECT column1::VARCHAR AS backfill_type, column2::VARCHAR AS backfill_value,"
            ~ " column3::VARCHAR AS artemis_chain_id, column4::VARCHAR AS contract_address,"
            ~ " column5::DATE AS block_date FROM VALUES " ~ all_rows | join(", ")
        ) %}
    {% else %}
        {% do run_query(
            "CREATE OR REPLACE TEMPORARY TABLE " ~ table_name
            ~ " (backfill_type VARCHAR, backfill_value VARCHAR,"
            ~ " artemis_chain_id VARCHAR, contract_address VARCHAR, block_date DATE)"
        ) %}
    {% endif %}
{% endmacro %}
```

This is the predecessor of Plan 04's `run_upstream_change_detection` primitive and Plan 05's unified `create_session_bridge`. Implement inline here first; refactor when those land.

### CTE filter consumer

`nextgen_dbt/macros/incremental/build_ab_cte_filter.sql` (lines 61–76) today emits the outer-parens-wrapped OR-group below. **Note the outer parens are load-bearing** — the macro carries an explicit comment (lines 51–60) explaining that without them, `AND chain IN (...)` would silently bind only to the last OR branch via SQL precedence and produce a wrong filter. **Preserve that wrapping when extending.** Paraphrased emit:

```sql
(
    block_date >= dateadd(day, -3, sysdate()::date)
)
OR chain    IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'chain')
OR contract_address IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'contract')
OR from_address     IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'address')
OR to_address       IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'address')
AND chain IN ('ethereum', ...)
```

Extend to:

```sql
(
    block_date >= dateadd(day, -3, sysdate()::date)
)
OR chain    IN (SELECT backfill_value FROM _ab_upstream_changes WHERE backfill_type = 'chain')
OR contract_address IN (SELECT backfill_value FROM _ab_upstream_changes WHERE backfill_type = 'contract')
OR from_address     IN (SELECT backfill_value FROM _ab_upstream_changes WHERE backfill_type = 'address')
OR to_address       IN (SELECT backfill_value FROM _ab_upstream_changes WHERE backfill_type = 'address')
OR (artemis_chain_id, contract_address, block_date) IN (
    SELECT artemis_chain_id, contract_address, block_date
    FROM _ab_upstream_changes
    WHERE backfill_type = 'tuple'
)
AND chain IN ('ethereum', ...)
```

Note the outer `AND chain IN (...)` continues to AND-bind across the whole OR-group — preserving the parenthesization discipline from `build_chain_event_date_pred_filter.sql` and the lock test at `macros/tests/test_pred_filter_parenthesization.sql`. **The new tuple-scope subquery must be inside the outer parens.**

### Pred filter consumer

`nextgen_dbt/macros/incremental/build_ab_pred_filter.sql` gets the identical extension, with `dbt_internal_dest.` prefix and the +1-day buffer it already has:

```sql
(
    dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)
    OR chain IN (...)
    OR contract_address IN (...)
    OR address IN (...)
    OR (dbt_internal_dest.artemis_chain_id, dbt_internal_dest.contract_address, dbt_internal_dest.block_date) IN (
        SELECT artemis_chain_id, contract_address, block_date
        FROM _ab_upstream_changes
        WHERE backfill_type = 'tuple'
    )
)
AND chain IN ('ethereum', ...)
```

### `prior_balances` CTE — exclude tuple-changed partitions

`fact_evm_address_balances.sql:194–216` reads `{{ this }}` to carry forward prior balances. When a (chain, contract, date) tuple is changed, the LATER dates in AB are now stale — their `prior_balance_raw` from `{{ this }}` is wrong.

Today the carry-forward excludes manual backfill scopes:

```sql
and not exists (
    select 1 from _ab_backfill_targets bt
    where (bt.backfill_type = 'chain' and bt.backfill_value = this.chain)
       or (bt.backfill_type = 'contract' and bt.backfill_value = this.contract_address)
       or (bt.backfill_type = 'address' and bt.backfill_value = this.address)
)
```

Extend to exclude tuple-changed contracts. **Important correctness note (review feedback 2026-05-25):** tuple-grain detection at the pred-filter level (matching only the changed `(chain, contract, block_date)` row) is **inconsistent** with carry-forward exclusion at the (chain, contract) level. If we exclude the whole (chain, contract) series from `prior_balances` but the pred filter only deletes the single changed date, the staging table only has rows for the lookback window + the changed date — dates between them never get rewritten, so the cumsum has a gap. The model produces wrong balances.

**Two correct designs (pick one):**

**Option A — Promote tuple-grain detections to contract-grain backfill (recommended).** Inside the bridge creation step (Phase 1c), any tuple-grain row produced by upstream-change detection is also emitted as a `'contract'`-scope row for the same (chain, contract). That way:
- Pred filter widens to DELETE all rows for the contract (existing `'contract'` branch).
- CTE filter widens similarly to pull all dates from token_transfers for that contract.
- `prior_balances` excludes the contract series (existing `'contract'` branch).
- Cumsum recomputes from genesis correctly.

Concretely, in the bridge creation: for each detected `(artemis_chain_id, contract_address, block_date)` triple, INSERT both:
```sql
('tuple',    NULL,             <chain_id>, <contract>, <date>)
('contract', <contract>,       NULL,       NULL,       NULL)
```

The `'tuple'` row is then only useful as a diagnostic — the actual scope widening flows through the existing `'contract'` machinery. **This is the recommended path** because it requires zero new logic at the pred/CTE filter level and zero new logic in `prior_balances` — the existing contract-scope code paths handle everything.

**Option B — Carry `earliest_changed_date` per (chain, contract) and emit a range-aware pred filter.** Aggregate upstream-change tuples per (chain, contract) into `(chain, contract, MIN(block_date))`. Pred filter then emits:
```sql
OR EXISTS (
    SELECT 1 FROM _ab_upstream_changes bt
    WHERE bt.backfill_type = 'tuple_range'
      AND bt.artemis_chain_id = dbt_internal_dest.artemis_chain_id
      AND bt.contract_address = dbt_internal_dest.contract_address
      AND dbt_internal_dest.block_date >= bt.earliest_changed_date
)
```

CTE filter mirrors. `prior_balances` excludes by `(chain, contract)`. Cumsum starts from the row immediately before `earliest_changed_date` (which carries forward via `prior_balances` since rows older than the change are kept).

Option B is more surgical for contracts where most history hasn't changed, but introduces a new scope primitive (`'tuple_range'`) that Plan 06's filter collapse must handle. **Defer to a follow-up optimization** unless prod data shows the from-genesis recompute is materially expensive.

**Recommendation: Option A for V1.** Document Option B as a future optimization. The bridge creation macro change is small; the correctness story is straightforward; nothing else in the plan changes.

### Cross-plan note — Plan 06 dependency

The `'tuple'` (and possibly `'tuple_range'`) backfill type is a new scope primitive not present in the other bridge macros. **Plan 06's `build_incremental_filter` consolidation must handle the tuple-scope pred-filter clause shape:**

```sql
OR (artemis_chain_id, contract_address, block_date) IN (
    SELECT artemis_chain_id, contract_address, block_date FROM _ab_upstream_changes
    WHERE backfill_type = 'tuple'
)
```

This goes into Plan 06's `bridge` parameter as a multi-column subquery. Plan 06's spec already accommodates this via `scope_columns` accepting comma-separated lists; flag this as a concrete test case in Plan 06's unit test matrix when it implements.

### Post-hooks: two new `update_metadata_recency` calls

Extend `fact_evm_address_balances.sql:111–113` to:

```jinja
post_hook=[
    "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}",
    update_metadata_recency(
        'token_transfers_data', 'address_balances',
        'GOLD.EVM.TOKEN_TRANSFERS',
        only_run_chains,
        enable_var='enable_token_transfers_change_detection'
    ),
    update_metadata_recency(
        'events_metadata', 'address_balances',
        'GOLD.EVENTS_METADATA.events',
        only_run_chains,
        enable_var='enable_event_detection'
    )
]
```

**Watermark advance semantics:**
- `token_transfers_data` watermark advances to `MAX(md_processed_at) FROM fact_evm_token_transfers WHERE …`. This requires extending `update_metadata_recency.sql:78–96` to accept an optional `advance_column` override — today it hardcodes `MAX(effective_start_ts)`.
- `events_metadata` watermark advances to `MAX(effective_start_ts)` as today (default — no `advance_column` passed).

**`update_metadata_recency` macro extension — exact spec:**

Today's macro signature (line 1 of `update_metadata_recency.sql`):

```jinja
{% macro update_metadata_recency(dimension_name, consumer_model, dimension_fqn,
                                  processed_chains=[], enable_var=none, cadence='daily') %}
```

Extend to:

```jinja
{% macro update_metadata_recency(dimension_name, consumer_model, dimension_fqn,
                                  processed_chains=[], enable_var=none, cadence='daily',
                                  advance_column='effective_start_ts') %}
```

The current `SET synced_through_ts = (SELECT MAX(effective_start_ts) ...)` at lines 78–96 becomes:

```sql
SET synced_through_ts = (SELECT MAX({{ advance_column }}) ...)
```

Default value `'effective_start_ts'` ensures every existing caller continues to emit byte-identical SQL — fully backwards compatible. New callers (Plan 01's Source 1 post-hook + Plan 02's cube post-hooks) pass `advance_column='md_processed_at'`. **No `WHERE is_current = TRUE` clause when `advance_column='md_processed_at'`** — fact tables don't have `is_current`; the macro should make that clause conditional on `advance_column == 'effective_start_ts'` (the only column that implies SCD2 semantics).

Concretely, the extended `SET` block:

```jinja
SET synced_through_ts = (
    SELECT
        {%- if cadence == 'weekly' %}
        LEAST(
            COALESCE(MAX({{ advance_column }}), '1970-01-01'::TIMESTAMP_NTZ),
            DATE_TRUNC('WEEK', CURRENT_DATE())::TIMESTAMP_NTZ
        )
        {%- elif cadence == 'monthly' %}
        LEAST(
            COALESCE(MAX({{ advance_column }}), '1970-01-01'::TIMESTAMP_NTZ),
            DATE_TRUNC('MONTH', CURRENT_DATE())::TIMESTAMP_NTZ
        )
        {%- else %}
        COALESCE(MAX({{ advance_column }}), '1970-01-01'::TIMESTAMP_NTZ)
        {%- endif %}
    FROM {{ dimension_fqn }}
    {%- if advance_column == 'effective_start_ts' %}
    WHERE is_current = TRUE
    {%- endif %}
),
```

Pre-update bridge for order-independent post-hooks: AB does **not** need a `_pre_run_recency` bridge (the analog of `_tt_pre_run_recency`) **unless** Source 2 (orphan propagation) writes data that the post-hook reads. In the design above, Source 2 only reads the watermark and writes to `_ab_upstream_changes` — the post-hook just advances the watermark from current state. No cross-hook coordination needed. Keep simpler than token_transfers in this respect.

---

## Migration plan

| Step | Action | Owner | Notes |
|------|--------|-------|-------|
| 1 | Add `md_processed_at TIMESTAMP_NTZ` column to `fact_evm_token_transfers` in the final SELECT of the model SQL. Bump model docstring version. | Implementer | Compiles without errors; rebuild in dev (`--target dev` is fine for testing). |
| 2 | Production deploy of Step 1 + one-time backfill of `md_processed_at` for existing rows. **See "One-time UPDATE strategy" below — do NOT run a bare `UPDATE ... SET md_processed_at = CURRENT_TIMESTAMP() WHERE md_processed_at IS NULL` on the full 66B-row table.** Capture the rollout timestamp `T0` (the latest `CURRENT_TIMESTAMP()` written during the staged backfill). | Implementer | See below. |
| 3 | Extend `int_metadata_recency` (`nextgen_dbt/models/registries/int_metadata_recency.sql`) to seed the two new (dimension_name, consumer_model) pairs per chain. Initial `synced_through_ts` = `T0` for `token_transfers_data`, `'1970-01-01'` for `events_metadata`. | Implementer | `synced_through_ts = T0` for Source 1 means "everything before T0 is already absorbed by the one-time UPDATE; first incremental will see no changes." Epoch sentinel for Source 2 means the first event-detection run absorbs it. |
| 4 | Extend `update_metadata_recency.sql` to accept optional `advance_column` arg (defaults to `effective_start_ts`). Add per-source advance column override. | Implementer | Backwards-compatible. Existing callers unchanged. |
| 5 | Write `create_ab_upstream_changes_bridge` macro (or use the existing `create_backfill_targets_bridge` extended with tuple support — your call). | Implementer | If Plan 05 has landed, build on its `create_session_bridge` instead. |
| 6 | Add `enable_token_transfers_change_detection` var (default `false`) to `dbt_project.yml` `vars:` block. Document in `nextgen_dbt/CLAUDE.md` "Incremental Variables" table. | Implementer | Use `add-nextgen-variable` skill. |
| 7 | Extend `build_ab_cte_filter` + `build_ab_pred_filter` to consume the tuple subquery. Update unit tests at `macros/tests/` (add coverage for tuple-scope clauses). | Implementer | Lock the parenthesization for the new clause. |
| 8 | Extend `fact_evm_address_balances.sql` Phase 1b detection (the new code in this plan). Wire bridge through to filters. Add Source 1 + Source 2 detection. | Implementer | Largest change. ~150 added lines. |
| 9 | Extend `fact_evm_address_balances.sql` `prior_balances` CTE to exclude tuple-changed (chain, contract) pairs. | Implementer | One-line addition. |
| 10 | Add post-hook `update_metadata_recency` calls (both Source 1 and Source 2). | Implementer | Two added lines. |
| 11 | Update `nextgen_dbt/CLAUDE.md` "Detection System" section + "Common Operations" section. Add an "Enable Source 1/2 detection" runbook. | Implementer | Mirrors existing decoded_events / token_transfers documentation. |
| 12 | Validate in dev (`--target dev`): run AB with `enable_event_detection=true` and `enable_token_transfers_change_detection=true`; confirm bridge populates; confirm pred filter widens correctly; confirm post-hook advances watermarks. | Implementer | Use `/snowflake-query` to inspect compiled SQL and bridge contents. |
| 13 | Stage rollout in prod: enable Source 1 first (`enable_token_transfers_change_detection=true` in Dagster). Watch one full incremental cycle. Then enable Source 2 (`enable_event_detection=true`). | Implementer | One source at a time so any issues are bisectable. |
| 14 | Update related memory files / context guides. Add a project memory: `project_address_balances_change_detection.md`. | Implementer | |

---

## Acceptance criteria

1. **Schema:** `GOLD.EVM.TOKEN_TRANSFERS` has a `md_processed_at` column populated for every row.
2. **Recency:** `CORE.REGISTRY.METADATA_RECENCY` has rows where `consumer_model='address_balances'` for both `dimension_name='token_transfers_data'` and `dimension_name='events_metadata'`, one per chain in `fact_evm_token_transfers`.
3. **Bridge:** A run of `fact_evm_address_balances` with `enable_token_transfers_change_detection=true` and a synthetic token_transfers row inserted at a date older than the lookback window populates `_ab_upstream_changes` with a row where `backfill_type='tuple'`, and `(artemis_chain_id, contract_address, block_date)` are populated to match the synthetic change. Verify via:
   ```sql
   SELECT * FROM _ab_upstream_changes WHERE backfill_type = 'tuple';
   -- Expected: exactly the synthetic (artemis_chain_id, contract_address, block_date) tuple.
   ```
4. **Pred filter widens:** The compiled DELETE SQL contains the tuple subquery, parenthesized correctly inside the outer `AND chain IN (…)` clause.
5. **Post-hook advances:** After a successful run, both AB watermarks have `synced_through_ts` advanced; `last_synced_at = CURRENT_TIMESTAMP()`.
6. **Orphan propagation E2E:** Run token_transfers with `enable_event_detection=true` against a fixture where one event is reclassified away from `token_transfer`; confirm token_transfers DELETEs the affected rows; run AB; confirm AB detects the orphan via Source 2 and recomputes the affected (chain, contract) cumulative balances.
7. **Idempotency:** Running AB twice in succession with no upstream changes produces an empty bridge on the second run; pred filter falls back to lookback-only; no over-detection.
8. **No regressions:** Existing parity tests against the supply cubes (which read from AB enriched view) pass. Run the full nextgen_dbt test suite.

---

## Files affected

| File | Change |
|------|--------|
| `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql` | Add `md_processed_at` column to the `final_transfers` CTE SELECT (the CTE spans lines 424–464). Insert it after `ingested_at` (line 455) and before the `source_row_hash` md5 calc (line 456–461). Exact line: `current_timestamp() as md_processed_at,`. |
| `nextgen_dbt/models/core/evm/fact_evm_address_balances.sql` | Phase 1b detection extended (lines 36–73). Bridge name changed (line 67). `prior_balances` CTE excludes tuples (line 209). Post-hooks added (lines 111–113). |
| `nextgen_dbt/macros/incremental/build_ab_cte_filter.sql` | Add tuple subquery clause. |
| `nextgen_dbt/macros/incremental/build_ab_pred_filter.sql` | Add tuple subquery clause. |
| `nextgen_dbt/macros/incremental/create_backfill_targets_bridge.sql` | Either extend in place or replace with `create_ab_upstream_changes_bridge.sql`. |
| `nextgen_dbt/macros/snowflake/hooks/update_metadata_recency.sql` | Accept optional `advance_column` arg (defaults to `effective_start_ts`). |
| `nextgen_dbt/models/registries/int_metadata_recency.sql` | Seed new (dimension_name, consumer_model) pairs. |
| `nextgen_dbt/dbt_project.yml` | Add `enable_token_transfers_change_detection: false` to `vars:` block. |
| `nextgen_dbt/models/core/evm/schema.yml` | Document `md_processed_at` and the new watermark rows. |
| `nextgen_dbt/CLAUDE.md` | Extend "Detection System" + "Incremental Variables" + "Common Operations" sections. |
| `nextgen_dbt/models/core/evm/CLAUDE.md` | Document the AB detection flow alongside the existing decoded_events / token_transfers flow. |
| `nextgen_dbt/macros/tests/test_build_ab_pred_filter.sql` (new) | Lock parenthesization + tuple clause emission. |

---

## One-time UPDATE strategy (Step 2 detail)

**Review feedback 2026-05-25:** A bare `UPDATE GOLD.EVM.TOKEN_TRANSFERS SET md_processed_at = CURRENT_TIMESTAMP() WHERE md_processed_at IS NULL` on the full 66B-row table is a multi-hour-to-multi-day operation under load and can cause:
- Massive Snowflake undo / fail-safe storage spike
- Concurrent read degradation while the UPDATE holds locks
- Single-statement timeout exceeding warehouse query limits

Do this instead — **staged UPDATE by chain + date partition, sequenced**:

```sql
-- One-time setup: identify chains + date buckets to process.
-- The table clusters by (artemis_chain_id, block_date), so per-chain × per-month
-- UPDATEs are partition-pruned and cheap.
WITH partitions AS (
    SELECT DISTINCT artemis_chain_id, chain,
           DATE_TRUNC('MONTH', block_date) AS month_start
    FROM GOLD.EVM.TOKEN_TRANSFERS
    ORDER BY chain, month_start
)
SELECT chain, month_start FROM partitions;
-- Capture this list — it drives the loop below.

-- For each (chain, month) pair, run the UPDATE in a separate statement.
-- Each statement is independent — if one fails, the others continue.
-- Example for a single partition:
UPDATE GOLD.EVM.TOKEN_TRANSFERS
SET md_processed_at = CURRENT_TIMESTAMP()
WHERE artemis_chain_id = '<chain_id>'
  AND block_date >= '2024-01-01'
  AND block_date <  '2024-02-01'
  AND md_processed_at IS NULL;
```

**Operational notes:**
- Run on `NEXTGEN_EVM_2XL` or higher. Confirm warehouse before each batch.
- Budget ~30s–2min per chain-month on a multi-billion-row chain like ethereum/base/polygon; sub-second for smaller chains.
- The `WHERE md_processed_at IS NULL` predicate makes each UPDATE idempotent — partial completion is safe to retry.
- Run during a low-traffic window for the affected chains. The UPDATEs hold partition-level write locks; reads against the same partitions queue.
- Capture `T0 = MAX(md_processed_at)` after the loop completes. Step 3 uses this as the initial watermark for the `token_transfers_data` rows.

**Why not just full-refresh?** A `--full-refresh` of `fact_evm_token_transfers` rewrites every row with a fresh `md_processed_at`, but takes 6–10× longer and incurs the same downstream propagation cost (the entire AB pipeline would see "everything changed since T0" on its first run, hitting the safety cap). The staged UPDATE is faster and avoids cascading the same volume of writes through AB.

## Rollback plan

Plan 01 makes three production-state changes that can't be undone by reverting dbt code alone. Each has a rollback procedure:

| Change | Reverted by |
|--------|-------------|
| `md_processed_at` column added to `GOLD.EVM.TOKEN_TRANSFERS` | `ALTER TABLE GOLD.EVM.TOKEN_TRANSFERS DROP COLUMN md_processed_at;` — safe to run any time. The column is non-load-bearing for any existing query. Revert the corresponding dbt model change in the same PR; the next incremental will succeed without the column. |
| New rows in `CORE.REGISTRY.METADATA_RECENCY` for `consumer_model='address_balances'` | `DELETE FROM CORE.REGISTRY.METADATA_RECENCY WHERE consumer_model = 'address_balances';` — safe to run any time. Watermark rows are append-only; removing them just disables AB's upstream-change detection (which is what reverting the dbt code accomplishes anyway). |
| `update_metadata_recency` macro extension (added `advance_column` arg) | The arg defaults to `'effective_start_ts'`, so existing callers are unaffected. Revert the macro extension by reverting the PR — no orphaned callers as long as Plans 01 + 02 callers are also reverted in the same operation. |

**Rollback discipline for the AB model itself:**
- Revert the `fact_evm_address_balances.sql` Phase 1b / 1c / 1e changes.
- The model continues to work without the new bridge / watermark / post-hooks; it just loses upstream-change detection.
- **No data deletion** in `GOLD.EVM.ADDRESS_BALANCES` is required — historical rows produced by the new code path are valid balance computations and remain consistent with `fact_evm_token_transfers` as of their write time. Subsequent runs without the new detection logic will continue from where the model left off via the standard lookback.

## Production enablement ownership

The new gate var `enable_token_transfers_change_detection` defaults to `false`. **Who flips it to `true` and when?**

| Phase | Action | Who | When |
|-------|--------|-----|------|
| Initial deploy | Schema change + Phase 1b code merged with var still `false` | Implementer (PR author) | After PR review |
| First prod run with detection enabled | `dbt run -s fact_evm_address_balances --target prod --vars '{"enable_token_transfers_change_detection": true, "only_run_chains": ["ethereum"]}'` — single-chain canary | Implementer + data ops on-call | After a successful run with detection OFF confirms steady-state behavior |
| Multi-chain rollout | Same vars, add chains one at a time | Data ops | After ethereum runs cleanly for 3 consecutive incrementals |
| Permanent enable | Set var to `true` in Dagster config (preferred) or `dbt_project.yml` defaults | Data ops | After full chain rollout completes without parity-test regressions |

**Observability signals to watch during rollout:**
- Bridge population: `SELECT COUNT(*) FROM _ab_upstream_changes WHERE backfill_type = 'tuple'` post-run. Steady-state should be 0 or small.
- Detection log lines in dbt output: look for `ADDRESS BALANCES: upstream change detection — N tuples detected since <timestamp>`.
- Quality Hub parity (`agg_comparison_chain_date`, supply cube parity views): no parity-band regressions.
- Watermark advance: `synced_through_ts` for `(token_transfers_data, address_balances, <chain>)` should advance close to `CURRENT_TIMESTAMP()` after each run.
- Snowflake `QUERY_HISTORY` row counts on DELETE: should align with INSERT row counts (no orphaned DELETE on dates outside the bridge).

## Validation queries (for implementer)

After each migration step, run these against prod or a dev clone to verify the change landed:

```sql
-- Step 1-2: confirm md_processed_at column exists and is populated
SELECT
    COUNT(*) AS total_rows,
    COUNT(md_processed_at) AS non_null,
    MIN(md_processed_at) AS earliest,
    MAX(md_processed_at) AS latest
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE block_date >= CURRENT_DATE - 1;
-- Expected: non_null = total_rows; MAX(md_processed_at) near CURRENT_TIMESTAMP()

-- Step 3: confirm AB watermark rows seeded
SELECT dimension_name, consumer_model, chain, synced_through_ts
FROM CORE.REGISTRY.METADATA_RECENCY
WHERE consumer_model = 'address_balances'
ORDER BY dimension_name, chain;
-- Expected: one row per (dimension_name in ('token_transfers_data','events_metadata')) × chain.

-- Step 8: dry-run the change-detection query the macro will emit
SELECT DISTINCT artemis_chain_id, contract_address, block_date
FROM GOLD.EVM.TOKEN_TRANSFERS
WHERE md_processed_at > (
    SELECT MIN(synced_through_ts) FROM CORE.REGISTRY.METADATA_RECENCY
    WHERE dimension_name = 'token_transfers_data'
      AND consumer_model = 'address_balances'
      AND synced_through_ts > '1970-01-01'
);
-- In steady state: 0 rows (after one full cycle). On first run after rollout: depends on watermark init choice.

-- Step 12: verify bridge populated correctly during a real run
-- (Run this in a Snowflake session AFTER an AB run completes, before the session ends —
-- the temp table is session-scoped.)
SELECT backfill_type, COUNT(*) FROM _ab_upstream_changes GROUP BY 1;
```

## Open implementation choices (deliberately undetermined)

1. **One-time UPDATE timing for `md_processed_at`.** Step 2 says "set to CURRENT_TIMESTAMP()" — implementer can choose to set per-partition timestamps from `INFORMATION_SCHEMA.LOAD_HISTORY` or other heuristics if they want better granularity. CURRENT_TIMESTAMP() is the simplest correct option.
2. **Bridge schema choice.** Plan proposes one bridge with a `backfill_type` discriminator. If Plan 05 (`create_session_bridge`) lands first, the implementer may prefer two separate bridges with the new primitive. Either is acceptable as long as both filter macros consume them consistently.
3. **Carry-forward optimization.** Excluding the entire (chain, contract) series from carry-forward when ANY date changes is conservative. A follow-up optimization would compute `MIN(changed_date)` per (chain, contract, address) and only force from-`MIN(changed_date)` recomputation. Out of scope for V1; correctness first.
4. **Source 2 query column choice.** The query against `fact_evm_events` for orphan-affected tuples currently assumes `contract_address` is a queryable column on that table. Verify before implementing. If not present, fall back to `(chain, block_date)` grain (broader rebuild).
5. **Ratio-based rebuild guard.** Plan proposes a 100k tuple safety cap on Source 1 detection. The decoded_events / token_transfers `> 50% of dim → rebuild` ratio guard doesn't apply identically here (we're counting tuples, not dim rows). Implementer should size the cap against actual prod cardinality.

---

## Out of scope (deliberately)

- View-resolved dim drift detection (decimals/pricing canonical changes affecting `vw_evm_address_balances_enriched`). Separate plan, separate mechanism.
- Re-derivation of cubes downstream from AB — covered by Plan 02.
- Optimizing the from-genesis recompute when a tuple changes mid-series — see Open Choice #3.
- Migration to the unified `create_session_bridge` (Plan 05) and `run_upstream_change_detection` (Plan 04) primitives — refactor after Plans 04 + 05 land.
- The `last_processed_at` column rollout for `fact_evm_decoded_events` (a parallel pattern). If desired later, treat as a follow-up.

---

## Risks

| Risk | Mitigation |
|------|------------|
| `md_processed_at` UPDATE on 66B rows is expensive | Run during a maintenance window on 2XL+ warehouse. Take a snapshot via `CREATE TRANSIENT TABLE … CLONE … AT(TIMESTAMP=>…)` for rollback. |
| First Source 1 detection cycle absorbs the entire one-time UPDATE timestamp → huge bridge → expensive recompute | Step 3 mitigation: initialize the watermark to `T0` (UPDATE completion timestamp) so the first incremental sees an empty bridge. |
| Tuple subquery in pred filter prevents Snowflake from cluster-pruning the DELETE | `_ab_upstream_changes.tuple` rows include `artemis_chain_id` which IS the cluster key prefix — pruning should hold. Validate via `QUERY_HISTORY.bytes_scanned` on the DELETE after rollout. |
| Source 2 query against `fact_evm_events` is unbounded when orphan list is large | Safety cap on orphan list size (same as decoded_events `> 10K → skip`); fall through to fully_backfill operator action. |
| AB watermark on `events_metadata` drifts independently of token_transfers' watermark, leading to inconsistent state | Both watermarks are advanced from the same upstream dim; as long as both consumers (token_transfers and address_balances) successfully complete their post-hooks, watermarks stay aligned. Monitor `synced_through_ts` divergence in `metadata_recency`. |

---

## Related

- Parent: #5146
- #5115 — Validate `fully_backfill_addresses` before address-balance bridge creation. Touches the same bridge construction path.
- #5118 — Generalize stablecoin detection for chain-grain metric cubes without `contract_address`. Same operational pattern at the cube layer.
- Plan 02 — Supply cubes detect AB changes (downstream of this plan).
- Plan 04 — `run_upstream_change_detection` primitive (refactor target for this plan's inline detection).
- Plan 05 — `create_session_bridge` (refactor target for the bridge creation).
- Architectural background: `nextgen_dbt/models/core/evm/CLAUDE.md` "Parse-Time vs Execute-Time" + "Detection Bridge Pattern" sections.
- Memory: `project_address_balances_architecture.md`
